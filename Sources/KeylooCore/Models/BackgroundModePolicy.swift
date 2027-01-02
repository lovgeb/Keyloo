import Foundation

/// Desired macOS application activation policy derived from window visibility and menu bar configuration.
public enum AppActivationMode: Equatable, Sendable {
    case regular
    case accessory
}

/// Initial window routing decision evaluated when Keyloo finishes launching.
public enum LaunchWindowRoute: Equatable, Sendable {
    case onboarding
    case mainWindow
    case menuBarOnly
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
/// first-launch onboarding routing, and entry-point guardrails so Keyloo never becomes unreachable.
public enum BackgroundModePolicy {
    /// Returns `true` when Keyloo should present the guided onboarding window at launch.
    /// Skips onboarding once completed, or when an existing user upgrades with saved preferences
    /// and Accessibility permission already granted.
    public static func shouldShowOnboardingAtLaunch(
        hasCompletedOnboarding: Bool,
        hasStoredPreferences: Bool,
        isAccessibilityTrusted: Bool
    ) -> Bool {
        if hasCompletedOnboarding {
            return false
        }
        if hasStoredPreferences && isAccessibilityTrusted {
            return false
        }
        return true
    }

    /// Determines which window (if any) Keyloo should open when finishing launch.
    public static func launchWindowRoute(
        hasCompletedOnboarding: Bool,
        hasStoredPreferences: Bool,
        isAccessibilityTrusted: Bool,
        showMenuBarIcon: Bool
    ) -> LaunchWindowRoute {
        if shouldShowOnboardingAtLaunch(
            hasCompletedOnboarding: hasCompletedOnboarding,
            hasStoredPreferences: hasStoredPreferences,
            isAccessibilityTrusted: isAccessibilityTrusted
        ) {
            return .onboarding
        }
        return showMenuBarIcon ? .menuBarOnly : .mainWindow
    }

    /// Returns `.regular` whenever a standard window (editor, Settings, or onboarding) is visible
    /// or the menu bar icon is disabled, and `.accessory` when running purely in the menu bar.
    public static func activationMode(
        hasVisibleStandardWindow: Bool,
        hasVisibleOnboardingWindow: Bool = false,
        showMenuBarIcon: Bool
    ) -> AppActivationMode {
        if hasVisibleStandardWindow || hasVisibleOnboardingWindow || !showMenuBarIcon {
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

    /// Determines whether the floating HUD panel should be visible for background activity, run failures,
    /// actionable browser scope notices, or toasts.
    /// Avoids duplicating transient toasts while the main editor window is key.
    public static func shouldShowFloatingHUD(
        isRecording: Bool,
        isRunning: Bool,
        isWaitingForCyborg: Bool,
        hasFailure: Bool = false,
        hasBrowserScopeNotice: Bool = false,
        hasStatusMessage: Bool,
        isMainWindowKey: Bool
    ) -> Bool {
        if isRecording || isRunning || isWaitingForCyborg || hasFailure || hasBrowserScopeNotice {
            return true
        }
        return hasStatusMessage && !isMainWindowKey
    }
}
