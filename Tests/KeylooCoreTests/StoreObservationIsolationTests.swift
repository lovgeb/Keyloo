import Combine
import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class StoreObservationIsolationTests: XCTestCase {
    private func makeAppState(macros: [Macro] = []) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-store-isolation-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0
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

    func testSearchKeystrokesEmitZeroSelectionAndActionFocusChanges() throws {
        let macro = Macro(
            name: "Daily Standup",
            actions: [MacroAction(kind: .typedText(text: "Hello"))]
        )
        let appState = try makeAppState(macros: [macro])
        appState.selectedMacroID = macro.id

        var searchChangeCount = 0
        var selectionChangeCount = 0
        var actionFocusChangeCount = 0

        let searchCancellable = appState.searchStore.objectWillChange.sink {
            searchChangeCount += 1
        }
        let selectionCancellable = appState.selectionStore.objectWillChange.sink {
            selectionChangeCount += 1
        }
        let actionFocusCancellable = appState.actionFocusStore.objectWillChange.sink {
            actionFocusChangeCount += 1
        }
        defer {
            searchCancellable.cancel()
            selectionCancellable.cancel()
            actionFocusCancellable.cancel()
        }

        for index in 1...50 {
            appState.searchStore.searchQuery = "query-\(index)"
        }

        XCTAssertEqual(searchChangeCount, 50)
        XCTAssertEqual(selectionChangeCount, 0)
        XCTAssertEqual(actionFocusChangeCount, 0)
    }

    func testFocusedActionChangesEmitZeroSelectionAndActionFocusChanges() throws {
        let step1 = MacroAction(kind: .typedText(text: "First"))
        let step2 = MacroAction(kind: .typedText(text: "Second"))
        let macro = Macro(name: "Navigate Steps", actions: [step1, step2])
        let appState = try makeAppState(macros: [macro])
        appState.selectedMacroID = macro.id

        var selectionChangeCount = 0
        var actionFocusChangeCount = 0

        let selectionCancellable = appState.selectionStore.objectWillChange.sink {
            selectionChangeCount += 1
        }
        let actionFocusCancellable = appState.actionFocusStore.objectWillChange.sink {
            actionFocusChangeCount += 1
        }
        defer {
            selectionCancellable.cancel()
            actionFocusCancellable.cancel()
        }

        for index in 0..<100 {
            switch index % 3 {
            case 0:
                appState.focusedActionID = step1.id
            case 1:
                appState.focusedActionID = step2.id
            default:
                appState.focusedActionID = nil
            }
        }

        XCTAssertEqual(selectionChangeCount, 0)
        XCTAssertEqual(actionFocusChangeCount, 0)
        XCTAssertEqual(appState.focusedActionID, step1.id)
        XCTAssertEqual(appState.actionFocusStore.focusedActionID, step1.id)
    }

    func testHighlightActionForSelectedMacroEmitsOnlyOnActionFocusStore() throws {
        let step1 = MacroAction(kind: .typedText(text: "First"))
        let step2 = MacroAction(kind: .typedText(text: "Second"))
        let macro = Macro(name: "Inspect Failure", actions: [step1, step2])
        let appState = try makeAppState(macros: [macro])
        appState.selectedMacroID = macro.id

        var selectionChangeCount = 0
        var actionFocusChangeCount = 0

        let selectionCancellable = appState.selectionStore.objectWillChange.sink {
            selectionChangeCount += 1
        }
        let actionFocusCancellable = appState.actionFocusStore.objectWillChange.sink {
            actionFocusChangeCount += 1
        }
        defer {
            selectionCancellable.cancel()
            actionFocusCancellable.cancel()
        }

        appState.highlightAction(id: step2.id, in: macro.id)

        XCTAssertEqual(selectionChangeCount, 0)
        XCTAssertGreaterThan(actionFocusChangeCount, 0)
        XCTAssertEqual(appState.actionFocusStore.highlightedActionID, step2.id)
        XCTAssertEqual(appState.actionFocusStore.highlightRevision, 1)

        let previousActionFocusCount = actionFocusChangeCount
        appState.highlightAction(id: step2.id, in: macro.id)

        XCTAssertEqual(selectionChangeCount, 0)
        XCTAssertGreaterThan(actionFocusChangeCount, previousActionFocusCount)
        XCTAssertEqual(appState.actionFocusStore.highlightedActionID, step2.id)
        XCTAssertEqual(appState.actionFocusStore.highlightRevision, 2)
    }

    func testSelectingDifferentMacroResetsActionFocusAndHighlight() throws {
        let step1 = MacroAction(kind: .typedText(text: "First"))
        let macro1 = Macro(name: "Alpha", actions: [step1])
        let macro2 = Macro(name: "Beta", actions: [])
        let appState = try makeAppState(macros: [macro1, macro2])

        appState.selectedMacroID = macro1.id
        appState.focusedActionID = step1.id
        appState.highlightAction(id: step1.id, in: macro1.id)

        var selectionChangeCount = 0
        var actionFocusChangeCount = 0

        let selectionCancellable = appState.selectionStore.objectWillChange.sink {
            selectionChangeCount += 1
        }
        let actionFocusCancellable = appState.actionFocusStore.objectWillChange.sink {
            actionFocusChangeCount += 1
        }
        defer {
            selectionCancellable.cancel()
            actionFocusCancellable.cancel()
        }

        appState.selectedMacroID = macro2.id

        XCTAssertEqual(selectionChangeCount, 1)
        XCTAssertEqual(actionFocusChangeCount, 1)
        XCTAssertEqual(appState.selectedMacroID, macro2.id)
        XCTAssertNil(appState.focusedActionID)
        XCTAssertNil(appState.actionFocusStore.focusedActionID)
        XCTAssertNil(appState.actionFocusStore.highlightedActionID)
    }
}
