import AppKit
import CoreGraphics
import Foundation
import KeylooCore
import XCTest

@testable import Keyloo
@testable import KeylooEngine

private final class StubInsertTapHandle: EventTapHandle {
    func setEnabled(_ enabled: Bool) {}
    func invalidate() {}
}

private final class StubInsertTapBackend: EventTapBackend {
    func isAccessibilityTrusted() -> Bool { true }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        StubInsertTapHandle()
    }
}

@MainActor
final class StepMultiSelectAndClipboardTests: XCTestCase {
    private func makeAppState(
        macros: [Macro],
        clipboard: InMemoryActionClipboard = InMemoryActionClipboard(),
        withRecordingStub: Bool = false
    ) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-multiselect-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let permissions: PermissionsManager? =
            withRecordingStub
            ? PermissionsManager(
                trustProvider: { true },
                promptTrustProvider: { true },
                notificationCenter: NotificationCenter()
            )
            : nil
        let eventMonitor: SystemEventMonitor? =
            withRecordingStub
            ? SystemEventMonitor(backend: StubInsertTapBackend())
            : nil

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            actionClipboard: clipboard,
            permissions: permissions,
            eventMonitor: eventMonitor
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

    func testSelectionClearsOnMacroSwitchAndPrunesOnDelete() throws {
        let a1 = MacroAction(kind: .typedText(text: "First"))
        let a2 = MacroAction(kind: .typedText(text: "Second"))
        let m1 = Macro(name: "Macro 1", actions: [a1, a2])
        let m2 = Macro(name: "Macro 2", actions: [])
        let appState = try makeAppState(macros: [m1, m2])

        appState.selectedMacroID = m1.id
        appState.selectedActionIDs = [a1.id, a2.id]
        XCTAssertEqual(appState.selectedActionIDs, [a1.id, a2.id])

        // Deleting one step removes it from selectedActionIDs.
        appState.deleteAction(id: a1.id, from: m1.id)
        XCTAssertEqual(appState.selectedActionIDs, [a2.id])

        // Switching macros clears selectedActionIDs.
        appState.selectedMacroID = m2.id
        XCTAssertTrue(appState.selectedActionIDs.isEmpty)

        // Select All selects all steps in the active macro.
        appState.selectedMacroID = m1.id
        XCTAssertTrue(appState.selectAllActions())
        XCTAssertEqual(appState.selectedActionIDs, [a2.id])
    }

