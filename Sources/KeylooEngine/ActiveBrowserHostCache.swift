import AppKit
import ApplicationServices
import Foundation

/// Maintains an in-memory cache of the active browser's bundle identifier and active tab host,
/// refreshing asynchronously on a background worker queue so global event taps and `@MainActor`
/// UI presentation never block on `NSAppleScript` IPC.
public final class ActiveBrowserHostCache: @unchecked Sendable {
    public typealias HostFetcher = @Sendable (_ bundleID: String) -> String?

    public static let supportedBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.google.chrome",
        "com.google.chrome.canary",
        "company.thebrowser.browser",
        "com.brave.browser",
        "com.microsoft.edgemac"
    ]

    private struct BundleRefreshState {
        var isInFlight: Bool = false
        var needsTrailingRefresh: Bool = false
        var inFlightCompletions: [(String?) -> Void] = []
        var trailingCompletions: [(String?) -> Void] = []
    }

    private struct State {
        var activeBundleID: String?
        var cachedHost: String?
        var generation: UInt64 = 0
        var refreshStates: [String: BundleRefreshState] = [:]
    }

    private let lock = NSLock()
    private var state = State()
    private let workerQueue: DispatchQueue
    private let hostFetcher: HostFetcher

    // Workspace & AX observers (managed on main thread)
    private var workspaceObserver: NSObjectProtocol?
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var observedBundleID: String?
    private var observedWindow: AXUIElement?

    public init(
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.browser-host-cache",
            qos: .userInitiated,
            attributes: .concurrent
        ),
        hostFetcher: @escaping HostFetcher = { ActiveBrowserHostCache.fetchBrowserHost(for: $0) }
    ) {
        self.workerQueue = workerQueue
        self.hostFetcher = hostFetcher
    }

    deinit {
        stop()
    }

    public static func isSupportedBrowser(bundleID: String?) -> Bool {
        normalizedSupportedBundleID(bundleID) != nil
    }

    private static func normalizedSupportedBundleID(_ bundleID: String?) -> String? {
        guard let normalized = bundleID?.lowercased(),
              supportedBrowserBundleIDs.contains(normalized) else {
            return nil
        }
        return normalized
    }

    /// Starts observing frontmost application activations and (when Accessibility permission is granted)
    /// focused browser window/title changes to keep the cached host fresh in the background.
    public func start() {
        guard workspaceObserver == nil else { return }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self?.updateActiveApplication(
                bundleID: app.bundleIdentifier,
                pid: app.processIdentifier,
                refreshIfBrowser: true
            )
        }

        if let front = NSWorkspace.shared.frontmostApplication {
            updateActiveApplication(
                bundleID: front.bundleIdentifier,
                pid: front.processIdentifier,
                refreshIfBrowser: true
            )
        }
    }

    /// Stops observing workspace and accessibility notifications.
    public func stop() {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
        detachAXObserver()
    }

    /// Re-attaches the AX observer for the current frontmost browser if Accessibility permission
    /// was granted after `start()`.
    public func refreshAXObserverIfNeeded() {
        guard AXIsProcessTrusted(),
              let front = NSWorkspace.shared.frontmostApplication,
              let normalized = Self.normalizedSupportedBundleID(front.bundleIdentifier) else {
            return
        }
        attachAXObserver(for: front.processIdentifier, bundleID: normalized)
        requestRefresh(for: normalized)
    }

    /// Pure in-memory read of the cached active tab host for `bundleID`.
    /// Never performs cross-process IPC and is safe to call from `CGEvent` tap callbacks.
    public func cachedHost(for bundleID: String?) -> String? {
        guard let normalized = Self.normalizedSupportedBundleID(bundleID) else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        guard state.activeBundleID == normalized else {
            return nil
        }
        return state.cachedHost
    }

    /// Returns the currently cached active browser bundle identifier (lowercased), if any.
    public var cachedBrowserBundleID: String? {
        lock.lock()
        defer { lock.unlock() }
        return state.activeBundleID
    }

    /// Updates the active frontmost application. Immediately invalidates the cached host when
    /// switching to a non-browser app or to a different browser, and optionally schedules a
    /// background refresh for supported browsers.
    public func updateActiveApplication(
        bundleID: String?,
        pid: pid_t? = nil,
        refreshIfBrowser: Bool = true
    ) {
        let normalized = Self.normalizedSupportedBundleID(bundleID)

        let shouldRefresh: Bool
        lock.lock()
        if let normalized = normalized {
            if state.activeBundleID != normalized {
                state.activeBundleID = normalized
                state.cachedHost = nil
                state.generation &+= 1
            }
            shouldRefresh = refreshIfBrowser
        } else {
            state.activeBundleID = nil
            state.cachedHost = nil
            state.generation &+= 1
            shouldRefresh = false
        }
        lock.unlock()

        if let normalized = normalized, let pid = pid {
            scheduleAXAttach(for: pid, bundleID: normalized)
        } else {
            scheduleAXDetach()
        }

        if shouldRefresh, let normalized = normalized {
            requestRefresh(for: normalized)
        }
    }

    /// Requests an asynchronous background refresh of the active tab host for `bundleID`.
    /// Overlapping requests for the same browser coalesce into at most one in-flight lookup
    /// plus a single trailing lookup so rapid tab switches never pile up AppleScript IPC.
    public func requestRefresh(
        for bundleID: String?,
        completion: ((String?) -> Void)? = nil
    ) {
        guard let normalized = Self.normalizedSupportedBundleID(bundleID) else {
            completion?(nil)
            return
        }

        let shouldStartNow: Bool
        let generation: UInt64

        lock.lock()
        var bundleState = state.refreshStates[normalized] ?? BundleRefreshState()
        if bundleState.isInFlight {
            bundleState.needsTrailingRefresh = true
            if let completion = completion {
                bundleState.trailingCompletions.append(completion)
            }
            state.refreshStates[normalized] = bundleState
            shouldStartNow = false
            generation = state.generation
        } else {
            bundleState.isInFlight = true
            bundleState.needsTrailingRefresh = false
            if let completion = completion {
                bundleState.inFlightCompletions.append(completion)
            }
            state.refreshStates[normalized] = bundleState
            shouldStartNow = true
            generation = state.generation
        }
        lock.unlock()

        if shouldStartNow {
            dispatchFetch(for: normalized, generation: generation)
        }
    }

    private func dispatchFetch(for bundleID: String, generation: UInt64) {
        workerQueue.async { [weak self] in
            guard let self = self else { return }
            let fetchedHost = self.hostFetcher(bundleID)
            self.finishFetch(for: bundleID, generation: generation, host: fetchedHost)
        }
    }

    private func finishFetch(for bundleID: String, generation: UInt64, host: String?) {
        let completionsToCall: [(String?) -> Void]
        let nextGeneration: UInt64?

        lock.lock()
        if state.activeBundleID == bundleID && state.generation == generation {
            state.cachedHost = host
        }

        var bundleState = state.refreshStates[bundleID] ?? BundleRefreshState()
        completionsToCall = bundleState.inFlightCompletions
        bundleState.inFlightCompletions = []

        let shouldRunTrailing = bundleState.needsTrailingRefresh
            && (!bundleState.trailingCompletions.isEmpty || state.activeBundleID == bundleID)

        if shouldRunTrailing {
            bundleState.needsTrailingRefresh = false
            bundleState.inFlightCompletions = bundleState.trailingCompletions
            bundleState.trailingCompletions = []
            state.refreshStates[bundleID] = bundleState
            nextGeneration = state.generation
        } else {
            bundleState.isInFlight = false
            bundleState.needsTrailingRefresh = false
            state.refreshStates.removeValue(forKey: bundleID)
            nextGeneration = nil
        }
        lock.unlock()

        for completion in completionsToCall {
            completion(host)
        }

        if let nextGeneration = nextGeneration {
            dispatchFetch(for: bundleID, generation: nextGeneration)
        }
    }

    // MARK: - Accessibility Window/Title Observation

    private func scheduleAXAttach(for pid: pid_t, bundleID: String) {
        if Thread.isMainThread {
            attachAXObserver(for: pid, bundleID: bundleID)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.attachAXObserver(for: pid, bundleID: bundleID)
            }
        }
    }

    private func scheduleAXDetach() {
        if Thread.isMainThread {
            detachAXObserver()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.detachAXObserver()
            }
        }
    }

    private func attachAXObserver(for pid: pid_t, bundleID: String) {
        guard AXIsProcessTrusted() else {
            detachAXObserver()
            return
        }

        if observedPID == pid && observedBundleID == bundleID && axObserver != nil {
            if observedWindow == nil {
                reattachFocusedWindowTitleObserver()
            }
            return
        }

        detachAXObserver()

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon = refcon else { return }
            let cache = Unmanaged<ActiveBrowserHostCache>.fromOpaque(refcon).takeUnretainedValue()
            cache.handleAXNotification(notification as String)
        }

        let err = AXObserverCreate(pid, callback, &observer)
        guard err == .success, let createdObserver = observer else { return }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let axApp = AXUIElementCreateApplication(pid)

        _ = AXObserverAddNotification(createdObserver, axApp, kAXFocusedWindowChangedNotification as CFString, refcon)
        _ = AXObserverAddNotification(createdObserver, axApp, kAXMainWindowChangedNotification as CFString, refcon)
        _ = AXObserverAddNotification(createdObserver, axApp, kAXTitleChangedNotification as CFString, refcon)

        let runLoopSource = AXObserverGetRunLoopSource(createdObserver)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)

        axObserver = createdObserver
        observedPID = pid
        observedBundleID = bundleID

        reattachFocusedWindowTitleObserver()
    }

    private func reattachFocusedWindowTitleObserver() {
        guard let observer = axObserver, let pid = observedPID else { return }
        if let previousWindow = observedWindow {
            _ = AXObserverRemoveNotification(observer, previousWindow, kAXTitleChangedNotification as CFString)
            observedWindow = nil
        }

        guard AXIsProcessTrusted(),
              let window = AXElementInspector.frontWindowElement(pid: pid) else {
            return
        }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if AXObserverAddNotification(observer, window, kAXTitleChangedNotification as CFString, refcon) == .success {
            observedWindow = window
        }
    }

    private func detachAXObserver() {
        guard let observer = axObserver else {
            observedPID = nil
            observedBundleID = nil
            observedWindow = nil
            return
        }

        if let window = observedWindow {
            _ = AXObserverRemoveNotification(observer, window, kAXTitleChangedNotification as CFString)
        }
        if let pid = observedPID {
            let axApp = AXUIElementCreateApplication(pid)
            _ = AXObserverRemoveNotification(observer, axApp, kAXFocusedWindowChangedNotification as CFString)
            _ = AXObserverRemoveNotification(observer, axApp, kAXMainWindowChangedNotification as CFString)
            _ = AXObserverRemoveNotification(observer, axApp, kAXTitleChangedNotification as CFString)
        }

        let runLoopSource = AXObserverGetRunLoopSource(observer)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)

        axObserver = nil
        observedPID = nil
        observedBundleID = nil
        observedWindow = nil
    }

    private func handleAXNotification(_ notification: String) {
        guard let bundleID = observedBundleID else { return }
        if notification == kAXFocusedWindowChangedNotification || notification == kAXMainWindowChangedNotification {
            reattachFocusedWindowTitleObserver()
        }
        requestRefresh(for: bundleID)
    }

    // MARK: - AppleScript Host Lookup (Background Worker Only)

    /// Synchronous active-tab host lookup for the supported macOS browsers.
    /// Intended for background worker execution only — never call on `@MainActor` or an event tap.
    public static func fetchBrowserHost(for bundleID: String?) -> String? {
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
