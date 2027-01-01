import ApplicationServices
import Carbon
import Foundation

/// Detects whether keyboard input is currently directed at a secure password field
/// (either via macOS Secure Event Input or Accessibility `AXSecureTextField` subrole/role)
/// so passwords are never captured into plaintext macros.
public enum SecureTextFieldGuard {
    /// Returns `true` when Secure Event Input is active or the system-wide focused
    /// Accessibility element is a secure text field. Fails open (`false`) when Accessibility
    /// IPC is unavailable so normal recording continues while still honoring `IsSecureEventInputEnabled()`.
    public static func isFocusedElementSecureTextField() -> Bool {
        if IsSecureEventInputEnabled() {
            return true
        }
        guard AXIsProcessTrusted() else {
            return false
        }
        let systemWide = AXUIElementCreateSystemWide()
        return isFocusedElementSecureTextField(
            systemWide: systemWide,
            provider: SystemAXAttributeProvider(),
            isSecureEventInputEnabled: { false }
        )
    }

    static func isFocusedElementSecureTextField<Provider: AXAttributeProvider>(
        systemWide: Provider.Element,
        provider: Provider,
        isSecureEventInputEnabled: () -> Bool = { IsSecureEventInputEnabled() }
    ) -> Bool {
        if isSecureEventInputEnabled() {
            return true
        }
        guard let focused = provider.copyElement(systemWide, kAXFocusedUIElementAttribute) else {
            return false
        }
        if let subrole = provider.copyAttribute(focused, kAXSubroleAttribute) as? String,
            subrole == kAXSecureTextFieldSubrole
        {
            return true
        }
        if let role = provider.copyAttribute(focused, kAXRoleAttribute) as? String,
            role == kAXSecureTextFieldSubrole
        {
            return true
        }
        return false
    }
}
