import AppKit
import Foundation
import KeylooEngine

@MainActor
extension AppState {
    public func showAlert(
        title: String,
        message: String,
        primaryAction: AlertRecoveryAction? = nil,
        secondaryAction: AlertRecoveryAction? = nil
    ) {
        alertTitle = title
        alertMessage = message
        alertPrimaryAction = primaryAction
        alertSecondaryAction = secondaryAction
        AccessibilityAnnouncer.shared.announce("\(title). \(message)", priority: .high)
        onPresentAlert?(
            AlertPresentation(
                title: title,
                message: message,
                primaryAction: primaryAction,
                secondaryAction: secondaryAction
            )
        )
    }

    public func showAccessibilityPermissionAlert(
        message: String = "Enable Keyloo in System Settings to record actions or run input macros."
    ) {
        showAlert(
            title: "Accessibility Permission Required",
            message: message,
            primaryAction: AlertRecoveryAction(title: "Open Settings") { [weak self] in
                self?.permissions.openAccessibilitySettings()
            },
            secondaryAction: AlertRecoveryAction(title: "Grant Access") { [weak self] in
                self?.permissions.requestAccessibilityPrompt()
            }
        )
    }
}
