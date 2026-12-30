import KeylooCore
import KeylooEngine
import XCTest

private final class MockExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var recorded: [MacroActionKind] = []

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() { throw MacroRunnerError.aborted }
        lock.withLock {
            recorded.append(action.kind)
        }
    }
}

final class MacroRunnerTests: XCTestCase {
    @MainActor
    func testExecutesSequenceAndRepeatCount() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Repeat Test",
            actions: [
                MacroAction(kind: .typedText(text: "A")),
                MacroAction(kind: .systemKeystroke(Keystroke(key: .return)))
            ],
            repeatCount: 3
        )

        let log = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertTrue(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.executedActionCount, 6)
        XCTAssertEqual(mock.recorded.count, 6)
    }

    @MainActor
    func testDetectsRecursiveMacroCycle() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let idA = UUID()
        let idB = UUID()
        let macroA = Macro(id: idA, name: "A", actions: [MacroAction(kind: .executeMacro(macroID: idB))])
        let macroB = Macro(id: idB, name: "B", actions: [MacroAction(kind: .executeMacro(macroID: idA))])

        let log = await runner.run(macro: macroA, allMacros: [macroA, macroB])
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertTrue(log.errorMessage?.contains("recursion") == true)
    }

    @MainActor
    func testCyborgWaitPausesAndResumes() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Cyborg",
            actions: [
                MacroAction(kind: .typedText(text: "Before")),
                MacroAction(kind: .cyborgWait(prompt: "Check result", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "After"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.cyborgPrompt, "Check result")
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before")])

        runner.resumeCyborgWait()
        let log = await task.value
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before"), .typedText(text: "After")])
    }

    @MainActor
    func testCyborgWaitAbortsCleanly() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Abortable",
            actions: [
                MacroAction(kind: .cyborgWait(prompt: "Stop me", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "Never"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        runner.abort()

        let log = await task.value
        XCTAssertFalse(log.succeeded)
        XCTAssertTrue(log.aborted)
        XCTAssertTrue(mock.recorded.isEmpty)
    }
}
