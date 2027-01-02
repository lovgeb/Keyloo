import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class AppStateReorderingTests: XCTestCase {
    private func makeAppState(macros: [Macro]) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-reorder-tests-\(UUID().uuidString)", isDirectory: true)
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

    func testMoveMacroUpDownBoundariesAndUndoRedo() throws {
        let m1 = Macro(name: "First")
        let m2 = Macro(name: "Second")
        let m3 = Macro(name: "Third")
        let appState = try makeAppState(macros: [m1, m2, m3])

        // Boundary and invalid moves should be no-ops without recording undo
        XCTAssertFalse(appState.moveMacro(id: m1.id, offset: -1))
        XCTAssertFalse(appState.moveMacro(id: m3.id, offset: 1))
        XCTAssertFalse(appState.moveMacro(id: m2.id, offset: 0))
        XCTAssertFalse(appState.moveMacro(id: UUID(), offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [m1.id, m2.id, m3.id])
        XCTAssertFalse(appState.canUndo)

        // Move second macro up
        XCTAssertTrue(appState.moveMacro(id: m2.id, offset: -1))
        XCTAssertEqual(appState.macros.map(\.id), [m2.id, m1.id, m3.id])
        XCTAssertTrue(appState.canUndo)

        // Move first macro down
        XCTAssertTrue(appState.moveMacro(id: m1.id, offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [m2.id, m3.id, m1.id])

        // Undo & Redo preserve order history
        appState.undo()
        XCTAssertEqual(appState.macros.map(\.id), [m2.id, m1.id, m3.id])
        appState.undo()
        XCTAssertEqual(appState.macros.map(\.id), [m1.id, m2.id, m3.id])
        appState.redo()
        XCTAssertEqual(appState.macros.map(\.id), [m2.id, m1.id, m3.id])
    }

    func testMoveActionUpDownBoundariesAndUndoRedo() throws {
        let a1 = MacroAction(kind: .typedText(text: "One"))
        let a2 = MacroAction(kind: .typedText(text: "Two"))
        let a3 = MacroAction(kind: .typedText(text: "Three"))
        let macro = Macro(name: "Steps", actions: [a1, a2, a3])
        let appState = try makeAppState(macros: [macro])

        // Boundary and invalid moves should be no-ops without recording undo
        XCTAssertFalse(appState.moveAction(id: a1.id, in: macro.id, offset: -1))
        XCTAssertFalse(appState.moveAction(id: a3.id, in: macro.id, offset: 1))
        XCTAssertFalse(appState.moveAction(id: a2.id, in: macro.id, offset: 0))
        XCTAssertFalse(appState.moveAction(id: UUID(), in: macro.id, offset: 1))
        XCTAssertFalse(appState.moveAction(id: a2.id, in: UUID(), offset: -1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id])
        XCTAssertFalse(appState.canUndo)

        // Move third step up
        XCTAssertTrue(appState.moveAction(id: a3.id, in: macro.id, offset: -1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a3.id, a2.id])
        XCTAssertTrue(appState.canUndo)

        // Move first step down
        XCTAssertTrue(appState.moveAction(id: a1.id, in: macro.id, offset: 1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a3.id, a1.id, a2.id])

        // Undo & Redo preserve action order history
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a3.id, a2.id])
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id])
        appState.redo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a3.id, a2.id])
    }

    func testFilteringAndFocusedActionScopingForShortcuts() throws {
        let a1 = MacroAction(kind: .typedText(text: "Step 1"))
        let a2 = MacroAction(kind: .typedText(text: "Step 2"))
        let m1 = Macro(name: "Alpha", actions: [a1, a2])
        let m2 = Macro(name: "Beta", actions: [])
        let appState = try makeAppState(macros: [m1, m2])

        appState.selectedMacroID = m1.id
        XCTAssertFalse(appState.canMoveMacro(id: m1.id, offset: -1))
        XCTAssertTrue(appState.canMoveMacro(id: m1.id, offset: 1))

        // Filtering disables macro reordering
        appState.searchStore.searchQuery = "Alpha"
        XCTAssertFalse(appState.canMoveMacro(id: m1.id, offset: 1))
        XCTAssertFalse(appState.canMoveSelectedItem(offset: 1))
        XCTAssertFalse(appState.moveSelectedItem(offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [m1.id, m2.id])

        // Focusing an action step allows reordering that step even while sidebar is filtered
        appState.focusedActionID = a1.id
        XCTAssertFalse(appState.canMoveSelectedItem(offset: -1))
        XCTAssertTrue(appState.canMoveSelectedItem(offset: 1))
        XCTAssertTrue(appState.moveSelectedItem(offset: 1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a2.id, a1.id])
        XCTAssertEqual(appState.macros.map(\.id), [m1.id, m2.id])

        // Recording a hotkey suppresses shortcut reordering
        appState.isRecordingHotkey = true
        XCTAssertFalse(appState.canMoveSelectedItem(offset: -1))
        XCTAssertFalse(appState.moveSelectedItem(offset: -1))
        appState.isRecordingHotkey = false

        // Clearing search and step focus allows moving the selected macro
        appState.focusedActionID = nil
        appState.searchStore.searchQuery = ""
        XCTAssertTrue(appState.canMoveSelectedItem(offset: 1))
        XCTAssertTrue(appState.moveSelectedItem(offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [m2.id, m1.id])
    }

    func testStepInsertDuplicateToggleAndMoveHelpersWithUndoRedo() throws {
        let appRef = AppReference(bundleID: "com.apple.Notes", name: "Notes")
        let a1 = MacroAction(
            kind: .typedText(text: "First"),
            appScope: appRef,
            waitBeforeSeconds: 1.5,
            shouldAutoLaunchApp: true,
            isEnabled: true
        )
        let a2 = MacroAction(kind: .typedText(text: "Second"))
        let macro = Macro(name: "Edit Flow", actions: [a1, a2])
        let appState = try makeAppState(macros: [macro])

        // 1. Insert with bounds clamping (negative -> 0, overflow -> count, middle -> exact index)
        appState.insertAction(.manualWait(seconds: 0.5), in: macro.id, at: -5)
        XCTAssertEqual(appState.macros[0].actions.count, 3)
        XCTAssertEqual(appState.macros[0].actions[0].kind, .manualWait(seconds: 0.5))

        appState.insertAction(.manualWait(seconds: 2.0), in: macro.id, at: 99)
        XCTAssertEqual(appState.macros[0].actions.count, 4)
        XCTAssertEqual(appState.macros[0].actions[3].kind, .manualWait(seconds: 2.0))

        appState.insertAction(.typedText(text: "Middle"), in: macro.id, at: 2)
        XCTAssertEqual(appState.macros[0].actions.count, 5)
        XCTAssertEqual(appState.macros[0].actions[2].kind, .typedText(text: "Middle"))

        // Undo removes the middle insert in one step
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.count, 4)

        // 2. Duplicate inserts copy at index + 1 with distinct UUID and identical config
        appState.duplicateAction(id: a1.id, in: macro.id)
        XCTAssertEqual(appState.macros[0].actions.count, 5)
        let original = appState.macros[0].actions[1]
        let duplicated = appState.macros[0].actions[2]
        XCTAssertEqual(original.id, a1.id)
        XCTAssertNotEqual(duplicated.id, original.id)
        XCTAssertEqual(duplicated.kind, original.kind)
        XCTAssertEqual(duplicated.appScope, original.appScope)
        XCTAssertEqual(duplicated.waitBeforeSeconds, original.waitBeforeSeconds)
        XCTAssertEqual(duplicated.shouldAutoLaunchApp, original.shouldAutoLaunchApp)
        XCTAssertEqual(duplicated.isEnabled, original.isEnabled)

        // Undo removes duplicated step in one step
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.count, 4)

        // 3. Toggle enabled flips isEnabled and Undo restores prior state
        appState.toggleActionEnabled(id: a1.id, in: macro.id)
        XCTAssertFalse(appState.macros[0].actions[1].isEnabled)
        appState.undo()
        XCTAssertTrue(appState.macros[0].actions[1].isEnabled)

        // 4. moveActionUp / moveActionDown shift by one and respect boundaries
        XCTAssertTrue(appState.moveActionUp(id: a1.id, in: macro.id))
        XCTAssertEqual(appState.macros[0].actions[0].id, a1.id)
        XCTAssertFalse(appState.moveActionUp(id: a1.id, in: macro.id))
        XCTAssertTrue(appState.moveActionDown(id: a1.id, in: macro.id))
        XCTAssertEqual(appState.macros[0].actions[1].id, a1.id)
    }

    func testCanMoveMacroAtIndexMatchesIDAcrossSearchQueries() throws {
        let m1 = Macro(name: "Alpha")
        let m2 = Macro(name: "Beta")
        let m3 = Macro(name: "Gamma")
        let appState = try makeAppState(macros: [m1, m2, m3])

        let queries = ["", "Alpha", "   ", "\t\n"]
        let offsets = [-2, -1, 0, 1, 2]

        for query in queries {
            appState.searchStore.searchQuery = query
            let filtered = appState.searchStore.filteredMacros(from: appState.macros)

            for (index, macro) in filtered.enumerated() {
                for offset in offsets {
                    let expected = appState.canMoveMacro(id: macro.id, offset: offset)
                    let actual = appState.canMoveMacro(at: index, offset: offset)
                    XCTAssertEqual(
                        actual,
                        expected,
                        "Mismatch for query='\(query)' index=\(index) offset=\(offset)"
                    )
                }
            }
        }
    }

    func testCanMoveMacroAtIndexBoundariesAndEdgeCases() throws {
        // Empty library
        let emptyState = try makeAppState(macros: [])
        XCTAssertFalse(emptyState.canMoveMacro(at: 0, offset: -1))
        XCTAssertFalse(emptyState.canMoveMacro(at: 0, offset: 1))
        XCTAssertFalse(emptyState.canMoveMacro(at: 0, offset: 0))

        // Single-item library
        let singleState = try makeAppState(macros: [Macro(name: "Solo")])
        XCTAssertFalse(singleState.canMoveMacro(at: 0, offset: -1))
        XCTAssertFalse(singleState.canMoveMacro(at: 0, offset: 1))
        XCTAssertFalse(singleState.canMoveMacro(at: 0, offset: 0))

        // Multi-item library boundaries, out-of-bounds indices, zero & extreme offsets
        let multiState = try makeAppState(macros: [
            Macro(name: "First"),
            Macro(name: "Second"),
            Macro(name: "Third")
        ])
        XCTAssertFalse(multiState.canMoveMacro(at: 0, offset: -1))
        XCTAssertTrue(multiState.canMoveMacro(at: 0, offset: 1))
        XCTAssertTrue(multiState.canMoveMacro(at: 1, offset: -1))
        XCTAssertTrue(multiState.canMoveMacro(at: 1, offset: 1))
        XCTAssertTrue(multiState.canMoveMacro(at: 2, offset: -1))
        XCTAssertFalse(multiState.canMoveMacro(at: 2, offset: 1))

        // Zero offset
        XCTAssertFalse(multiState.canMoveMacro(at: 1, offset: 0))

        // Out-of-bounds indices
        XCTAssertFalse(multiState.canMoveMacro(at: -1, offset: 1))
        XCTAssertFalse(multiState.canMoveMacro(at: -1, offset: -1))
        XCTAssertFalse(multiState.canMoveMacro(at: 3, offset: -1))
        XCTAssertFalse(multiState.canMoveMacro(at: 3, offset: 1))
        XCTAssertFalse(multiState.canMoveMacro(at: 100, offset: -1))

        // Extreme offsets must not overflow
        XCTAssertFalse(multiState.canMoveMacro(at: 1, offset: Int.max))
        XCTAssertFalse(multiState.canMoveMacro(at: 1, offset: Int.min))
    }
}
