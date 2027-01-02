import AppKit
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class ShellTestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        self.storage = value
    }

    var value: Value {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }

    func modify(_ body: (inout Value) -> Void) {
        lock.withLock { body(&storage) }
    }
}

final class ShellScriptActionTests: XCTestCase {
    private func makeTestDependencies(accessibilityTrusted: Bool = true) -> LiveMacroActionExecutor.Dependencies {
        LiveMacroActionExecutor.Dependencies(
            isAccessibilityTrusted: { accessibilityTrusted },
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: { _ in },
            targetPID: { _ in 4242 },
            menuBarTargetPID: { _ in 4242 },
            frontWindowFrame: { _ in nil },
            resizeFrontWindow: { _, _ in },
            resolveElementClick: { _, _, _, _, _, _ in .notFound },
            postMouseClick: { _, _, _, _ in },
            postKeystroke: { _ in },
            clickMenuItem: { _, _ in false },
            clickMenuBarStatusItem: { _, _ in false },
            clickDockItem: { _ in false },
            activateOrLaunchApp: { _ in
                LiveMacroActionExecutor.AppActivationHandle(pid: 4242, isColdLaunch: false)
            },
            isAppFrontmost: { _ in true },
            enableEnhancedAX: { _ in }
        )
    }

    // MARK: - Model, Metadata, Codable & Timeout Clamping

    func testShellScriptActionCodableRoundTripAndMetadata() throws {
        let interpreters = ShellInterpreter.allCases
        let outputModes = ShellOutputMode.allCases
        XCTAssertEqual(interpreters, [.zsh, .bash, .sh, .python3])
        XCTAssertEqual(outputModes, [.ignore, .copyToClipboard, .pasteResult, .typeResult])

        XCTAssertEqual(ShellInterpreter.zsh.executablePath, "/bin/zsh")
        XCTAssertEqual(ShellInterpreter.bash.executablePath, "/bin/bash")
        XCTAssertEqual(ShellInterpreter.sh.executablePath, "/bin/sh")
        XCTAssertEqual(ShellInterpreter.python3.executablePath, "/usr/bin/python3")

        for (index, shell) in interpreters.enumerated() {
            let mode = outputModes[index % outputModes.count]
            let action = MacroAction(
                kind: .executeShellScript(
                    script: "echo hello",
                    shell: shell,
                    timeoutSeconds: 45,
                    outputMode: mode,
                    trimTrailingNewline: index.isMultiple(of: 2)
                )
            )

            XCTAssertEqual(action.kind.categoryName, "Run Shell Script")
            XCTAssertEqual(action.kind.sfSymbolName, "terminal")
            XCTAssertEqual(action.summary, "\(shell.displayName): echo hello")

            let encoded = try JSONEncoder().encode(action)
            let decoded = try JSONDecoder().decode(MacroAction.self, from: encoded)
            XCTAssertEqual(decoded, action)
        }

        let blankAction = MacroAction(
            kind: .executeShellScript(
                script: "   \n  ",
                shell: .python3,
                timeoutSeconds: 15,
                outputMode: .ignore,
                trimTrailingNewline: true
            )
        )
        XCTAssertEqual(blankAction.summary, "Run Python 3 script")
    }

