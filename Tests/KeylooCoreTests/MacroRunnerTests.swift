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

    @MainActor
    func testRunnerHandlesDuplicateMacroIDsWithoutCrashing() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let sharedID = UUID()
        let first = Macro(id: sharedID, name: "First", actions: [MacroAction(kind: .typedText(text: "A"))])
        let second = Macro(id: sharedID, name: "Duplicate", actions: [MacroAction(kind: .typedText(text: "B"))])

        let log = await runner.run(macro: first, allMacros: [first, second])
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "A")])
    }

    @MainActor
    func testRunnerClampsIntMaxRepeatCount() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Huge Repeat",
            actions: [MacroAction(kind: .typedText(text: "x"))],
            repeatCount: 1
        )

        let log = await runner.run(macro: macro, repeatCount: Int.max, allMacros: [macro])
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(log.executedActionCount, MacroLimits.maxRepeatCount)
    }

    func testWaitDurationClampingHandlesExtremeAndNonFiniteValues() {
        XCTAssertEqual(MacroLimits.clampWaitSeconds(1e300), MacroLimits.maxWaitSeconds)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(.infinity), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(-.infinity), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(.nan), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(-5.0), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(2.5), 2.5)
    }

    @MainActor
    func testRunnerStopsExponentialAcyclicDAGAtActionBudget() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        // Acyclic 15-level binary DAG: level i calls level i+1 twice (~32,768 leaf actions without budget).
        // Depth 15 stays within maxNestingDepth (16) so it deterministically hits maxTotalExecutedActions (10,000).
        let ids = (0..<15).map { _ in UUID() }
        var macros: [Macro] = []
        for i in 0..<14 {
            macros.append(
                Macro(
                    id: ids[i],
                    name: "Node \(i)",
                    actions: [
                        MacroAction(kind: .executeMacro(macroID: ids[i + 1])),
                        MacroAction(kind: .executeMacro(macroID: ids[i + 1]))
                    ]
                )
            )
        }
        macros.append(
            Macro(
                id: ids[14],
                name: "Leaf",
                actions: [MacroAction(kind: .typedText(text: "leaf"))]
            )
        )

        let log = await runner.run(macro: macros[0], allMacros: macros)
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.executedActionCount, MacroLimits.maxTotalExecutedActions)
        XCTAssertTrue(log.errorMessage?.contains("maximum limit") == true)
    }

    @MainActor
    func testRunnerStopsWhenExceedingMaxNestingDepth() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let chainCount = MacroLimits.maxNestingDepth + 2
        let ids = (0..<chainCount).map { _ in UUID() }
        var macros: [Macro] = []
        for i in 0..<(chainCount - 1) {
            macros.append(
                Macro(
                    id: ids[i],
                    name: "Chain \(i)",
                    actions: [MacroAction(kind: .executeMacro(macroID: ids[i + 1]))]
                )
            )
        }
        macros.append(
            Macro(
                id: ids[chainCount - 1],
                name: "Tail",
                actions: [MacroAction(kind: .typedText(text: "done"))]
            )
        )

        let log = await runner.run(macro: macros[0], allMacros: macros)
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertTrue(log.errorMessage?.contains("maximum nested macro depth") == true)
    }
}
