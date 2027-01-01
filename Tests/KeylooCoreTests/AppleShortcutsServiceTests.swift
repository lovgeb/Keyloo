import Foundation
import XCTest

@testable import KeylooEngine

final class AppleShortcutsServiceTests: XCTestCase {
    func testAppleShortcutsErrorDescriptions() {
        XCTAssertEqual(
            AppleShortcutsError.cliNotFound.errorDescription,
            "The macOS Shortcuts command-line tool (/usr/bin/shortcuts) is unavailable."
        )
        XCTAssertEqual(
            AppleShortcutsError.emptyShortcutName.errorDescription,
            "Please select an Apple Shortcut name."
        )
        XCTAssertEqual(
            AppleShortcutsError.invalidShortcutName("--help").errorDescription,
            "Invalid Apple Shortcut name \"--help\". "
                + "Shortcut names cannot start with '-' or contain control characters."
        )
        XCTAssertEqual(
            AppleShortcutsError.failed(name: "Daily Standup", stderr: "  Shortcut not found \n", status: 1)
                .errorDescription,
            "Failed to run Shortcut \"Daily Standup\": Shortcut not found"
        )
        XCTAssertEqual(
            AppleShortcutsError.failed(name: "Daily Standup", stderr: "   \n  ", status: 2).errorDescription,
            "Failed to run Shortcut \"Daily Standup\" (exit 2)."
        )
        XCTAssertEqual(
            AppleShortcutsError.failed(name: "Daily Standup", stderr: "", status: 127).errorDescription,
            "Failed to run Shortcut \"Daily Standup\" (exit 127)."
        )
    }

    func testRunShortcutRejectsEmptyName() async {
        do {
            try await AppleShortcutsService.runShortcut(named: "   \n\t  ")
            XCTFail("Expected runShortcut to throw for whitespace-only shortcut name")
        } catch let error as AppleShortcutsError {
            if AppleShortcutsService.isAvailable {
                XCTAssertEqual(error, .emptyShortcutName)
            } else {
                XCTAssertEqual(error, .cliNotFound)
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testParseShortcutListTrimsFiltersSortsAndHandlesInvalidUTF8() {
        let raw = Data("  zebra \n\nAlpha\n  beta  \n   \n".utf8)
        XCTAssertEqual(
            AppleShortcutsService.parseShortcutList(from: raw),
            ["Alpha", "beta", "zebra"]
        )

        let invalidUTF8 = Data([0xFF, 0xFE, 0xFD])
        XCTAssertEqual(AppleShortcutsService.parseShortcutList(from: invalidUTF8), [])
    }

    func testRunProcessDrainsLargeStdoutAndStderrWithoutDeadlock() async throws {
        let expectedBytes = 160 * 1024  // 160 KiB (> 64 KiB macOS pipe buffer)
        let script = """
            dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr "\\0" "O" &
            dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr "\\0" "E" >&2 &
            wait
            """

        let result = try await AppleShortcutsService.runProcess(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            captureStdout: true,
            captureStderr: true,
            timeout: 10
        )

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.stdout.count, expectedBytes)
        XCTAssertEqual(result.stderr.count, expectedBytes)
        XCTAssertEqual(result.stdout.first, UInt8(ascii: "O"))
        XCTAssertEqual(result.stdout.last, UInt8(ascii: "O"))
        XCTAssertEqual(result.stderr.first, UInt8(ascii: "E"))
        XCTAssertEqual(result.stderr.last, UInt8(ascii: "E"))
    }

    func testRunProcessRoutesUncapturedStreamToNullDeviceWithoutDeadlock() async throws {
        let script = """
            dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr "\\0" "X"
            printf "captured-err" >&2
            """

        let result = try await AppleShortcutsService.runProcess(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            captureStdout: false,
            captureStderr: true,
            timeout: 10
        )

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertTrue(result.stdout.isEmpty)
        XCTAssertEqual(String(data: result.stderr, encoding: .utf8), "captured-err")
    }

    func testRunProcessCapturesStderrOnNonZeroExit() async throws {
        let result = try await AppleShortcutsService.runProcess(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'shortcut failed\\n' >&2; exit 42"],
            captureStdout: false,
            captureStderr: true,
            timeout: 10
        )

        XCTAssertEqual(result.terminationStatus, 42)
        XCTAssertTrue(result.stdout.isEmpty)
        XCTAssertEqual(String(data: result.stderr, encoding: .utf8), "shortcut failed\n")
    }

    func testRunProcessThrowsOnMissingExecutable() async {
        do {
            _ = try await AppleShortcutsService.runProcess(
                executableURL: URL(fileURLWithPath: "/nonexistent/keyloo-shortcuts-test-binary"),
                arguments: [],
                captureStdout: true,
                captureStderr: true
            )
            XCTFail("Expected launch error for nonexistent binary")
        } catch {
            // Expected Cocoa/POSIX launch failure
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testRunProcessRespectsTimeout() async {
        do {
            _ = try await AppleShortcutsService.runProcess(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                captureStdout: false,
                captureStderr: false,
                timeout: 0.2
            )
            XCTFail("Expected timeout error")
        } catch let error as ProcessRunnerError {
            XCTAssertEqual(error, .timedOut(0.2))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testRunProcessRespectsTaskCancellation() async {
        let task = Task {
            try await AppleShortcutsService.runProcess(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["30"],
                captureStdout: true,
                captureStderr: true
            )
        }

        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testValidateShortcutNameRejectsOptionFlagsAndControlCharacters() throws {
        XCTAssertEqual(try AppleShortcutsService.validateShortcutName("  Daily Standup  "), "Daily Standup")
        XCTAssertEqual(try AppleShortcutsService.validateShortcutName("Daily - Standup"), "Daily - Standup")
        XCTAssertEqual(
            AppleShortcutsService.runShortcutArguments(for: "Daily Standup"),
            ["run", "--", "Daily Standup"]
        )

        let invalidNames = [
            "--help",
            "-h",
            "-",
            "   --input-path",
            "Bad\0Name",
            "Bad\nName",
            "Bad\u{0007}Bell"
        ]
        for bad in invalidNames {
            XCTAssertThrowsError(try AppleShortcutsService.validateShortcutName(bad)) { error in
                guard case AppleShortcutsError.invalidShortcutName = error else {
                    XCTFail("Expected invalidShortcutName for \(bad.debugDescription), got \(error)")
                    return
                }
            }
        }
    }

    func testRunShortcutRejectsOptionLikeName() async {
        do {
            try await AppleShortcutsService.runShortcut(named: "--help")
            XCTFail("Expected runShortcut to throw for option-like shortcut name")
        } catch let error as AppleShortcutsError {
            if AppleShortcutsService.isAvailable {
                XCTAssertEqual(error, .invalidShortcutName("--help"))
            } else {
                XCTAssertEqual(error, .cliNotFound)
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testRunProcessBoundsCapturedStdoutAndStderrWithoutDeadlock() async throws {
        let script = """
            dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr "\\0" "O" &
            dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr "\\0" "E" >&2 &
            wait
            """

        let result = try await AppleShortcutsService.runProcess(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script],
            captureStdout: true,
            captureStderr: true,
            timeout: 10,
            maxStdoutBytes: 1024,
            maxStderrBytes: 512
        )

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.stdout.count, 1024)
        XCTAssertEqual(result.stderr.count, 512)
        XCTAssertEqual(result.stdout.first, UInt8(ascii: "O"))
        XCTAssertEqual(result.stderr.first, UInt8(ascii: "E"))
    }
}
