import Foundation
import KeylooCore

@MainActor
extension AppState {
    public func discardRecording() {
        guard recorder.isRecording else { return }
        recordingStore.activeTarget = nil
        _ = recorder.stopRecording()
        showToast("Recording discarded")
    }

    public func repickClickElement(actionID: UUID, in macroID: UUID) {
        guard permissions.isAccessibilityTrusted else {
            permissions.requestAccessibilityPrompt()
            showAccessibilityPermissionAlert(
                message:
                    "Enable Keyloo in System Settings → Privacy & Security → Accessibility "
                    + "to inspect and pick UI elements."
            )
            return
        }
        guard eventMonitor.start() else {
            permissions.refresh()
            showAccessibilityPermissionAlert(
                message:
                    "Could not start the input monitor. Enable Keyloo in System Settings "
                    + "→ Privacy & Security → Accessibility to pick UI elements."
            )
            return
        }
        recorder.startElementPicking { [weak self] newKind in
            guard let self = self, let newKind = newKind else { return }
            self.mutateSingleAction(id: actionID, in: macroID) { action in
                action.kind = newKind
            }
            self.showToast("Updated click target")
        }
        updateHUDVisibility()
        onStatusIconStateChanged?()
    }

    public func cancelElementPicking() {
        guard recorder.isPickingElement else { return }
        recorder.stopElementPicking()
        updateHUDVisibility()
        onStatusIconStateChanged?()
        showToast("Element picking cancelled")
    }

    public func canRepickFailedAction(for failure: MacroRunFailure) -> Bool {
        guard failure.errorKind == .elementNotFound,
            let actionID = failure.failedActionID,
            let macro = macros.first(where: { $0.id == failure.macroID }),
            let action = macro.actions.first(where: { $0.id == actionID })
        else {
            return false
        }
        if case .systemClick = action.kind {
            return true
        }
        return false
    }

    public func repickFailedElement(_ failure: MacroRunFailure) {
        guard canRepickFailedAction(for: failure),
            let actionID = failure.failedActionID
        else {
            return
        }
        dismissRunFailure()
        highlightAction(id: actionID, in: failure.macroID)
        repickClickElement(actionID: actionID, in: failure.macroID)
    }
}
