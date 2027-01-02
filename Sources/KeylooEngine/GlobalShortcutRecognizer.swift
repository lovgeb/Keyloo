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

    private struct TypedStringEntry {
        let macro: Macro
        let trigger: TypedStringTrigger
        let normalizedWebsiteHost: String?
    }

    private struct TypedStringBucket {
        var entries: [TypedStringEntry] = []
        var hasAppOrWebsiteScope: Bool = false
        var hasWebsiteScope: Bool = false
    }

    private struct State {
        var globalActions: [RegisteredGlobalAction] = []
        var macros: [Macro] = []
        var globalActionsByKeystroke: [NormalizedKeystroke: RegisteredGlobalAction] = [:]
        var macrosByKeystroke: [NormalizedKeystroke: MacroBucket] = [:]
        var typedStringBucketsByLowercasedKeyword: [String: TypedStringBucket] = [:]
        var typedStringLengthsDescending: [Int] = []
        var maxTypedTriggerLength: Int = 0
        var typedCharacterBuffer: [Character] = []
        var lastTypedCharacterTime: TimeInterval?
        var macroIndexRebuildCount: Int = 0
        var globalActionIndexRebuildCount: Int = 0
        var suppressMacroTriggers: Bool = false
        var isWaitingForCyborgEnter: Bool = false
        var isWaitingForCyborg: Bool = false
        var cyborgContinueHotkey: Keystroke = Keystroke(key: .return, modifiers: [.control, .option])
        var onMacroTriggered: ((Macro) -> Void)?
        var onTypedStringMacroTriggered: ((Macro, TypedStringTrigger) -> Void)?
        var onMacroConflictTriggered: (([Macro]) -> Void)?
        var onDoubleEscapeAbort: (() -> Void)?
        var onCyborgEnterPressed: (() -> Void)?
        var onWebsiteScopeBlocked: ((WebsiteScopeBlockedReason) -> Void)?
        var shouldConsumeDoubleEscapeAbort: (() -> Bool)?
        var activeAppBundleIDProvider: (() -> String?)?
        var cachedFrontmostBundleID: String?
        var lastEscapeTime: TimeInterval?
        var lastMatchedTypedStringTrigger: TypedStringTrigger?
        var lastWebsiteScopeBlockedNoticeByBundleID: [String: TimeInterval] = [:]
    }

    private let lock = NSLock()
    private var state = State()
    private let doubleEscapeWindow: TimeInterval = 0.45
    private let websiteScopeBlockedThrottleInterval: TimeInterval
    private let typedStringIdleTimeout: TimeInterval
    private let secureFocusMonitor: SecureFieldFocusMonitor
    private let isSecureEventInputEnabled: @Sendable () -> Bool
    private let hasCustomActiveAppProvider: Bool
    private let noticeQueue: DispatchQueue
    private let secureFocusQueue: DispatchQueue
    private var workspaceObserver: NSObjectProtocol?
    private var workspaceTerminationObserver: NSObjectProtocol?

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
            let typedIndex = Self.buildTypedStringIndex(newValue)
            lock.withLock {
                state.macros = newValue
                state.macrosByKeystroke = index
                state.typedStringBucketsByLowercasedKeyword = typedIndex.buckets
                state.typedStringLengthsDescending = typedIndex.lengthsDescending
                state.maxTypedTriggerLength = typedIndex.maxLength
                if state.maxTypedTriggerLength == 0 {
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                } else if state.typedCharacterBuffer.count > state.maxTypedTriggerLength {
                    state.typedCharacterBuffer.removeFirst(
                        state.typedCharacterBuffer.count - state.maxTypedTriggerLength
                    )
                }
                state.macroIndexRebuildCount += 1
            }
            syncSecureFocusMonitor(hasTypedTriggers: typedIndex.maxLength > 0)
        }
    }

    /// When true, swallows keypresses for macro execution or hotkey recording without firing macros.
    public var suppressMacroTriggers: Bool {
        get { lock.withLock { state.suppressMacroTriggers } }
        set {
            lock.withLock {
                state.suppressMacroTriggers = newValue
                if newValue {
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                }
            }
        }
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

    /// Optional callback invoked when a single macro is triggered via its `typedStringTrigger`.
    /// Falls back to `onMacroTriggered` when `nil`.
    public var onTypedStringMacroTriggered: ((Macro, TypedStringTrigger) -> Void)? {
        get { lock.withLock { state.onTypedStringMacroTriggered } }
        set { lock.withLock { state.onTypedStringMacroTriggered = newValue } }
    }

    /// The `TypedStringTrigger` associated with the most recent trigger dispatch, or `nil` if the
    /// most recent dispatch came from a keyboard shortcut.
    public var lastMatchedTypedStringTrigger: TypedStringTrigger? {
        lock.withLock { state.lastMatchedTypedStringTrigger }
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

    public convenience init(
        browserHostCache: ActiveBrowserHostCache = ActiveBrowserHostCache(),
        activeAppBundleIDProvider: (() -> String?)? = nil,
        websiteScopeBlockedThrottleInterval: TimeInterval = 15.0,
        typedStringIdleTimeout: TimeInterval = 5.0,
        noticeQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.shortcut-recognizer.notices",
            qos: .utility
        )
    ) {
        self.init(
            browserHostCache: browserHostCache,
            activeAppBundleIDProvider: activeAppBundleIDProvider,
            websiteScopeBlockedThrottleInterval: websiteScopeBlockedThrottleInterval,
            typedStringIdleTimeout: typedStringIdleTimeout,
            secureFocusMonitor: SecureFieldFocusMonitor(),
            isSecureEventInputEnabled: { SecureTextFieldGuard.isSecureEventInputEnabled() },
            noticeQueue: noticeQueue
        )
    }

    init(
        browserHostCache: ActiveBrowserHostCache = ActiveBrowserHostCache(),
        activeAppBundleIDProvider: (() -> String?)? = nil,
        websiteScopeBlockedThrottleInterval: TimeInterval = 15.0,
        typedStringIdleTimeout: TimeInterval = 5.0,
        secureFocusMonitor: SecureFieldFocusMonitor,
        isSecureEventInputEnabled: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isSecureEventInputEnabled()
        },
        noticeQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.shortcut-recognizer.notices",
            qos: .utility
        ),
        secureFocusQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.shortcut-recognizer.secure-focus",
            qos: .userInitiated
        )
    ) {
        self.browserHostCache = browserHostCache
        self.websiteScopeBlockedThrottleInterval = max(0, websiteScopeBlockedThrottleInterval)
        self.typedStringIdleTimeout = max(0, typedStringIdleTimeout)
        self.secureFocusMonitor = secureFocusMonitor
        self.isSecureEventInputEnabled = isSecureEventInputEnabled
        self.hasCustomActiveAppProvider = activeAppBundleIDProvider != nil
        self.noticeQueue = noticeQueue
        self.secureFocusQueue = secureFocusQueue
        self.state.activeAppBundleIDProvider = activeAppBundleIDProvider

        self.secureFocusMonitor.onSecureFocusEvent = { [weak self] in
            self?.clearTypedStringBuffer()
        }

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
                guard let self = self else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.updateCachedFrontmostBundleID(app?.bundleIdentifier)
                self.secureFocusMonitor.updateFrontmostApplication(
                    pid: app?.processIdentifier,
                    refreshQueue: self.secureFocusQueue
                )
            }
            self.workspaceTerminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                self?.secureFocusMonitor.handleApplicationTerminated(pid: app.processIdentifier)
            }
        }
    }

    deinit {
        secureFocusMonitor.stop()
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let terminationObserver = workspaceTerminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver)
        }
    }

    /// Updates the cached frontmost application bundle identifier (thread-safe).
    /// Clears any buffered typed-string characters when the active application changes.
    public func updateCachedFrontmostBundleID(_ bundleID: String?) {
        lock.withLock {
            if state.cachedFrontmostBundleID != bundleID {
                state.cachedFrontmostBundleID = bundleID
                state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                state.lastTypedCharacterTime = nil
            }
        }
    }

    /// Discards any buffered typed-string characters from volatile in-memory state.
    public func clearTypedStringBuffer() {
        lock.withLock {
            state.typedCharacterBuffer.removeAll(keepingCapacity: false)
            state.lastTypedCharacterTime = nil
        }
    }

    /// Clears the rolling buffer on mouse clicks and asynchronously verifies focus if a target app
    /// may have missed a secure-field blur notification.
    public func handlePrimaryMouseDown() {
        clearTypedStringBuffer()
        if secureFocusMonitor.isSecureFieldFocused {
            let focusMonitor = self.secureFocusMonitor
            let expectedGeneration = focusMonitor.currentGeneration
            secureFocusQueue.async {
                focusMonitor.verifyFocusedElementIfNeeded(expectedGeneration: expectedGeneration)
            }
        }
    }

    /// Re-attaches the event-driven secure text field observer for the current frontmost app
    /// when typed-string triggers are active (e.g. after Accessibility permission is granted).
    public func refreshSecureFocusObserverIfNeeded() {
        let hasTypedTriggers = lock.withLock { state.maxTypedTriggerLength > 0 }
        guard hasTypedTriggers else { return }
        startSecureFocusMonitor()
    }

    private func syncSecureFocusMonitor(hasTypedTriggers: Bool) {
        guard hasTypedTriggers else {
            secureFocusMonitor.stop()
            return
        }
        guard !secureFocusMonitor.isRunning else { return }
        startSecureFocusMonitor()
    }

    private func startSecureFocusMonitor() {
        if hasCustomActiveAppProvider {
            secureFocusMonitor.start(frontmostPID: nil, refreshQueue: secureFocusQueue)
            return
        }
        if Thread.isMainThread {
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            secureFocusMonitor.start(frontmostPID: pid, refreshQueue: secureFocusQueue)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let shouldStart = self.lock.withLock { self.state.maxTypedTriggerLength > 0 }
                guard shouldStart else { return }
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                self.secureFocusMonitor.start(frontmostPID: pid, refreshQueue: self.secureFocusQueue)
            }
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
            clearTypedStringBuffer()
            let consumed = shouldConsume?() ?? false
            handler?()
            return consumed

        case .cyborgContinue(let handler):
            clearTypedStringBuffer()
            handler?()
            return true

        case .globalAction(let handler):
            clearTypedStringBuffer()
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
                lock.withLock {
                    state.lastMatchedTypedStringTrigger = nil
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                }
                onMacroTriggered?(matched[0])
                return true
            } else if matched.count > 1 {
                lock.withLock {
                    state.lastMatchedTypedStringTrigger = nil
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                }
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

    /// Processes a non-autorepeat `keyDown` event and its decoded Unicode characters against the
    /// rolling in-memory buffer for typed string triggers.
    public func handleTypedKey(
        _ keystroke: Keystroke,
        characters: String?,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        let hasTypedTriggers: Bool = lock.withLock {
            state.maxTypedTriggerLength > 0
        }
        guard hasTypedTriggers else { return }

        if isSecureEventInputEnabled() {
            clearTypedStringBuffer()
            return
        }

        let focusDecision = secureFocusMonitor.evaluateSynchronously()
        if focusDecision.shouldDrop {
            clearTypedStringBuffer()
            if focusDecision.shouldVerifyOnNavigation, Self.isFocusTransitionKey(keystroke.key) {
                let focusMonitor = self.secureFocusMonitor
                let expectedGeneration = focusDecision.generation
                secureFocusQueue.async {
                    focusMonitor.verifyFocusedElementIfNeeded(expectedGeneration: expectedGeneration)
                }
            }
            return
        }

        struct CandidateGroup {
            let entries: [TypedStringEntry]
            let hasAppOrWebsiteScope: Bool
            let hasWebsiteScope: Bool
        }

        struct MatchSnapshot {
            let candidates: [CandidateGroup]
            let provider: (() -> String?)?
            let cachedBundleID: String?
            let onMacroTriggered: ((Macro) -> Void)?
            let onTypedStringMacroTriggered: ((Macro, TypedStringTrigger) -> Void)?
            let onMacroConflictTriggered: (([Macro]) -> Void)?
            let onWebsiteScopeBlocked: ((WebsiteScopeBlockedReason) -> Void)?
        }

        let snapshot: MatchSnapshot? = lock.withLock {
            guard state.maxTypedTriggerLength > 0 else {
                return nil
            }
            if state.suppressMacroTriggers
                || keystroke.modifiers.hasNonShiftModifier
                || Self.isBufferClearingKey(keystroke.key)
            {
                state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                state.lastTypedCharacterTime = nil
                return nil
            }

            if let lastTime = state.lastTypedCharacterTime {
                let elapsed = now - lastTime
                if elapsed < 0 || elapsed > typedStringIdleTimeout {
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                }
            }

            if keystroke.key == .delete {
                if !state.typedCharacterBuffer.isEmpty {
                    state.typedCharacterBuffer.removeLast()
                }
                state.lastTypedCharacterTime = state.typedCharacterBuffer.isEmpty ? nil : now
                return nil
            }

            guard let characters,
                !characters.isEmpty,
                !characters.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else {
                state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                state.lastTypedCharacterTime = nil
                return nil
            }

            state.typedCharacterBuffer.append(contentsOf: characters)
            if state.typedCharacterBuffer.count > state.maxTypedTriggerLength {
                state.typedCharacterBuffer.removeFirst(
                    state.typedCharacterBuffer.count - state.maxTypedTriggerLength
                )
            }
            state.lastTypedCharacterTime = now

            var candidates: [CandidateGroup] = []
            for length in state.typedStringLengthsDescending where length <= state.typedCharacterBuffer.count {
                let rawSuffix = String(state.typedCharacterBuffer.suffix(length))
                let lowerSuffix = rawSuffix.lowercased()
                guard let bucket = state.typedStringBucketsByLowercasedKeyword[lowerSuffix] else {
                    continue
                }
                let caseMatched = bucket.entries.filter { entry in
                    !entry.trigger.isCaseSensitive || entry.trigger.keyword == rawSuffix
                }
                guard !caseMatched.isEmpty else { continue }
                candidates.append(
                    CandidateGroup(
                        entries: caseMatched,
                        hasAppOrWebsiteScope: bucket.hasAppOrWebsiteScope,
                        hasWebsiteScope: bucket.hasWebsiteScope
                    )
                )
            }

            guard !candidates.isEmpty else { return nil }

            return MatchSnapshot(
                candidates: candidates,
                provider: state.activeAppBundleIDProvider,
                cachedBundleID: state.cachedFrontmostBundleID,
                onMacroTriggered: state.onMacroTriggered,
                onTypedStringMacroTriggered: state.onTypedStringMacroTriggered,
                onMacroConflictTriggered: state.onMacroConflictTriggered,
                onWebsiteScopeBlocked: state.onWebsiteScopeBlocked
            )
        }

        guard let snapshot else { return }

        var resolvedAppID: String?
        var hasResolvedAppID = false
        var resolvedLookupState: BrowserHostLookupState = .unavailable
        var resolvedNormalizedHost: String?
        var hasResolvedWebsiteHost = false

        for candidate in snapshot.candidates {
            if candidate.hasAppOrWebsiteScope && !hasResolvedAppID {
                resolvedAppID = snapshot.provider != nil ? snapshot.provider?() : snapshot.cachedBundleID
                hasResolvedAppID = true
            }
            if candidate.hasWebsiteScope && !hasResolvedWebsiteHost {
                resolvedLookupState = browserHostCache.cachedLookupState(for: resolvedAppID)
                if case .host(let rawHost) = resolvedLookupState, !rawHost.isEmpty {
                    resolvedNormalizedHost = ShortcutScope.normalizeHost(rawHost)
                } else {
                    resolvedNormalizedHost = nil
                }
                hasResolvedWebsiteHost = true
            }

            let matched = resolveTypedStringEntries(
                in: candidate.entries,
                activeAppBundleID: candidate.hasAppOrWebsiteScope ? resolvedAppID : nil,
                normalizedActiveWebsiteHost: candidate.hasWebsiteScope ? resolvedNormalizedHost : nil
            )

            if !matched.isEmpty {
                let primaryTrigger = matched[0].trigger
                lock.withLock {
                    state.typedCharacterBuffer.removeAll(keepingCapacity: false)
                    state.lastTypedCharacterTime = nil
                    state.lastMatchedTypedStringTrigger = primaryTrigger
                }
                if matched.count == 1 {
                    if let onTypedStringMacroTriggered = snapshot.onTypedStringMacroTriggered {
                        onTypedStringMacroTriggered(matched[0].macro, primaryTrigger)
                    } else {
                        snapshot.onMacroTriggered?(matched[0].macro)
                    }
                } else if let onMacroConflictTriggered = snapshot.onMacroConflictTriggered {
                    onMacroConflictTriggered(matched.map(\.macro))
                } else if let onTypedStringMacroTriggered = snapshot.onTypedStringMacroTriggered {
                    onTypedStringMacroTriggered(matched[0].macro, primaryTrigger)
                } else {
                    snapshot.onMacroTriggered?(matched[0].macro)
                }
                return
            }

            if candidate.hasWebsiteScope {
                switch resolvedLookupState {
                case .automationDenied(let bundleID):
                    emitWebsiteScopeBlockedIfAllowed(
                        .automationDenied(bundleID: bundleID),
                        bundleID: bundleID,
                        now: now,
                        handler: snapshot.onWebsiteScopeBlocked
                    )
                case .unsupportedBrowser(let bundleID):
                    emitWebsiteScopeBlockedIfAllowed(
                        .unsupportedBrowser(bundleID: bundleID),
                        bundleID: bundleID,
                        now: now,
                        handler: snapshot.onWebsiteScopeBlocked
                    )
                case .host, .unavailable:
                    break
                }
            }
        }
    }

    private static func isFocusTransitionKey(_ key: KeyCode) -> Bool {
        switch key {
        case .tab, .return, .keypadEnter, .escape:
            return true
        default:
            return false
        }
    }

    private static func isBufferClearingKey(_ key: KeyCode) -> Bool {
        switch key {
        case .return, .keypadEnter, .tab, .escape, .forwardDelete,
            .home, .end, .pageUp, .pageDown,
            .leftArrow, .rightArrow, .upArrow, .downArrow,
            .help, .keypadClear,
            .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10,
            .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20:
            return true
        default:
            return false
        }
    }

    private static func buildTypedStringIndex(
        _ macros: [Macro]
    ) -> (buckets: [String: TypedStringBucket], lengthsDescending: [Int], maxLength: Int) {
        var buckets: [String: TypedStringBucket] = [:]
        var lengths = Set<Int>()
        var maxLength = 0

        for macro in macros {
            guard let trigger = macro.typedStringTrigger, trigger.isValid else { continue }
            let length = trigger.keyword.count
            guard length > 0, length <= TypedStringTrigger.maxLength else { continue }

            let key = trigger.keyword.lowercased()
            let normalizedHost: String?
            let isAppOrWebsite: Bool
            let isWebsite: Bool

            switch trigger.scope {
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

            var bucket = buckets[key] ?? TypedStringBucket()
            bucket.entries.append(
                TypedStringEntry(
                    macro: macro,
                    trigger: trigger,
                    normalizedWebsiteHost: normalizedHost
                )
            )
            if isAppOrWebsite { bucket.hasAppOrWebsiteScope = true }
            if isWebsite { bucket.hasWebsiteScope = true }
            buckets[key] = bucket

            lengths.insert(length)
            if length > maxLength {
                maxLength = length
            }
        }

        return (buckets, lengths.sorted(by: >), min(maxLength, TypedStringTrigger.maxLength))
    }

    private func resolveTypedStringEntries(
        in entries: [TypedStringEntry],
        activeAppBundleID: String?,
        normalizedActiveWebsiteHost: String?
    ) -> [TypedStringEntry] {
        var bestMatches: [TypedStringEntry] = []
        var bestSpecificity = -1

        for entry in entries {
            let specificity = entry.trigger.scope.specificity
            if specificity < bestSpecificity {
                continue
            }
            if entry.trigger.scope.matchesContext(
                activeAppBundleID: activeAppBundleID,
                activeWebsiteHost: normalizedActiveWebsiteHost,
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: entry.normalizedWebsiteHost
            ) {
                if specificity > bestSpecificity {
                    bestMatches = [entry]
                    bestSpecificity = specificity
                } else {
                    bestMatches.append(entry)
                }
            }
        }

        return bestMatches
    }
}
