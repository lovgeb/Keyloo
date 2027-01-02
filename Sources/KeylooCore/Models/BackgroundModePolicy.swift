import Foundation

/// Desired macOS application activation policy derived from window visibility and menu bar configuration.
public enum AppActivationMode: Equatable, Sendable {
    case regular
    case accessory
}

/// System login-item registration state reflected in Settings.
public enum LoginItemState: Equatable, Sendable {
    case disabled
    case enabled
    case requiresApproval
    case unavailable(String)

    public var isEnabledOrPending: Bool {
        switch self {
        case .enabled, .requiresApproval:
            return true
        case .disabled, .unavailable:
            return false
        }
    }
}

/// Pure policy helpers governing dynamic `LSUIElement` activation mode, window close behavior,
/// and entry-point guardrails so Keyloo never becomes unreachable.
public enum BackgroundModePolicy {
    /// Returns `.regular` whenever a standard window (editor or Settings) is visible or the menu bar icon is disabled,
    /// and `.accessory` when running purely in the menu bar.
    public static func activationMode(
        hasVisibleStandardWindow: Bool,
        showMenuBarIcon: Bool
    ) -> AppActivationMode {
        if hasVisibleStandardWindow || !showMenuBarIcon {
            return .regular
        }
        return .accessory
    }

    /// Returns `true` when closing the main editor window should hide it instead of closing/terminating.
    public static func shouldHideMainWindowOnClose(
        hideMainWindowOnClose: Bool,
        showMenuBarIcon: Bool
    ) -> Bool {
        hideMainWindowOnClose && showMenuBarIcon
    }

    /// Returns `true` when closing the last standard window should terminate the application.
    public static func shouldTerminateAfterLastWindowClosed(showMenuBarIcon: Bool) -> Bool {
        !showMenuBarIcon
    }

    /// Prevents disabling the menu bar icon while background hide-on-close mode is enabled,
    /// avoiding an unreachable state with neither a Dock icon nor a menu bar icon.
    public static func canDisableMenuBarIcon(hideMainWindowOnClose: Bool) -> Bool {
        !hideMainWindowOnClose
    }

    /// Determines whether the floating HUD panel should be visible for background activity, element picking,
    /// run failures, actionable browser scope notices, or toasts.
    /// Avoids duplicating transient toasts while the main editor window is key.
    public static func shouldShowFloatingHUD(
        isRecording: Bool,
        isPickingElement: Bool = false,
        isRunning: Bool,
        isWaitingForCyborg: Bool,
        hasFailure: Bool = false,
        hasBrowserScopeNotice: Bool = false,
        hasStatusMessage: Bool,
        isMainWindowKey: Bool
    ) -> Bool {
        if isRecording
            || isPickingElement
            || isRunning
            || isWaitingForCyborg
            || hasFailure
            || hasBrowserScopeNotice
        {
            return true
        }
        return hasStatusMessage && !isMainWindowKey
    }
}
