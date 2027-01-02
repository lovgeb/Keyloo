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

/// Reason a website-scoped shortcut could not be evaluated for the active browser.
public enum WebsiteScopeBlockedReason: Equatable, Sendable {
    case automationDenied(bundleID: String)
    case unsupportedBrowser(bundleID: String)
}

/// Evaluates global hotkeys, scoped macro shortcuts (`.website` > `.app` > `.global`),
/// double-tap Escape abort, and optional Cyborg Wait Enter continuation.
/// All mutable state is synchronized via an internal lock so `handleKeystroke(_:now:)` can
/// safely run on a dedicated background `CFRunLoop` event-tap thread.
public final class GlobalShortcutRecognizer: @unchecked Sendable {
    private struct IndexedMacro {
        let macro: Macro
        let normalizedWebsiteHost: String?
    }

    private struct MacroBucket {
        var entries: [IndexedMacro] = []
        var hasAppOrWebsiteScope: Bool = false
        var hasWebsiteScope: Bool = false
    }

    private struct State {
        var globalActions: [RegisteredGlobalAction] = []
        var macros: [Macro] = []
        var globalActionsByKeystroke: [NormalizedKeystroke: RegisteredGlobalAction] = [:]
        var macrosByKeystroke: [NormalizedKeystroke: MacroBucket] = [:]
        var macroIndexRebuildCount: Int = 0
        var globalActionIndexRebuildCount: Int = 0
        var suppressMacroTriggers: Bool = false
        var isWaitingForCyborgEnter: Bool = false
        var isWaitingForCyborg: Bool = false
        var cyborgContinueHotkey: Keystroke = Keystroke(key: .return, modifiers: [.control, .option])
        var onMacroTriggered: ((Macro) -> Void)?
        var onMacroConflictTriggered: (([Macro]) -> Void)?
        var onDoubleEscapeAbort: (() -> Void)?
        var onCyborgEnterPressed: (() -> Void)?
        var onWebsiteScopeBlocked: ((WebsiteScopeBlockedReason) -> Void)?
        var shouldConsumeDoubleEscapeAbort: (() -> Bool)?
        var activeAppBundleIDProvider: (() -> String?)?
        var cachedFrontmostBundleID: String?
        var lastEscapeTime: TimeInterval?
        var lastWebsiteScopeBlockedNoticeByBundleID: [String: TimeInterval] = [:]
    }

    private let lock = NSLock()
    private var state = State()
    private let doubleEscapeWindow: TimeInterval = 0.45
    private let websiteScopeBlockedThrottleInterval: TimeInterval
    private let noticeQueue: DispatchQueue
    private var workspaceObserver: NSObjectProtocol?

    public let browserHostCache: ActiveBrowserHostCache

    /// Number of times the global action lookup index has been rebuilt.
    public var globalActionIndexRebuildCount: Int {
        lock.withLock { state.globalActionIndexRebuildCount }
    }

    /// Number of times the macro shortcut lookup index has been rebuilt.
    public var macroIndexRebuildCount: Int {
        lock.withLock { state.macroIndexRebuildCount }
    }

    public var globalActions: [RegisteredGlobalAction] {
        get { lock.withLock { state.globalActions } }
        set {
            let index = Self.buildGlobalActionIndex(newValue)
            lock.withLock {
                state.globalActions = newValue
                state.globalActionsByKeystroke = index
                state.globalActionIndexRebuildCount += 1
            }
        }
    }

    public var macros: [Macro] {
        get { lock.withLock { state.macros } }
        set {
            let index = Self.buildMacroIndex(newValue)
            lock.withLock {
                state.macros = newValue
                state.macrosByKeystroke = index
                state.macroIndexRebuildCount += 1
            }
        }
    }

    /// When true, swallows keypresses for macro execution or hotkey recording without firing macros.
    public var suppressMacroTriggers: Bool {
        get { lock.withLock { state.suppressMacroTriggers } }
        set { lock.withLock { state.suppressMacroTriggers = newValue } }
    }

    /// When true, intercepts Return/Enter to advance a Cyborg Wait prompt.
    public var isWaitingForCyborgEnter: Bool {
        get { lock.withLock { state.isWaitingForCyborgEnter } }
        set { lock.withLock { state.isWaitingForCyborgEnter = newValue } }
    }

