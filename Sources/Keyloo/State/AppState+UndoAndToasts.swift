import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    public func undo() {
        performUndo(showConfirmationToast: true)
    }

    func performUndo(
        showConfirmationToast: Bool,
        preferredSelectionID: UUID? = nil,
        expectedRevision: UInt64? = nil
    ) {
        if let expectedRevision, undoRedo.revision != expectedRevision {
            dismissStaleUndoToast()
            return
        }
        guard let restored = undoRedo.undo(currentState: macros) else {
            if !showConfirmationToast { dismissToast() }
            return
        }
        macros = restored
        libraryStore.incrementShortcutRevision()
        if let preferredSelectionID, macros.contains(where: { $0.id == preferredSelectionID }) {
            selectedMacroID = preferredSelectionID
        } else if selectedMacroID == nil || !macros.contains(where: { $0.id == selectedMacroID }) {
            selectedMacroID = macros.first?.id
        }
        persistMacros(syncMacroHotkeys: true)
        if showConfirmationToast {
            showToast("Undid last change")
        } else {
            dismissToast()
            AccessibilityAnnouncer.shared.announce("Undid last change", priority: .medium)
        }
    }

    public func redo() {
        guard let restored = undoRedo.redo(currentState: macros) else { return }
        macros = restored
        libraryStore.incrementShortcutRevision()
        if selectedMacroID == nil || !macros.contains(where: { $0.id == selectedMacroID }) {
            selectedMacroID = macros.first?.id
        }
        persistMacros(syncMacroHotkeys: true)
        showToast("Redid change")
    }

    func recordUndoMutation(previousState: [Macro], coalescingKey: String? = nil) {
        undoRedo.recordUnchecked(previousState: previousState, coalescingKey: coalescingKey)
        dismissStaleUndoToast()
    }

    func dismissStaleUndoToast() {
        feedbackStore.dismissUndoToastIfStale(currentRevision: undoRedo.revision) { [weak self] in
            self?.updateHUDVisibility()
        }
    }

    func showDeleteUndoToast(_ message: String, preferredSelectionID: UUID, revision: UInt64) {
        showToast(message, actionTitle: "Undo", undoRevision: revision) { [weak self] in
            self?.performUndo(
                showConfirmationToast: false,
                preferredSelectionID: preferredSelectionID,
                expectedRevision: revision
            )
        }
    }

    public func showToast(
        _ message: String,
        priority: NSAccessibilityPriorityLevel = .medium,
        duration: TimeInterval? = nil,
        actionTitle: String? = nil,
        undoRevision: UInt64? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        AccessibilityAnnouncer.shared.announce(message, priority: priority)
        feedbackStore.presentToast(
            message,
            duration: duration,
            actionTitle: actionTitle,
            action: action,
            undoRevision: undoRevision,
            onVisibilityChanged: { [weak self] in
                self?.updateHUDVisibility()
            }
        )
    }

    public func setToastHovering(_ hovering: Bool) {
        feedbackStore.setToastHovering(hovering)
    }

    public func dismissToast() {
        feedbackStore.dismissToast { [weak self] in
            self?.updateHUDVisibility()
        }
    }
}
