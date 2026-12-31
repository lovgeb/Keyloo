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
    private struct IndexedMacro {
        let macro: Macro
        let normalizedWebsiteHost: String?
    }

    private struct MacroBucket {
        var entries: [IndexedMacro] = []
        var hasAppOrWebsiteScope: Bool = false
        var hasWebsiteScope: Bool = false
    }

    public var globalActions: [RegisteredGlobalAction] = [] {
        didSet { rebuildGlobalActionIndex() }
    }
    public var macros: [Macro] = [] {
        didSet { rebuildMacroIndex() }
    }

    /// When true, swallows keypresses for macro execution or hotkey recording without firing macros.
    public var suppressMacroTriggers: Bool = false

    /// When true, intercepts Return/Enter to advance a Cyborg Wait prompt.
    public var isWaitingForCyborgEnter: Bool = false

    /// When true, a Cyborg Wait prompt is active and can be resumed via `cyborgContinueHotkey`.
    public var isWaitingForCyborg: Bool = false

    /// Dedicated global shortcut that resumes an active Cyborg Wait even when plain Return is disabled.
    public var cyborgContinueHotkey: Keystroke = Keystroke(key: .return, modifiers: [.control, .option])

    public var onMacroTriggered: ((Macro) -> Void)?
    public var onDoubleEscapeAbort: (() -> Void)?
    public var onCyborgEnterPressed: (() -> Void)?

    public let browserHostCache: ActiveBrowserHostCache
    public var activeAppBundleIDProvider: () -> String?

    private var globalActionsByKeystroke: [NormalizedKeystroke: RegisteredGlobalAction] = [:]
    private var macrosByKeystroke: [NormalizedKeystroke: MacroBucket] = [:]
    private var lastEscapeTime: TimeInterval?
    private let doubleEscapeWindow: TimeInterval = 0.45

    public init(
        browserHostCache: ActiveBrowserHostCache = ActiveBrowserHostCache(),
        activeAppBundleIDProvider: @escaping () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
    ) {
        self.browserHostCache = browserHostCache
        self.activeAppBundleIDProvider = activeAppBundleIDProvider
    }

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

        // 2. Cyborg Wait continuation (plain Return when enabled, or dedicated Continue shortcut)
        if isWaitingForCyborg || isWaitingForCyborgEnter {
            if isWaitingForCyborgEnter,
               (keystroke.key == .return || keystroke.key == .keypadEnter),
               keystroke.modifiers.hotkeyComparable.isEmpty {
                onCyborgEnterPressed?()
                return true
            }
            if isWaitingForCyborg {
                let matchesContinueHotkey = keystroke.matches(cyborgContinueHotkey)
                    || (cyborgContinueHotkey.key == .return
                        && keystroke.key == .keypadEnter
                        && keystroke.modifiers.hotkeyComparable == cyborgContinueHotkey.modifiers.hotkeyComparable)
                if matchesContinueHotkey {
                    onCyborgEnterPressed?()
                    return true
                }
            }
        }

        guard !suppressMacroTriggers else { return false }

        let normalizedKey = keystroke.normalized

        // 3. Global Keyloo system actions (Quick Launcher, Quick Record, etc.)
        if let action = globalActionsByKeystroke[normalizedKey] {
            action.handler()
            return true
        }

        // 4. Scoped user macros (.website > .app > .global)
        guard let bucket = macrosByKeystroke[normalizedKey] else {
            return false
        }

        let activeAppID = bucket.hasAppOrWebsiteScope ? activeAppBundleIDProvider() : nil
        let normalizedActiveHost: String?
        if bucket.hasWebsiteScope,
           let rawHost = browserHostCache.cachedHost(for: activeAppID),
           !rawHost.isEmpty {
            normalizedActiveHost = ShortcutScope.normalizeHost(rawHost)
        } else {
            normalizedActiveHost = nil
        }

        if let matched = resolveMacro(
            in: bucket,
            activeAppBundleID: activeAppID,
            normalizedActiveWebsiteHost: normalizedActiveHost
        ) {
            onMacroTriggered?(matched)
            return true
        }

        return false
    }

    private func rebuildGlobalActionIndex() {
        var index: [NormalizedKeystroke: RegisteredGlobalAction] = [:]
        index.reserveCapacity(globalActions.count)
        for action in globalActions {
            let key = action.keystroke.normalized
            if index[key] == nil {
                index[key] = action
            }
        }
        globalActionsByKeystroke = index
    }

    private func rebuildMacroIndex() {
        var index: [NormalizedKeystroke: MacroBucket] = [:]
        index.reserveCapacity(macros.count)
        for macro in macros {
            guard let shortcut = macro.keyboardShortcut else { continue }
            let key = shortcut.normalized
            let normalizedHost: String?
            let isAppOrWebsite: Bool
            let isWebsite: Bool

            switch macro.keyboardShortcutScope {
            case .global:
                normalizedHost = nil
                isAppOrWebsite = false
                isWebsite = false
            case .app:
                normalizedHost = nil
                isAppOrWebsite = true
                isWebsite = false
            case .website(let host):
                normalizedHost = ShortcutScope.normalizeHost(host)
                isAppOrWebsite = true
                isWebsite = true
            }

            var bucket = index[key] ?? MacroBucket()
            bucket.entries.append(IndexedMacro(macro: macro, normalizedWebsiteHost: normalizedHost))
            if isAppOrWebsite { bucket.hasAppOrWebsiteScope = true }
            if isWebsite { bucket.hasWebsiteScope = true }
            index[key] = bucket
        }
        macrosByKeystroke = index
    }

    private func resolveMacro(
        in bucket: MacroBucket,
        activeAppBundleID: String?,
        normalizedActiveWebsiteHost: String?
    ) -> Macro? {
        var bestMatch: Macro?
        var bestSpecificity = -1

        for entry in bucket.entries {
            let specificity = entry.macro.keyboardShortcutScope.specificity
            // Strictly greater preserves first-match insertion order on specificity ties.
            if specificity <= bestSpecificity {
                continue
            }
            if entry.macro.keyboardShortcutScope.matchesContext(
                activeAppBundleID: activeAppBundleID,
                activeWebsiteHost: normalizedActiveWebsiteHost,
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: entry.normalizedWebsiteHost
            ) {
                bestMatch = entry.macro
                bestSpecificity = specificity
            }
        }

        return bestMatch
    }

    /// Best-effort synchronous active-tab host lookup for major macOS browsers.
    /// Intended for background worker execution only (never called from `handleKeystroke`).
    public static func activeBrowserHost(for bundleID: String?) -> String? {
        ActiveBrowserHostCache.fetchBrowserHost(for: bundleID)
    }
}
