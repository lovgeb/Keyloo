import Foundation
import XCTest

@testable import KeylooEngine

final class AppleScriptServiceTests: XCTestCase {
    func testCompileEmptyAndWhitespaceInputReturnsErrorWithoutDispatch() async {
        let emptyResult = await AppleScriptService.compile("")
        XCTAssertEqual(
            emptyResult,
            AppleScriptCompileResult(succeeded: false, errorMessage: "Script is empty.")
        )

        let whitespaceResult = await AppleScriptService.compile("   \n\t  ") { _ in
            XCTFail("Compiler should not be invoked for whitespace-only scripts")
            return AppleScriptCompileResult(succeeded: true)
        }
        XCTAssertEqual(
            whitespaceResult,
            AppleScriptCompileResult(succeeded: false, errorMessage: "Script is empty.")
        )
    }

    func testCompileValidScriptSucceeds() async {
        let result = await AppleScriptService.compile("return 1 + 1")
        XCTAssertEqual(result, AppleScriptCompileResult(succeeded: true))
    }

    func testCompileSyntaxErrorReturnsMessageAndRange() async {
        let result = await AppleScriptService.compile("set x to (")
        XCTAssertFalse(result.succeeded)
        XCTAssertNotNil(result.errorMessage)
        XCTAssertFalse(result.errorMessage?.isEmpty ?? true)
        XCTAssertNotNil(result.errorLocation)
        XCTAssertNotNil(result.errorLength)
    }

    @MainActor
    func testCompileExecutesOffMainThread() async {
        let result = await AppleScriptService.compile("return 1") { _ in
            AppleScriptCompileResult(succeeded: !Thread.isMainThread)
        }
        XCTAssertTrue(result.succeeded, "AppleScript compilation should execute on a background thread")
    }

    @MainActor
    func testCompileDoesNotBlockMainThread() async {
        let allowFinish = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)

        let compileTask = Task {
            await AppleScriptService.compile("return 1") { _ in
                started.signal()
                let waitResult = allowFinish.wait(timeout: .now() + 5)
                return AppleScriptCompileResult(
                    succeeded: waitResult == .success && !Thread.isMainThread
                )
            }
        }

        let didStart = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: started.wait(timeout: .now() + 5) == .success)
            }
        }
        XCTAssertTrue(didStart, "Background compilation should start promptly")

        let mainWorkRan = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.main.async {
                continuation.resume(returning: true)
            }
        }
        XCTAssertTrue(mainWorkRan, "Main thread should remain responsive while AppleScript compilation is in flight")

        allowFinish.signal()
        let result = await compileTask.value
        XCTAssertEqual(result, AppleScriptCompileResult(succeeded: true))
    }
}