    /// When true, a Cyborg Wait prompt is active and can be resumed via `cyborgContinueHotkey`.
    public var isWaitingForCyborg: Bool {
        get { lock.withLock { state.isWaitingForCyborg } }
        set { lock.withLock { state.isWaitingForCyborg = newValue } }
    }

    /// Dedicated global shortcut that resumes an active Cyborg Wait even when plain Return is disabled.
    public var cyborgContinueHotkey: Keystroke {
        get { lock.withLock { state.cyborgContinueHotkey } }
        set { lock.withLock { state.cyborgContinueHotkey = newValue } }
    }

    public var onMacroTriggered: ((Macro) -> Void)? {
        get { lock.withLock { state.onMacroTriggered } }
        set { lock.withLock { state.onMacroTriggered = newValue } }
    }

    public var onMacroConflictTriggered: (([Macro]) -> Void)? {
        get { lock.withLock { state.onMacroConflictTriggered } }
        set { lock.withLock { state.onMacroConflictTriggered = newValue } }
    }

    public var onDoubleEscapeAbort: (() -> Void)? {
        get { lock.withLock { state.onDoubleEscapeAbort } }
        set { lock.withLock { state.onDoubleEscapeAbort = newValue } }
    }

    public var onCyborgEnterPressed: (() -> Void)? {
        get { lock.withLock { state.onCyborgEnterPressed } }
        set { lock.withLock { state.onCyborgEnterPressed = newValue } }
    }

    /// Invoked asynchronously (and throttled per bundle ID) when a website-scoped hotkey matches
    /// no fallback macro because Automation permission was denied or the active browser is unsupported.
    public var onWebsiteScopeBlocked: ((WebsiteScopeBlockedReason) -> Void)? {
        get { lock.withLock { state.onWebsiteScopeBlocked } }
        set { lock.withLock { state.onWebsiteScopeBlocked = newValue } }
    }

    /// Optional guard returning `true` when an abortable mode (recording, running, or element picking)
    /// is active so the second Escape press in a double-Escape abort is consumed instead of leaking through.
    public var shouldConsumeDoubleEscapeAbort: (() -> Bool)? {
        get { lock.withLock { state.shouldConsumeDoubleEscapeAbort } }
        set { lock.withLock { state.shouldConsumeDoubleEscapeAbort = newValue } }
    }

    public var activeAppBundleIDProvider: () -> String? {
        get {
            lock.withLock {
                if let custom = state.activeAppBundleIDProvider {
                    return custom
                }
                return { [weak self] in self?.cachedFrontmostBundleID() }
            }
        }
        set {
            lock.withLock { state.activeAppBundleIDProvider = newValue }
        }
    }