    func testShellTimeoutClampingAndSanitization() throws {
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(-10), 1.0)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(0), 1.0)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(0.25), 1.0)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(42.5), 42.5)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(999.0), 300.0)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(.nan), MacroLimits.defaultShellTimeoutSeconds)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(.infinity), MacroLimits.defaultShellTimeoutSeconds)
        XCTAssertEqual(MacroLimits.clampShellTimeoutSeconds(-.infinity), MacroLimits.defaultShellTimeoutSeconds)

        let rawHigh = MacroActionKind.executeShellScript(
            script: "echo hi",
            shell: .zsh,
            timeoutSeconds: 9_999,
            outputMode: .copyToClipboard,
            trimTrailingNewline: true
        )
        let actionFromInit = MacroAction(kind: rawHigh)
        guard case .executeShellScript(_, _, let clampedHigh, _, _) = actionFromInit.kind else {
            return XCTFail("Expected executeShellScript")
        }
        XCTAssertEqual(clampedHigh, 300.0)

        let rawLow = MacroActionKind.executeShellScript(
            script: "echo hi",
            shell: .sh,
            timeoutSeconds: -5,
            outputMode: .ignore,
            trimTrailingNewline: false
        )
        let lowData = try JSONEncoder().encode(rawLow)
        let lowJSON = try XCTUnwrap(String(data: lowData, encoding: .utf8))
        let wrapperJSON = """
            {
              "id": "\(UUID().uuidString)",
              "kind": \(lowJSON),
              "waitBeforeSeconds": 0,
              "shouldAutoLaunchApp": false,
              "isEnabled": true
            }
            """
        let decoded = try JSONDecoder().decode(MacroAction.self, from: Data(wrapperJSON.utf8))
        guard case .executeShellScript(_, _, let clampedLow, _, _) = decoded.kind else {
            return XCTFail("Expected executeShellScript")
        }
        XCTAssertEqual(clampedLow, 1.0)
    }

    func testBackwardCompatibilityWithLegacyBundleWithoutShellScripts() throws {
        let legacyMacro = Macro(
            name: "Legacy Macro",
            actions: [
                MacroAction(kind: .typedText(text: "hello")),
                MacroAction(kind: .executeAppleScript(script: "return 1"))
            ]
        )
        let bundle = MacroExportBundle(macros: [legacyMacro])
        let data = try JSONEncoder().encode(bundle)
        let decoded = try JSONDecoder().decode(MacroExportBundle.self, from: data)
        XCTAssertEqual(decoded.macros.count, 1)
        XCTAssertEqual(decoded.macros[0].actions.count, 2)
    }

    // MARK: - ShellScriptService Execution & Syntax Checking

    func testShellScriptServiceExecutesSupportedInterpreters() async throws {
        let cases: [(ShellInterpreter, String, String)] = [
            (.sh, "printf 'hello-sh\\n'", "hello-sh\n"),
            (.bash, "printf 'hello-bash\\n'", "hello-bash\n"),
            (.zsh, "printf 'hello-zsh\\n'", "hello-zsh\n"),
            (.python3, "print('hello-py')", "hello-py\n")
        ]

        for (shell, script, expectedStdout) in cases where ShellScriptService.isAvailable(shell) {
            let result = try await ShellScriptService.execute(
                script: script,
                shell: shell,
                timeoutSeconds: 10
            )
            XCTAssertEqual(result.terminationStatus, 0)
            XCTAssertEqual(result.stdout, expectedStdout)
        }
    }

    func testShellScriptServiceClosesStandardInputWithNullDevice() async throws {
        let result = try await ShellScriptService.execute(
            script: "cat",
            shell: .sh,
            timeoutSeconds: 5
        )
        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.stdout, "")
    }

    func testShellScriptServiceReportsNonZeroExitAndStderr() async {
        do {
            _ = try await ShellScriptService.execute(
                script: "printf 'boom details\\n' >&2; exit 7",
                shell: .sh,
                timeoutSeconds: 5
            )
            XCTFail("Expected nonZeroExit error")
        } catch let error as ShellScriptError {
            XCTAssertEqual(error, .nonZeroExit(status: 7, stderr: "boom details\n"))
            XCTAssertEqual(error.errorDescription, "Shell script exited with status 7: boom details")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testShellScriptServiceRejectsEmptyScript() async {
        do {
            _ = try await ShellScriptService.execute(script: "  \n\t ", shell: .sh, timeoutSeconds: 5)
            XCTFail("Expected emptyScript error")
        } catch let error as ShellScriptError {
            XCTAssertEqual(error, .emptyScript)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testShellScriptServiceEnforcesTimeoutAndTaskCancellation() async {
        do {
            _ = try await ShellScriptService.executeUnclamped(
                script: "sleep 30",
                shell: .sh,
                timeout: 0.2
            )
            XCTFail("Expected timeout error")
        } catch let error as ShellScriptError {
            XCTAssertEqual(error, .timedOut(0.2))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let task = Task {
            try await ShellScriptService.execute(
                script: "sleep 30",
                shell: .sh,
                timeoutSeconds: 30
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

    func testShellScriptServiceCapsStdoutAndStderr() async throws {
        let script = """
            dd if=/dev/zero bs=1024 count=32 2>/dev/null | tr "\\0" "O"
            dd if=/dev/zero bs=1024 count=32 2>/dev/null | tr "\\0" "E" >&2
            """
        let result = try await ShellScriptService.executeUnclamped(
            script: script,
            shell: .sh,
            timeout: 10,
            maxStdoutBytes: 1_024,
            maxStderrBytes: 512
        )
        XCTAssertEqual(result.stdout.count, 1_024)
        XCTAssertEqual(result.stderr.count, 512)
    }

    func testShellScriptServiceCheckSyntaxValidatesWithoutExecuting() async throws {
        let tempMarker = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-syntax-noexec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempMarker) }

        let emptyResult = await ShellScriptService.checkSyntax(script: "   ", shell: .sh)
        XCTAssertFalse(emptyResult.succeeded)

        let validShell = await ShellScriptService.checkSyntax(
            script: "touch '\(tempMarker.path)'",
            shell: .sh
        )
        XCTAssertTrue(validShell.succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempMarker.path))

        let invalidShell = await ShellScriptService.checkSyntax(
            script: "if true; then echo 'unclosed'",
            shell: .sh
        )
        XCTAssertFalse(invalidShell.succeeded)
        XCTAssertNotNil(invalidShell.errorMessage)

        if ShellScriptService.isAvailable(.python3) {
            let validPython = await ShellScriptService.checkSyntax(
                script: "import pathlib\npathlib.Path('\(tempMarker.path)').write_text('x')",
                shell: .python3
            )
            XCTAssertTrue(validPython.succeeded)
            XCTAssertFalse(FileManager.default.fileExists(atPath: tempMarker.path))

            let invalidPython = await ShellScriptService.checkSyntax(
                script: "def broken(:\n    pass",
                shell: .python3
            )
            XCTAssertFalse(invalidPython.succeeded)
            XCTAssertNotNil(invalidPython.errorMessage)
        }
    }

    func testFormattedOutputTrimsTrailingNewlinesWhenEnabled() {
        XCTAssertEqual(ShellScriptService.formattedOutput("hello\n", trimTrailingNewline: true), "hello")
        XCTAssertEqual(ShellScriptService.formattedOutput("hello\r\n\n", trimTrailingNewline: true), "hello")
        XCTAssertEqual(ShellScriptService.formattedOutput("hello\n", trimTrailingNewline: false), "hello\n")
        XCTAssertEqual(ShellScriptService.formattedOutput("line1\nline2\n", trimTrailingNewline: true), "line1\nline2")
    }

    // MARK: - LiveMacroActionExecutor Output Routing & Abort

    func testExecutorIgnoreAndCopyToClipboardWorkWithoutAccessibility() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("prior-value", forType: .string)

        var deps = makeTestDependencies(accessibilityTrusted: false)
        deps.runShellScript = { _, _, _ in
            ShellScriptExecutionResult(stdout: "computed output\n")
        }
        let executor = LiveMacroActionExecutor(pasteboard: pasteboard, dependencies: deps)
        let macro = Macro(name: "Shell Test")

        // .ignore must not require Accessibility or touch clipboard
        try await executor.execute(
            action: MacroAction(
                kind: .executeShellScript(
                    script: "echo computed output",
                    shell: .zsh,
                    timeoutSeconds: 10,
                    outputMode: .ignore,
                    trimTrailingNewline: true
                )
            ),
            in: macro,
            isAborted: { false }
        )
        XCTAssertEqual(pasteboard.string(forType: .string), "prior-value")

        // .copyToClipboard must not require Accessibility and writes trimmed output
        try await executor.execute(
            action: MacroAction(
                kind: .executeShellScript(
                    script: "echo computed output",
                    shell: .zsh,
                    timeoutSeconds: 10,
                    outputMode: .copyToClipboard,
                    trimTrailingNewline: true
                )
            ),
            in: macro,
            isAborted: { false }
        )
        XCTAssertEqual(pasteboard.string(forType: .string), "computed output")

        // trimTrailingNewline == false preserves trailing newline
        try await executor.execute(
            action: MacroAction(
                kind: .executeShellScript(
                    script: "echo computed output",
                    shell: .zsh,
                    timeoutSeconds: 10,
                    outputMode: .copyToClipboard,
                    trimTrailingNewline: false
                )
            ),
            in: macro,
            isAborted: { false }
        )
        XCTAssertEqual(pasteboard.string(forType: .string), "computed output\n")
    }

    func testExecutorPasteResultRestoresClipboardAndRequiresAccessibility() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("original clipboard", forType: .string)

        // Without Accessibility, .pasteResult must fail with accessibilityPermissionMissing
        var untrustedDeps = makeTestDependencies(accessibilityTrusted: false)
        untrustedDeps.runShellScript = { _, _, _ in
            ShellScriptExecutionResult(stdout: "pasted value\n")
        }
        let untrustedExecutor = LiveMacroActionExecutor(pasteboard: pasteboard, dependencies: untrustedDeps)
        do {
            try await untrustedExecutor.execute(
                action: MacroAction(
                    kind: .executeShellScript(
                        script: "echo pasted value",
                        shell: .sh,
                        timeoutSeconds: 10,
                        outputMode: .pasteResult,
                        trimTrailingNewline: true
                    )
                ),
                in: Macro(name: "Untrusted Paste"),
                isAborted: { false }
            )
            XCTFail("Expected accessibilityPermissionMissing")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .accessibilityPermissionMissing)
        }

        // With Accessibility, .pasteResult pastes via Cmd+V and restores prior clipboard
        let postedKeystrokes = ShellTestBox<[Keystroke]>([])
        let clipboardDuringPaste = ShellTestBox<String?>(nil)
        var trustedDeps = makeTestDependencies(accessibilityTrusted: true)
        trustedDeps.runShellScript = { _, _, _ in
            ShellScriptExecutionResult(stdout: "pasted value\n")
        }
        trustedDeps.postKeystroke = { keystroke in
            postedKeystrokes.modify { $0.append(keystroke) }
            clipboardDuringPaste.value = pasteboard.string(forType: .string)
        }

        let trustedExecutor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            pastePreDelaySeconds: 0.01,
            pastePostDelaySeconds: 0.01,
            dependencies: trustedDeps
        )
        try await trustedExecutor.execute(
            action: MacroAction(
                kind: .executeShellScript(
                    script: "echo pasted value",
                    shell: .sh,
                    timeoutSeconds: 10,
                    outputMode: .pasteResult,
                    trimTrailingNewline: true
                )
            ),
            in: Macro(name: "Trusted Paste"),
            isAborted: { false }
        )

        XCTAssertEqual(postedKeystrokes.value, [Keystroke(key: .v, modifiers: [.command])])
        XCTAssertEqual(clipboardDuringPaste.value, "pasted value")
        XCTAssertEqual(pasteboard.string(forType: .string), "original clipboard")
    }

    func testExecutorTypeResultTypesUnicodeAndRequiresAccessibility() async throws {
        var untrustedDeps = makeTestDependencies(accessibilityTrusted: false)
        untrustedDeps.runShellScript = { _, _, _ in
            ShellScriptExecutionResult(stdout: "hi\n")
        }
        let untrustedExecutor = LiveMacroActionExecutor(dependencies: untrustedDeps)
        do {
            try await untrustedExecutor.execute(
                action: MacroAction(
                    kind: .executeShellScript(
                        script: "echo hi",
                        shell: .sh,
                        timeoutSeconds: 10,
                        outputMode: .typeResult,
                        trimTrailingNewline: true
                    )
                ),
                in: Macro(name: "Untrusted Type"),
                isAborted: { false }
            )
            XCTFail("Expected accessibilityPermissionMissing")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .accessibilityPermissionMissing)
        }

        let typedChars = ShellTestBox<[Character]>([])
        var trustedDeps = makeTestDependencies(accessibilityTrusted: true)
        trustedDeps.runShellScript = { _, _, _ in
            ShellScriptExecutionResult(stdout: "ok!\n")
        }
        trustedDeps.postUnicodeCharacter = { ch in
            typedChars.modify { $0.append(ch) }
        }
        let trustedExecutor = LiveMacroActionExecutor(dependencies: trustedDeps)
        try await trustedExecutor.execute(
            action: MacroAction(
                kind: .executeShellScript(
                    script: "echo ok!",
                    shell: .sh,
                    timeoutSeconds: 10,
                    outputMode: .typeResult,
                    trimTrailingNewline: true
                )
            ),
            in: Macro(name: "Trusted Type"),
            isAborted: { false }
        )
        XCTAssertEqual(String(typedChars.value), "ok!")
    }

    func testExecutorMapsScriptFailureToMacroRunnerScriptError() async {
        let executor = LiveMacroActionExecutor(dependencies: makeTestDependencies())
        do {
            try await executor.execute(
                action: MacroAction(
                    kind: .executeShellScript(
                        script: "printf 'bad arg\\n' >&2; exit 3",
                        shell: .sh,
                        timeoutSeconds: 10,
                        outputMode: .ignore,
                        trimTrailingNewline: true
                    )
                ),
                in: Macro(name: "Failure"),
                isAborted: { false }
            )
            XCTFail("Expected scriptError")
        } catch let error as MacroRunnerError {
            guard case .scriptError(let message) = error else {
                return XCTFail("Expected scriptError, got \(error)")
            }
            XCTAssertTrue(message.contains("3"))
            XCTAssertTrue(message.contains("bad arg"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testMacroRunnerAbortTerminatesRunningShellScript() async {
        let executor = LiveMacroActionExecutor(dependencies: makeTestDependencies())
        let runner = MacroRunner(executor: executor)
        let macro = Macro(
            name: "Slow Script",
            actions: [
                MacroAction(
                    kind: .executeShellScript(
                        script: "sleep 30",
                        shell: .sh,
                        timeoutSeconds: 30,
                        outputMode: .ignore,
                        trimTrailingNewline: true
                    )
                )
            ]
        )

        let runTask = Task { @MainActor in
            await runner.run(macro: macro)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        runner.abort()

        let log = await runTask.value
        XCTAssertTrue(log.aborted)
        XCTAssertFalse(log.succeeded)
    }

    // MARK: - Import Security & Privilege Gating

    func testImportEmitsDirectAndTransitiveShellScriptWarningsAndStripsHotkeys() {
        let shellLeaf = Macro(
            name: "Shell Leaf",
            actions: [
                MacroAction(
                    kind: .executeShellScript(
                        script: "whoami",
                        shell: .zsh,
                        timeoutSeconds: 10,
                        outputMode: .copyToClipboard,
                        trimTrailingNewline: true
                    )
                )
            ],
            keyboardShortcut: Keystroke(key: .s, modifiers: [.control, .option, .command])
        )
        let nestedCaller = Macro(
            name: "Nested Shell Caller",
            actions: [MacroAction(kind: .executeMacro(macroID: shellLeaf.id))],
            keyboardShortcut: Keystroke(key: .n, modifiers: [.control, .option, .command])
        )

        let existingLocalShell = Macro(
            name: "Local Shell Macro",
            actions: [
                MacroAction(
                    kind: .executeShellScript(
                        script: "id",
                        shell: .bash,
                        timeoutSeconds: 15,
                        outputMode: .ignore,
                        trimTrailingNewline: true
                    )
                )
            ]
        )
        let externalCaller = Macro(
            name: "External Shell Caller",
            actions: [MacroAction(kind: .executeMacro(macroID: existingLocalShell.id))],
            keyboardShortcut: Keystroke(key: .e, modifiers: [.control, .option, .command])
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [shellLeaf, nestedCaller, externalCaller]),
            existingMacros: [existingLocalShell],
            installedBundleIDs: []
        )

        XCTAssertTrue(plan.hasHighRiskActions)
        XCTAssertTrue(
            plan.securityWarnings.contains {
                $0.macroName == "Shell Leaf" && $0.kind == .shellScript && $0.detail.contains("whoami")
            }
        )
        XCTAssertTrue(
            plan.securityWarnings.contains {
                $0.macroName == "External Shell Caller" && $0.kind == .shellScript
            }
        )

        XCTAssertNil(plan.importedMacros[0].keyboardShortcut)
        XCTAssertNil(plan.importedMacros[1].keyboardShortcut)
        XCTAssertNil(plan.importedMacros[2].keyboardShortcut)

        let strippedNames = Set(plan.strippedHotkeys.map(\.macroName))
        XCTAssertTrue(strippedNames.contains("Shell Leaf"))
        XCTAssertTrue(strippedNames.contains("Nested Shell Caller"))
        XCTAssertTrue(strippedNames.contains("External Shell Caller"))
    }

    func testShellScriptServiceTerminatesBackgroundChildOnTimeoutAndCancel() async throws {
        let timeoutPIDFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-bg-timeout-\(UUID().uuidString).pid")
        let cancelPIDFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-bg-cancel-\(UUID().uuidString).pid")
        defer {
            try? FileManager.default.removeItem(at: timeoutPIDFile)
            try? FileManager.default.removeItem(at: cancelPIDFile)
        }

        // 1. Timeout terminates backgrounded child (`sleep 60 & wait`)
        let timeoutScript = "sleep 60 & echo $! > '\(timeoutPIDFile.path)'; wait"
        do {
            _ = try await ShellScriptService.executeUnclamped(
                script: timeoutScript,
                shell: .sh,
                timeout: 0.3
            )
            XCTFail("Expected timeout error")
        } catch let error as ShellScriptError {
            XCTAssertEqual(error, .timedOut(0.3))
        }

        let timedOutChildPID = try readPID(from: timeoutPIDFile)
        defer { _ = kill(timedOutChildPID, SIGKILL) }
        XCTAssertEqual(kill(timedOutChildPID, 0), -1)
        XCTAssertEqual(errno, ESRCH)

        // 2. Task cancellation terminates backgrounded child (`sleep 60 & wait`)
        let cancelScript = "sleep 60 & echo $! > '\(cancelPIDFile.path)'; wait"
        let task = Task {
            try await ShellScriptService.execute(
                script: cancelScript,
                shell: .sh,
                timeoutSeconds: 30
            )
        }
        let cancelledChildPID = try await waitForPID(from: cancelPIDFile)
        defer { _ = kill(cancelledChildPID, SIGKILL) }

        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }

        XCTAssertEqual(kill(cancelledChildPID, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testShellScriptServiceEscalatesToSigkillForSigtermIgnoringScript() async throws {
        let timeoutPIDFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-sigterm-timeout-\(UUID().uuidString).pid")
        let cancelPIDFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-sigterm-cancel-\(UUID().uuidString).pid")
        defer {
            try? FileManager.default.removeItem(at: timeoutPIDFile)
            try? FileManager.default.removeItem(at: cancelPIDFile)
        }

        // 1. Timeout escalates to SIGKILL for a script ignoring SIGTERM
        let timeoutScript = "trap '' TERM; echo $$ > '\(timeoutPIDFile.path)'; sleep 60"
        do {
            _ = try await ShellScriptService.executeUnclamped(
                script: timeoutScript,
                shell: .sh,
                timeout: 0.25
            )
            XCTFail("Expected timeout error")
        } catch let error as ShellScriptError {
            XCTAssertEqual(error, .timedOut(0.25))
        }

        let timedOutPID = try readPID(from: timeoutPIDFile)
        defer { _ = kill(-timedOutPID, SIGKILL) }
        XCTAssertEqual(kill(timedOutPID, 0), -1)
        XCTAssertEqual(errno, ESRCH)

        // 2. Task cancellation escalates to SIGKILL for a script ignoring SIGTERM
        let cancelScript = "trap '' TERM; echo $$ > '\(cancelPIDFile.path)'; sleep 60"
        let task = Task {
            try await ShellScriptService.execute(
                script: cancelScript,
                shell: .sh,
                timeoutSeconds: 30
            )
        }
        let cancelledPID = try await waitForPID(from: cancelPIDFile)
        defer { _ = kill(-cancelledPID, SIGKILL) }

        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }

        XCTAssertEqual(kill(cancelledPID, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testImportShellScriptWarningTruncatesLargeScriptsAndRedactsSecrets() throws {
        let longBody = String(repeating: "echo step; ", count: 30)
        let secretScript = """
            export API_TOKEN=super-secret-value-12345
            echo starting
            \(longBody)
            """
        let macro = Macro(
            name: "Secret Script Macro",
            actions: [
                MacroAction(
                    kind: .executeShellScript(
                        script: secretScript,
                        shell: .zsh,
                        timeoutSeconds: 10,
                        outputMode: .ignore,
                        trimTrailingNewline: true
                    )
                )
            ]
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [macro]),
            existingMacros: [],
            installedBundleIDs: []
        )

        let warning = try XCTUnwrap(
            plan.securityWarnings.first {
                $0.macroName == "Secret Script Macro" && $0.kind == .shellScript
            }
        )
        XCTAssertFalse(warning.detail.contains("super-secret-value-12345"))
        XCTAssertTrue(warning.detail.contains("[redacted sensitive line]"))
        XCTAssertTrue(warning.detail.hasPrefix("[Zsh] "))
        XCTAssertTrue(warning.detail.hasSuffix("…"))
        XCTAssertLessThanOrEqual(warning.detail.count, 180)
    }

    private func readPID(from url: URL) throws -> pid_t {
        let raw = try String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = pid_t(raw), pid > 0 else {
            throw XCTSkip("Failed to read valid PID from \(url.path): \(raw)")
        }
        return pid
    }

    private func waitForPID(from url: URL, timeoutSeconds: TimeInterval = 2.0) async throws -> pid_t {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let raw = try? String(contentsOf: url, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
                let pid = pid_t(raw),
                pid > 0
            {
                return pid
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return try readPID(from: url)
    }
}
