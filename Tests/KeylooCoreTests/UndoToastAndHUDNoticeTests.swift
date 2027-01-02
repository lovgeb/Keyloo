import Foundation
import KeylooCore
import KeylooEngine
import XCTest

@testable import Keyloo

@MainActor
final class UndoToastAndHUDNoticeTests: XCTestCase {
    private func makeAppState(macros: [Macro] = []) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-undo-hud-tests-\(UUID().uuidString)", isDirectory: true)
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

    func testUndoRedoManagerRevisionIncrementsOnMutationUndoRedoAndClear() {
        var now = Date(timeIntervalSince1970: 1_000)
        let history = UndoRedoManager<String>(maxHistory: 5, coalescingWindow: 1.0, now: { now })

        XCTAssertEqual(history.revision, 0)

        // No-op record should not advance revision.
        history.record(previousState: "a", newState: "a")
        XCTAssertEqual(history.revision, 0)

        // Empty undo / redo should not advance revision.
        XCTAssertNil(history.undo(currentState: "a"))
        XCTAssertNil(history.redo(currentState: "a"))
        XCTAssertEqual(history.revision, 0)

        // Recorded mutation increments revision.
        history.record(previousState: "a", newState: "b", coalescingKey: "edit")
        XCTAssertEqual(history.revision, 1)

        // Coalesced mutation still increments revision.
        now = now.addingTimeInterval(0.2)
        history.record(previousState: "b", newState: "c", coalescingKey: "edit")
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.revision, 2)

        // Undo increments revision.
        XCTAssertEqual(history.undo(currentState: "c"), "a")
        XCTAssertEqual(history.revision, 3)

        // Redo increments revision.
        XCTAssertEqual(history.redo(currentState: "a"), "c")
        XCTAssertEqual(history.revision, 4)