    public init(
        browserHostCache: ActiveBrowserHostCache = ActiveBrowserHostCache(),
        activeAppBundleIDProvider: (() -> String?)? = nil,
        websiteScopeBlockedThrottleInterval: TimeInterval = 15.0,
        noticeQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.shortcut-recognizer.notices",
            qos: .utility
        )
    ) {
        self.browserHostCache = browserHostCache
        self.websiteScopeBlockedThrottleInterval = max(0, websiteScopeBlockedThrottleInterval)
        self.noticeQueue = noticeQueue
        self.state.activeAppBundleIDProvider = activeAppBundleIDProvider

        if activeAppBundleIDProvider == nil {
            if Thread.isMainThread {
                self.state.cachedFrontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            } else {
                DispatchQueue.main.async { [weak self] in
                    let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    self?.updateCachedFrontmostBundleID(bundleID)
                }
            }
            self.workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.updateCachedFrontmostBundleID(app?.bundleIdentifier)
            }
        }
    }

    deinit {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// Updates the cached frontmost application bundle identifier (thread-safe).
    public func updateCachedFrontmostBundleID(_ bundleID: String?) {
        lock.withLock {
            state.cachedFrontmostBundleID = bundleID
        }
    }

    private func cachedFrontmostBundleID() -> String? {
        lock.withLock {
            state.cachedFrontmostBundleID
        }
    }

    /// Clears website-scope blocked notice throttling for a specific bundle ID or all bundle IDs.
    public func resetWebsiteScopeBlockedThrottle(for bundleID: String? = nil) {
        lock.withLock {
            if let bundleID = bundleID?.lowercased() {
                state.lastWebsiteScopeBlockedNoticeByBundleID.removeValue(forKey: bundleID)
            } else {
                state.lastWebsiteScopeBlockedNoticeByBundleID.removeAll()
            }
        }
    }

    private func emitWebsiteScopeBlockedIfAllowed(
        _ reason: WebsiteScopeBlockedReason,
        bundleID: String,
        now: TimeInterval,
        handler: ((WebsiteScopeBlockedReason) -> Void)?
    ) {
        guard let handler = handler else { return }
        let normalizedKey = bundleID.lowercased()
        let shouldEmit: Bool = lock.withLock {
            if let last = state.lastWebsiteScopeBlockedNoticeByBundleID[normalizedKey],
                now - last < websiteScopeBlockedThrottleInterval
            {
                return false
            }
            state.lastWebsiteScopeBlockedNoticeByBundleID[normalizedKey] = now
            return true
        }
        if shouldEmit {
            noticeQueue.async {
                handler(reason)
            }
        }
    }

    /// Returns `true` if the keystroke was consumed and should not propagate to the focused app.
    public func handleKeystroke(_ keystroke: Keystroke, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        enum Decision {
            case doubleEscape(handler: (() -> Void)?, shouldConsume: (() -> Bool)?)
            case cyborgContinue(handler: (() -> Void)?)
            case globalAction(handler: () -> Void)
            case resolveScopedMacro(
                bucket: MacroBucket,
                provider: (() -> String?)?,
                cachedBundleID: String?,
                onMacroTriggered: ((Macro) -> Void)?,
                onMacroConflictTriggered: (([Macro]) -> Void)?,
                onWebsiteScopeBlocked: ((WebsiteScopeBlockedReason) -> Void)?
            )
            case passThrough
        }

        let decision: Decision = lock.withLock {
            // 1. Double-tap Escape always checks for abort gesture
            if keystroke.key == .escape && keystroke.modifiers.hotkeyComparable.isEmpty {
                if let last = state.lastEscapeTime, now - last <= doubleEscapeWindow {
                    state.lastEscapeTime = nil
                    return .doubleEscape(
                        handler: state.onDoubleEscapeAbort,
                        shouldConsume: state.shouldConsumeDoubleEscapeAbort
                    )
                }
                state.lastEscapeTime = now
            } else {
                state.lastEscapeTime = nil
            }

            // 2. Cyborg Wait continuation (plain Return when enabled, or dedicated Continue shortcut)
            if state.isWaitingForCyborg || state.isWaitingForCyborgEnter {
                if state.isWaitingForCyborgEnter,
                    keystroke.key == .return || keystroke.key == .keypadEnter,
                    keystroke.modifiers.hotkeyComparable.isEmpty
                {
                    return .cyborgContinue(handler: state.onCyborgEnterPressed)
                }
                if state.isWaitingForCyborg {
                    let hotkey = state.cyborgContinueHotkey
                    let matchesContinueHotkey =
                        keystroke.matches(hotkey)
                        || (hotkey.key == .return
                            && keystroke.key == .keypadEnter
                            && keystroke.modifiers.hotkeyComparable == hotkey.modifiers.hotkeyComparable)
                    if matchesContinueHotkey {
                        return .cyborgContinue(handler: state.onCyborgEnterPressed)
                    }
                }
            }

            guard !state.suppressMacroTriggers else { return .passThrough }

            let normalizedKey = keystroke.normalized

            // 3. Global Keyloo system actions (Quick Launcher, Quick Record, etc.)
            if let action = state.globalActionsByKeystroke[normalizedKey] {
                return .globalAction(handler: action.handler)
            }

            // 4. Scoped user macros (.website > .app > .global)
            guard let bucket = state.macrosByKeystroke[normalizedKey] else {
                return .passThrough
            }

            return .resolveScopedMacro(
                bucket: bucket,
                provider: state.activeAppBundleIDProvider,
                cachedBundleID: state.cachedFrontmostBundleID,
                onMacroTriggered: state.onMacroTriggered,
                onMacroConflictTriggered: state.onMacroConflictTriggered,
                onWebsiteScopeBlocked: state.onWebsiteScopeBlocked
            )
        }

        switch decision {
        case .doubleEscape(let handler, let shouldConsume):
            let consumed = shouldConsume?() ?? false
            handler?()
            return consumed

        case .cyborgContinue(let handler):
            handler?()
            return true

        case .globalAction(let handler):
            handler()
            return true

        case .resolveScopedMacro(
            let bucket,
            let provider,
            let cachedBundleID,
            let onMacroTriggered,
            let onMacroConflictTriggered,
            let onWebsiteScopeBlocked
        ):
            let activeAppID: String?
            if bucket.hasAppOrWebsiteScope {
                activeAppID = provider != nil ? provider?() : cachedBundleID
            } else {
                activeAppID = nil
            }
            let lookupState: BrowserHostLookupState
            let normalizedActiveHost: String?
            if bucket.hasWebsiteScope {
                lookupState = browserHostCache.cachedLookupState(for: activeAppID)
                if case .host(let rawHost) = lookupState, !rawHost.isEmpty {
                    normalizedActiveHost = ShortcutScope.normalizeHost(rawHost)
                } else {
                    normalizedActiveHost = nil
                }
            } else {
                lookupState = .unavailable
                normalizedActiveHost = nil
            }

            let matched = resolveMacros(
                in: bucket,
                activeAppBundleID: activeAppID,
                normalizedActiveWebsiteHost: normalizedActiveHost
            )
            if matched.count == 1 {
                onMacroTriggered?(matched[0])
                return true
            } else if matched.count > 1 {
                if let onMacroConflictTriggered {
                    onMacroConflictTriggered(matched)
                } else {
                    onMacroTriggered?(matched[0])
                }
                return true
            }

            if bucket.hasWebsiteScope {
                switch lookupState {
                case .automationDenied(let bundleID):
                    emitWebsiteScopeBlockedIfAllowed(
                        .automationDenied(bundleID: bundleID),
                        bundleID: bundleID,
                        now: now,
                        handler: onWebsiteScopeBlocked
                    )
                case .unsupportedBrowser(let bundleID):
                    emitWebsiteScopeBlockedIfAllowed(
                        .unsupportedBrowser(bundleID: bundleID),
                        bundleID: bundleID,
                        now: now,
                        handler: onWebsiteScopeBlocked
                    )
                case .host, .unavailable:
                    break
                }
            }
            return false

        case .passThrough:
            return false
        }
    }

    private static func buildGlobalActionIndex(_ actions: [RegisteredGlobalAction]) -> [NormalizedKeystroke:
        RegisteredGlobalAction]
    {
        var index: [NormalizedKeystroke: RegisteredGlobalAction] = [:]
        index.reserveCapacity(actions.count)
        for action in actions {
            let key = action.keystroke.normalized
            if index[key] == nil {
                index[key] = action
            }
        }
        return index
    }

    private static func buildMacroIndex(_ macros: [Macro]) -> [NormalizedKeystroke: MacroBucket] {
        var index: [NormalizedKeystroke: MacroBucket] = [:]
        index.reserveCapacity(macros.count)
        for macro in macros {
            guard macro.isEnabled, let shortcut = macro.keyboardShortcut else { continue }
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
        return index
    }

    private func resolveMacros(
        in bucket: MacroBucket,
        activeAppBundleID: String?,
        normalizedActiveWebsiteHost: String?
    ) -> [Macro] {
        var bestMatches: [Macro] = []
        var bestSpecificity = -1

        for entry in bucket.entries {
            let specificity = entry.macro.keyboardShortcutScope.specificity
            if specificity < bestSpecificity {
                continue
            }
            if entry.macro.keyboardShortcutScope.matchesContext(
                activeAppBundleID: activeAppBundleID,
                activeWebsiteHost: normalizedActiveWebsiteHost,
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: entry.normalizedWebsiteHost
            ) {
                if specificity > bestSpecificity {
                    bestMatches = [entry.macro]
                    bestSpecificity = specificity
                } else {
                    bestMatches.append(entry.macro)
                }
            }
        }

        return bestMatches
    }
}