    func testBulkDeleteToggleDuplicateSingleUndoEntry() throws {
        let a1 = MacroAction(kind: .typedText(text: "One"))
        let a2 = MacroAction(kind: .typedText(text: "Two"))
        let a3 = MacroAction(kind: .typedText(text: "Three"))
        let a4 = MacroAction(kind: .typedText(text: "Four"))
        let macro = Macro(name: "Bulk", actions: [a1, a2, a3, a4])
        let appState = try makeAppState(macros: [macro])
        appState.selectedMacroID = macro.id

        // Bulk disable in one undoable operation.
        appState.setActionsEnabled(false, ids: [a2.id, a4.id], in: macro.id)
        XCTAssertTrue(appState.macros[0].actions[0].isEnabled)
        XCTAssertFalse(appState.macros[0].actions[1].isEnabled)
        XCTAssertTrue(appState.macros[0].actions[2].isEnabled)
        XCTAssertFalse(appState.macros[0].actions[3].isEnabled)

        appState.undo()
        XCTAssertTrue(appState.macros[0].actions.allSatisfy(\.isEnabled))

        // Bulk duplicate preserves order, assigns fresh UUIDs, selects copies, and undoes in one step.
        appState.duplicateActions(ids: [a1.id, a3.id], in: macro.id)
        XCTAssertEqual(appState.macros[0].actions.count, 6)
        XCTAssertEqual(appState.macros[0].actions[3].kind, .typedText(text: "One"))
        XCTAssertEqual(appState.macros[0].actions[4].kind, .typedText(text: "Three"))
        XCTAssertNotEqual(appState.macros[0].actions[3].id, a1.id)
        XCTAssertNotEqual(appState.macros[0].actions[4].id, a3.id)
        XCTAssertEqual(
            appState.selectedActionIDs,
            [appState.macros[0].actions[3].id, appState.macros[0].actions[4].id]
        )

        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id, a4.id])

        // Bulk delete removes all selected steps in one undoable operation and clears them from selection.
        appState.selectedActionIDs = [a1.id, a3.id, a4.id]
        appState.deleteActions(ids: [a1.id, a3.id, a4.id], from: macro.id)
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a2.id])
        XCTAssertTrue(appState.selectedActionIDs.isEmpty)

        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id, a4.id])
    }

    func testBulkMoveUpDownContiguousNonContiguousAndBounds() throws {
        let a1 = MacroAction(kind: .typedText(text: "A"))
        let a2 = MacroAction(kind: .typedText(text: "B"))
        let a3 = MacroAction(kind: .typedText(text: "C"))
        let a4 = MacroAction(kind: .typedText(text: "D"))
        let macro = Macro(name: "Move", actions: [a1, a2, a3, a4])
        let appState = try makeAppState(macros: [macro])
        appState.selectedMacroID = macro.id

        // Contiguous selection [B, C] moves up atomically.
        appState.selectedActionIDs = [a2.id, a3.id]
        XCTAssertTrue(appState.canMoveSelectedActions(in: macro.id, offset: -1))
        XCTAssertTrue(appState.moveSelectedActions(in: macro.id, offset: -1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a2.id, a3.id, a1.id, a4.id])

        // At top boundary, moving up is a no-op.
        XCTAssertFalse(appState.canMoveSelectedActions(in: macro.id, offset: -1))
        XCTAssertFalse(appState.moveSelectedActions(in: macro.id, offset: -1))

        // Undo restores original order in one snapshot.
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id, a4.id])

        // Non-contiguous selection [A, C] moves down atomically.
        appState.selectedActionIDs = [a1.id, a3.id]
        XCTAssertTrue(appState.moveSelectedItem(offset: 1))
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a2.id, a1.id, a4.id, a3.id])

        // At bottom boundary, moving down is a no-op.
        XCTAssertFalse(appState.canMoveSelectedActions(in: macro.id, offset: 1))
    }

    func testCopyAndPasteAcrossMacrosPreservesOrderFreshIDs() throws {
        let clipboard = InMemoryActionClipboard()
        let a1 = MacroAction(kind: .typedText(text: "Step 1"))
        let a2 = MacroAction(kind: .manualWait(seconds: 1.0))
        let a3 = MacroAction(kind: .typedText(text: "Step 3"))
        let source = Macro(name: "Source", actions: [a1, a2, a3])

        let t1 = MacroAction(kind: .typedText(text: "Target 1"))
        let t2 = MacroAction(kind: .typedText(text: "Target 2"))
        let target = Macro(name: "Target", actions: [t1, t2])

        let appState = try makeAppState(macros: [source, target], clipboard: clipboard)
        appState.selectedMacroID = source.id
        appState.selectedActionIDs = [a3.id, a1.id]

        XCTAssertTrue(appState.copySelectedActions())
        XCTAssertTrue(clipboard.hasActions)

        // Switch to target macro, select t1, and paste after t1.
        appState.selectedMacroID = target.id
        appState.selectedActionIDs = [t1.id]
        XCTAssertTrue(appState.pasteActions())

        let targetActions = appState.macros[1].actions
        XCTAssertEqual(targetActions.count, 4)
        XCTAssertEqual(targetActions[0].id, t1.id)
        XCTAssertEqual(targetActions[1].kind, .typedText(text: "Step 1"))
        XCTAssertEqual(targetActions[2].kind, .typedText(text: "Step 3"))
        XCTAssertEqual(targetActions[3].id, t2.id)
        XCTAssertNotEqual(targetActions[1].id, a1.id)
        XCTAssertNotEqual(targetActions[2].id, a3.id)
        XCTAssertEqual(appState.selectedActionIDs, [targetActions[1].id, targetActions[2].id])

        // With nothing selected, paste appends at the end.
        appState.clearActionSelection()
        XCTAssertTrue(appState.pasteActions())
        XCTAssertEqual(appState.macros[1].actions.count, 6)
        XCTAssertEqual(appState.macros[1].actions[4].kind, .typedText(text: "Step 1"))
        XCTAssertEqual(appState.macros[1].actions[5].kind, .typedText(text: "Step 3"))
    }

    func testCutCopiesToClipboardAndDeletesInSingleUndo() throws {
        let clipboard = InMemoryActionClipboard()
        let a1 = MacroAction(kind: .typedText(text: "First"))
        let a2 = MacroAction(kind: .typedText(text: "Second"))
        let a3 = MacroAction(kind: .typedText(text: "Third"))
        let macro = Macro(name: "Cut", actions: [a1, a2, a3])

        let appState = try makeAppState(macros: [macro], clipboard: clipboard)
        appState.selectedMacroID = macro.id
        appState.selectedActionIDs = [a1.id, a2.id]

        XCTAssertTrue(appState.cutSelectedActions())
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a3.id])
        XCTAssertTrue(appState.selectedActionIDs.isEmpty)
        XCTAssertEqual(clipboard.readActions()?.map(\.kind), [a1.kind, a2.kind])

        // Single undo restores both cut steps.
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id, a3.id])
    }

    func testPasteSkipsDirectAndIndirectRecursiveExecuteMacro() throws {
        let clipboard = InMemoryActionClipboard()
        let macroB = Macro(name: "B", actions: [])
        let macroA = Macro(name: "A", actions: [MacroAction(kind: .executeMacro(macroID: macroB.id))])
        let safeStep = MacroAction(kind: .typedText(text: "Safe"))
        let directSelfCall = MacroAction(kind: .executeMacro(macroID: macroB.id))
        let indirectCycleCall = MacroAction(kind: .executeMacro(macroID: macroA.id))

        let appState = try makeAppState(macros: [macroA, macroB], clipboard: clipboard)
        clipboard.writeActions([safeStep, directSelfCall, indirectCycleCall])

        appState.selectedMacroID = macroB.id
        XCTAssertTrue(appState.pasteActions())
        XCTAssertEqual(appState.macros[1].actions.count, 1)
        XCTAssertEqual(appState.macros[1].actions[0].kind, .typedText(text: "Safe"))
        XCTAssertTrue(appState.statusMessage?.contains("skipped 2 recursive") ?? false)

        // When all pasted actions are recursive, paste returns false and warns.
        clipboard.writeActions([directSelfCall])
        XCTAssertFalse(appState.pasteActions())
        XCTAssertEqual(appState.macros[1].actions.count, 1)
    }

    func testHotkeyRecordingDisablesStepClipboardShortcuts() throws {
        let clipboard = InMemoryActionClipboard()
        let a1 = MacroAction(kind: .typedText(text: "Hello"))
        let macro = Macro(name: "Hotkey Guard", actions: [a1])
        let appState = try makeAppState(macros: [macro], clipboard: clipboard)
        appState.selectedMacroID = macro.id
        appState.selectedActionIDs = [a1.id]
        clipboard.writeActions([a1])

        appState.isRecordingHotkey = true
        XCTAssertFalse(appState.canCopySelectedActions)
        XCTAssertFalse(appState.canCutSelectedActions)
        XCTAssertFalse(appState.canPasteActions)
        XCTAssertFalse(appState.canSelectAllActions)
        XCTAssertFalse(appState.copySelectedActions())
        XCTAssertFalse(appState.cutSelectedActions())
        XCTAssertFalse(appState.pasteActions())
        XCTAssertFalse(appState.selectAllActions())
        XCTAssertEqual(appState.macros[0].actions.count, 1)
    }

    func testAppDelegateRoutesEditCommandsTextVsSteps() throws {
        let clipboard = InMemoryActionClipboard()
        let a1 = MacroAction(kind: .typedText(text: "Alpha"))
        let a2 = MacroAction(kind: .typedText(text: "Beta"))
        let macro = Macro(name: "Responder", actions: [a1, a2])
        let appState = try makeAppState(macros: [macro], clipboard: clipboard)
        appState.selectedMacroID = macro.id
        let delegate = AppDelegate(appState: appState)

        // Non-text first responder routes Select All, Copy, Paste, Cut to AppState.
        let nonTextResponder = NSView()
        XCTAssertTrue(delegate.canPerformSelectAll(firstResponder: nonTextResponder))
        delegate.performSelectAll(firstResponder: nonTextResponder)
        XCTAssertEqual(appState.selectedActionIDs, [a1.id, a2.id])

        XCTAssertTrue(delegate.canPerformCopy(firstResponder: nonTextResponder))
        delegate.performCopy(firstResponder: nonTextResponder)
        XCTAssertTrue(delegate.canPerformPaste(firstResponder: nonTextResponder))

        delegate.performPaste(firstResponder: nonTextResponder)
        XCTAssertEqual(appState.macros[0].actions.count, 4)

        delegate.performCut(firstResponder: nonTextResponder)
        XCTAssertEqual(appState.macros[0].actions.count, 2)

        // Editable NSTextView routes Select All to text without changing step selection.
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        textView.isEditable = true
        textView.string = "Hello Keyloo"
        appState.clearActionSelection()

        XCTAssertTrue(delegate.canPerformSelectAll(firstResponder: textView))
        delegate.performSelectAll(firstResponder: textView)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 12))
        XCTAssertTrue(appState.selectedActionIDs.isEmpty)
        XCTAssertTrue(delegate.canPerformCopy(firstResponder: textView))
        XCTAssertTrue(delegate.canPerformCut(firstResponder: textView))
        XCTAssertTrue(delegate.canPerformPaste(firstResponder: textView))
    }

    func testInsertAtIndexRecordingInsertsAtClampedIndex() throws {
        let a1 = MacroAction(kind: .typedText(text: "Start"))
        let a2 = MacroAction(kind: .typedText(text: "End"))
        let macro = Macro(name: "Mid Record", actions: [a1, a2])
        let appState = try makeAppState(macros: [macro], withRecordingStub: true)
        defer { appState.stopRecording() }

        appState.startRecording(into: macro.id, at: 1)
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .insertInMacro(macro.id, at: 1))
        XCTAssertEqual(appState.activeRecordingTarget?.macroID, macro.id)
        appState.stopRecording()
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)

        let now = Date()
        let midStep = MacroAction(kind: .pressKey(keystroke: Keystroke(key: .return, modifiers: [])))
        XCTAssertTrue(
            appState.applyRecordedActions(
                (actions: [midStep], startedAt: now, stoppedAt: now),
                for: .insertInMacro(macro.id, at: 1)
            )
        )
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, midStep.id, a2.id])
        XCTAssertEqual(appState.selectedActionIDs, [midStep.id])

        // Undo removes inserted recorded steps in a single snapshot.
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions.map(\.id), [a1.id, a2.id])

        // Out-of-bounds indices clamp safely to start (0) and end (count).
        let startStep = MacroAction(kind: .pressKey(keystroke: Keystroke(key: .escape, modifiers: [])))
        XCTAssertTrue(
            appState.applyRecordedActions(
                (actions: [startStep], startedAt: now, stoppedAt: now),
                for: .insertInMacro(macro.id, at: -5)
            )
        )
        XCTAssertEqual(appState.macros[0].actions.first?.id, startStep.id)

        let endStep = MacroAction(kind: .pressKey(keystroke: Keystroke(key: .tab, modifiers: [])))
        XCTAssertTrue(
            appState.applyRecordedActions(
                (actions: [endStep], startedAt: now, stoppedAt: now),
                for: .insertInMacro(macro.id, at: 99)
            )
        )
        XCTAssertEqual(appState.macros[0].actions.last?.id, endStep.id)
    }

    func testActionRowEquatableIncludesSelectionAndMenuState() {
        let action = MacroAction(kind: .typedText(text: "Check"))
        let base = ActionRowView(
            index: 0,
            totalCount: 2,
            action: action,
            isSelected: false,
            canPaste: false,
            isRecording: false,
            onUpdate: { _ in },
            onDelete: {},
            onConvertTypedTextToPaste: {},
            onConvertTypedTextToKeystrokes: {},
            onRepickClickElement: {},
            onConvertClickToCoordinate: {},
            onRefreshShortcuts: {}
        )
        let selected = ActionRowView(
            index: 0,
            totalCount: 2,
            action: action,
            isSelected: true,
            canPaste: false,
            isRecording: false,
            onUpdate: { _ in },
            onDelete: {},
            onConvertTypedTextToPaste: {},
            onConvertTypedTextToKeystrokes: {},
            onRepickClickElement: {},
            onConvertClickToCoordinate: {},
            onRefreshShortcuts: {}
        )
        let canPasteChanged = ActionRowView(
            index: 0,
            totalCount: 2,
            action: action,
            isSelected: false,
            canPaste: true,
            isRecording: false,
            onUpdate: { _ in },
            onDelete: {},
            onConvertTypedTextToPaste: {},
            onConvertTypedTextToKeystrokes: {},
            onRepickClickElement: {},
            onConvertClickToCoordinate: {},
            onRefreshShortcuts: {}
        )
        XCTAssertNotEqual(base, selected)
        XCTAssertNotEqual(base, canPasteChanged)
    }
}
