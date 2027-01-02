import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private final class RecordingTestExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedKinds: [MacroActionKind] = []

    var recorded: [MacroActionKind] {
        lock.withLock { recordedKinds }
    }

    func reset() {
        lock.withLock { recordedKinds.removeAll() }
    }

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() { throw MacroRunnerError.aborted }
        lock.withLock {
            recordedKinds.append(action.kind)
        }
    }
}

@MainActor
final class MacroExecutionScopeTests: XCTestCase {
    private func makeAppState(
        macros: [Macro],
        executor: MacroActionExecutor
    ) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-scope-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let runner = MacroRunner(executor: executor)
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            runner: runner
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        return appState
    }

    private func waitForCompletion(
        runner: MacroRunner,
        completionCount: () -> Int,
        expected: Int
    ) async {
        for _ in 0..<80 where completionCount() < expected || runner.isRunning {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testAppStateRunSingleStepAndRunFromStep() async throws {
        let step1 = MacroAction(kind: .typedText(text: "First"))
        let step2 = MacroAction(kind: .typedText(text: "Second"))
        let step3 = MacroAction(kind: .typedText(text: "Third"))
        let macro = Macro(name: "Multi", actions: [step1, step2, step3])

        let executor = RecordingTestExecutor()
        let appState = try makeAppState(macros: [macro], executor: executor)
        var completions = 0
        appState.runner.onRunCompleted = { _, _, _ in completions += 1 }

        appState.runSingleStep(actionID: step2.id, in: macro.id)
        await waitForCompletion(runner: appState.runner, completionCount: { completions }, expected: 1)

        XCTAssertEqual(executor.recorded, [.typedText(text: "Second")])
        XCTAssertEqual(appState.macros.first?.runLogs.count, 0)

        executor.reset()
        appState.runMacroFromStep(actionID: step2.id, in: macro.id)
        await waitForCompletion(runner: appState.runner, completionCount: { completions }, expected: 2)

        XCTAssertEqual(executor.recorded, [.typedText(text: "Second"), .typedText(text: "Third")])
        XCTAssertEqual(appState.macros.first?.runLogs.count, 1)
    }

    func testRetryFailedStepResumesOrFallsBackWhenDeleted() async throws {
        let step1 = MacroAction(kind: .typedText(text: "One"))
        let step2 = MacroAction(kind: .typedText(text: "Two"))
        let step3 = MacroAction(kind: .typedText(text: "Three"))
        let macro = Macro(name: "Recoverable", actions: [step1, step2, step3])

        let executor = RecordingTestExecutor()
        let appState = try makeAppState(macros: [macro], executor: executor)
        var completions = 0
        appState.runner.onRunCompleted = { _, _, _ in completions += 1 }

        let failure = MacroRunFailure(
            macroID: macro.id,
            macroName: macro.name,
            failedActionID: step2.id,
            failedStepIndex: 2,
            totalSteps: 3,
            failedActionSummary: step2.kind.summary,
            errorKind: .elementNotFound,
            message: "Element missing"
        )

        appState.retryFailedStep(failure)
        await waitForCompletion(runner: appState.runner, completionCount: { completions }, expected: 1)
        XCTAssertEqual(executor.recorded, [.typedText(text: "Two"), .typedText(text: "Three")])

        // Delete the failed step and verify clean fallback to a full macro run
        executor.reset()
        appState.deleteAction(id: step2.id, from: macro.id)
        appState.retryFailedStep(failure)
        await waitForCompletion(runner: appState.runner, completionCount: { completions }, expected: 2)
        XCTAssertEqual(executor.recorded, [.typedText(text: "One"), .typedText(text: "Three")])
    }

    func testRetryFailedStepWithMissingMacroShowsToast() throws {
        let executor = RecordingTestExecutor()
        let appState = try makeAppState(macros: [], executor: executor)

        let failure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Deleted",
            failedActionID: UUID(),
            failedStepIndex: 1,
            totalSteps: 1,
            errorKind: .elementNotFound,
            message: "Missing"
        )

        appState.retryFailedStep(failure)
        XCTAssertEqual(appState.feedbackStore.statusMessage, "That macro no longer exists")
        XCTAssertTrue(executor.recorded.isEmpty)
    }
}