        // Clear increments revision.
        history.clear()
        XCTAssertEqual(history.revision, 5)
    }

    func testDeleteMacroUndoToastRestoresWhenRevisionMatches() throws {
        let first = Macro(name: "First")
        let second = Macro(name: "Second")
        let appState = try makeAppState(macros: [first, second])

        appState.deleteMacro(first)
        XCTAssertEqual(appState.macros.map(\.id), [second.id])
        XCTAssertEqual(appState.feedbackStore.statusActionTitle, "Undo")
        XCTAssertEqual(appState.feedbackStore.statusUndoRevision, appState.undoRedo.revision)

        let undoAction = try XCTUnwrap(appState.feedbackStore.statusAction)
        undoAction()

        XCTAssertEqual(appState.macros.map(\.id), [first.id, second.id])
        XCTAssertEqual(appState.selectedMacroID, first.id)
        XCTAssertNil(appState.feedbackStore.statusMessage)
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
        XCTAssertNil(appState.feedbackStore.statusUndoRevision)
    }

    func testDeleteMacroUndoToastDismissesOnSubsequentEditAndRejectsStaleCallback() throws {
        let first = Macro(name: "First")
        let second = Macro(name: "Second")
        let appState = try makeAppState(macros: [first, second])

        appState.deleteMacro(first)
        let staleUndoAction = try XCTUnwrap(appState.feedbackStore.statusAction)
        let deleteRevision = appState.undoRedo.revision
        XCTAssertEqual(appState.feedbackStore.statusUndoRevision, deleteRevision)

        // Perform a newer edit: create a new macro.
        let created = appState.createMacro(name: "Created After Delete")

        // The delete Undo toast must be dismissed immediately.
        XCTAssertNil(appState.feedbackStore.statusMessage)
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
        XCTAssertNil(appState.feedbackStore.statusAction)
        XCTAssertNil(appState.feedbackStore.statusUndoRevision)

        let undoCountBeforeStaleClick = appState.undoRedo.undoCount
        let revisionBeforeStaleClick = appState.undoRedo.revision
        let macroIDsBeforeStaleClick = appState.macros.map(\.id)

        // Invoking the stale callback must be a no-op and preserve the newer edit.
        staleUndoAction()

        XCTAssertEqual(appState.macros.map(\.id), macroIDsBeforeStaleClick)
        XCTAssertTrue(appState.macros.contains(where: { $0.id == created.id }))
        XCTAssertEqual(appState.undoRedo.undoCount, undoCountBeforeStaleClick)
        XCTAssertEqual(appState.undoRedo.revision, revisionBeforeStaleClick)
    }

    func testDeleteActionUndoToastDismissesOnLaterMutationAndRejectsStaleCallback() throws {
        let step1 = MacroAction(kind: .typedText(text: "Step 1"))
        let step2 = MacroAction(kind: .typedText(text: "Step 2"))
        let macro = Macro(name: "Workflow", actions: [step1, step2])
        let appState = try makeAppState(macros: [macro])

        appState.deleteAction(id: step1.id, from: macro.id)
        let staleUndoAction = try XCTUnwrap(appState.feedbackStore.statusAction)
        XCTAssertEqual(appState.feedbackStore.statusActionTitle, "Undo")
        XCTAssertEqual(appState.feedbackStore.statusUndoRevision, appState.undoRedo.revision)

        // Edit the remaining action.
        var editedStep2 = step2
        editedStep2.kind = .typedText(text: "Step 2 Edited")
        appState.updateAction(editedStep2, in: macro.id)

        // Toast dismissed immediately.
        XCTAssertNil(appState.feedbackStore.statusMessage)
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
        XCTAssertNil(appState.feedbackStore.statusUndoRevision)

        let undoCountBeforeStaleClick = appState.undoRedo.undoCount
        staleUndoAction()

        // Newer edit remains intact and undo stack is untouched.
        let updatedMacro = try XCTUnwrap(appState.macros.first(where: { $0.id == macro.id }))
        XCTAssertEqual(updatedMacro.actions.count, 1)
        XCTAssertEqual(updatedMacro.actions.first?.kind, .typedText(text: "Step 2 Edited"))
        XCTAssertEqual(appState.undoRedo.undoCount, undoCountBeforeStaleClick)
    }

    func testDeleteUndoToastDismissesAcrossMutationHelpersAndReset() throws {
        let first = Macro(name: "First")
        let second = Macro(name: "Second")
        let third = Macro(name: "Third")
        let appState = try makeAppState(macros: [first, second, third])

        // Update macro dismisses delete toast.
        appState.deleteMacro(first)
        XCTAssertNotNil(appState.feedbackStore.statusMessage)
        var renamed = second
        renamed.name = "Second Renamed"
        appState.updateMacro(renamed)
        XCTAssertNil(appState.feedbackStore.statusMessage)

        // Duplicate macro dismisses delete toast.
        appState.deleteMacro(renamed)
        XCTAssertNotNil(appState.feedbackStore.statusMessage)
        appState.duplicateMacro(third)
        XCTAssertNil(appState.feedbackStore.statusMessage)

        // Move macros dismisses delete toast.
        let copy = try XCTUnwrap(appState.macros.last)
        let extra = appState.createMacro(name: "Extra")
        appState.deleteMacro(extra)
        XCTAssertNotNil(appState.feedbackStore.statusMessage)
        appState.moveMacros(from: IndexSet(integer: 0), to: 2)
        XCTAssertNil(appState.feedbackStore.statusMessage)

        // Reset to starter defaults clears undo revision and replaces/dismisses delete toast.
        appState.deleteMacro(copy)
        let staleUndo = try XCTUnwrap(appState.feedbackStore.statusAction)
        appState.resetStoreToStarterDefaults()
        XCTAssertNil(appState.feedbackStore.statusUndoRevision)
        let starterIDs = appState.macros.map(\.id)
        staleUndo()
        XCTAssertEqual(appState.macros.map(\.id), starterIDs)
    }

    func testActionableToastAutoDismissPausesWhileHoveredAndResumesOnExit() async {
        let store = FeedbackStore()
        store.presentToast(
            "Deleted macro \"Demo\"",
            duration: 0.15,
            actionTitle: "Undo",
            action: {}
        )
        XCTAssertTrue(store.isActionableToast)

        store.setToastHovering(true)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNotNil(store.statusMessage)
        XCTAssertEqual(store.statusActionTitle, "Undo")

        store.setToastHovering(false)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(store.statusMessage)
        XCTAssertNil(store.statusActionTitle)
    }

    func testNonActionableToastIsNotPausedByHover() async {
        let store = FeedbackStore()
        store.presentToast("Saved macro", duration: 0.15)
        XCTAssertFalse(store.isActionableToast)

        store.setToastHovering(true)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(store.statusMessage)
    }

    func testAutomationBrowserScopeNoticePausesAutoDismissWhileHovered() async throws {
        let appState = try makeAppState()
        appState.browserScopeNoticeState.autoDismissDelayOverride = 0.15

        appState.handleWebsiteScopeBlocked(.automationDenied(bundleID: "com.apple.Safari"))
        let notice = try XCTUnwrap(appState.feedbackStore.browserScopeNotice)
        XCTAssertTrue(notice.showsOpenSettingsButton)

        // Hovering pauses the auto-dismiss timer.
        appState.setBrowserScopeNoticeHovering(true)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(appState.feedbackStore.browserScopeNotice?.id, notice.id)

        // Leaving hover resumes auto-dismiss.
        appState.setBrowserScopeNoticeHovering(false)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(appState.feedbackStore.browserScopeNotice)
    }

    func testUnsupportedBrowserScopeNoticeIsNotPausedByHover() async throws {
        let appState = try makeAppState()
        appState.browserScopeNoticeState.autoDismissDelayOverride = 0.15

        appState.handleWebsiteScopeBlocked(.unsupportedBrowser(bundleID: "com.example.CustomBrowser"))
        let notice = try XCTUnwrap(appState.feedbackStore.browserScopeNotice)
        XCTAssertFalse(notice.showsOpenSettingsButton)

        appState.setBrowserScopeNoticeHovering(true)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertNil(appState.feedbackStore.browserScopeNotice)
    }
}
