import AppKit
import Foundation
import KeylooCore

public struct RegisteredGlobalAction {
    public var id: String
    public var name: String
    public var keystroke: Keystroke
    public var handler: () -> Void

    public init(id: String, name: String, keystroke: Keystroke, handler: @escaping () -> Void) {
        self.id = id
        self.name = name
        self.keystroke = keystroke
        self.handler = handler
    }
}

/// Evaluates global hotkeys, scoped macro shortcuts (`.website` > `.app` > `.global`),
/// double-tap Escape abort, and optional Cyborg Wait Enter continuation.
public final class GlobalShortcutRecognizer {
    public var globalActions: [RegisteredGlobalAction] = []
    public var macros: [Macro] = []

    /// When true, swallows keypresses for macro execution or hotkey recording without firing macros.
    public var suppressMacroTriggers: Bool = false

    /// When true, intercepts Return/Enter to advance a Cyborg Wait prompt.
    public var isWaitingForCyborgEnter: Bool = false

    public var onMacroTriggered: ((Macro) -> Void)?
    public var onDoubleEscapeAbort: (() -> Void)?
    public var onCyborgEnterPressed: (() -> Void)?

    private var lastEscapeTime: TimeInterval?
    private let doubleEscapeWindow: TimeInterval = 0.45

    public init() {}

    /// Returns `true` if the keystroke was consumed and should not propagate to the focused app.
    public func handleKeystroke(_ keystroke: Keystroke, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        // 1. Double-tap Escape always checks for abort gesture
        if keystroke.key == .escape && keystroke.modifiers.hotkeyComparable.isEmpty {
            if let last = lastEscapeTime, now - last <= doubleEscapeWindow {
                lastEscapeTime = nil
                onDoubleEscapeAbort?()
                return false
            }
            lastEscapeTime = now
        } else {
            lastEscapeTime = nil
        }

        // 2. Cyborg Wait Enter continuation
        if isWaitingForCyborgEnter,
           (keystroke.key == .return || keystroke.key == .keypadEnter),
           keystroke.modifiers.hotkeyComparable.isEmpty {
            onCyborgEnterPressed?()
            return true
        }

        guard !suppressMacroTriggers else { return false }

        // 3. Global Keyloo system actions (Quick Launcher, Quick Record, etc.)
        if let action = globalActions.first(where: { $0.keystroke.matches(keystroke) }) {
            action.handler()
            return true
        }

        // 4. Scoped user macros (.website > .app > .global)
        let activeAppID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let needsWebsiteCheck = macros.contains {
            if case .website = $0.keyboardShortcutScope,
               let sc = $0.keyboardShortcut,
               sc.matches(keystroke) {
                return true
            }
            return false
        }
        let activeHost = needsWebsiteCheck ? Self.activeBrowserHost(for: activeAppID) : nil

        if let matched = HotkeyValidator.resolveMacro(
            for: keystroke,
            in: macros,
            activeAppBundleID: activeAppID,
            activeWebsiteHost: activeHost
        ) {
            onMacroTriggered?(matched)
            return true
        }

        return false
    }

    /// Best-effort synchronous active-tab host lookup for major macOS browsers (only invoked on hotkey match).
    public static func activeBrowserHost(for bundleID: String?) -> String? {
        guard let bundleID = bundleID?.lowercased() else { return nil }
        let script: String?
        switch bundleID {
        case "com.apple.safari":
            script = "tell application \"Safari\" to get URL of current tab of front window"
        case "com.google.chrome", "com.google.chrome.canary":
            script = "tell application \"Google Chrome\" to get URL of active tab of front window"
        case "company.thebrowser.browser":
            script = "tell application \"Arc\" to get URL of active tab of front window"
        case "com.brave.browser":
            script = "tell application \"Brave Browser\" to get URL of active tab of front window"
        case "com.microsoft.edgemac":
            script = "tell application \"Microsoft Edge\" to get URL of active tab of front window"
        default:
            script = nil
        }

        guard let source = script,
              let appleScript = NSAppleScript(source: source) else {
            return nil
        }
        var err: NSDictionary?
        let descriptor = appleScript.executeAndReturnError(&err)
        guard err == nil,
              let rawURL = descriptor.stringValue,
              let url = URL(string: rawURL) else {
            return nil
        }
        return url.host
    }
}
