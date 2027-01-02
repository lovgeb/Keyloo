import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    public func undo() {
        performUndo(showConfirmationToast: true)
    }

    func performUndo(showConfirmationToast: Bool, preferredSelectionID: UUID? = nil) {
        guard hasCompletedInitialMacroLoad else { return }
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
        guard hasCompletedInitialMacroLoad else { return }
        guard let restored = undoRedo.redo(currentState: macros) else { return }
        macros = restored
        libraryStore.incrementShortcutRevision()
        if selectedMacroID == nil || !macros.contains(where: { $0.id == selectedMacroID }) {
            selectedMacroID = macros.first?.id
        }
        persistMacros(syncMacroHotkeys: true)
        showToast("Redid change")
    }

    public func showToast(
        _ message: String,
        priority: NSAccessibilityPriorityLevel = .medium,
        duration: TimeInterval? = nil,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        AccessibilityAnnouncer.shared.announce(message, priority: priority)
        feedbackStore.presentToast(
            message,
            duration: duration,
            actionTitle: actionTitle,
            action: action,
            onVisibilityChanged: { [weak self] in
                self?.updateHUDVisibility()
            }
        )
    }

    public func dismissToast() {
        feedbackStore.dismissToast { [weak self] in
            self?.updateHUDVisibility()
        }
    }
}
