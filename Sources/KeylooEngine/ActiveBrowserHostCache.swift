import AppKit
import ApplicationServices
import Foundation

/// Maintains an in-memory cache of the active browser's bundle identifier and active tab host,
/// refreshing asynchronously on a background worker queue so global event taps and `@MainActor`
/// UI presentation never block on `NSAppleScript` IPC.
public final class ActiveBrowserHostCache: @unchecked Sendable {
    public typealias HostFetcher = @Sendable (_ bundleID: String) -> String?

    public struct SupportedBrowser: Equatable, Hashable, Sendable {
        public let bundleID: String
        public let name: String

        public init(bundleID: String, name: String) {
            self.bundleID = bundleID
            self.name = name
        }
    }

    public static let supportedBrowsers: [SupportedBrowser] = [
        SupportedBrowser(bundleID: "com.apple.safari", name: "Safari"),
        SupportedBrowser(bundleID: "com.google.chrome", name: "Chrome"),
        SupportedBrowser(bundleID: "com.google.chrome.canary", name: "Chrome Canary"),
        SupportedBrowser(bundleID: "company.thebrowser.browser", name: "Arc"),
        SupportedBrowser(bundleID: "com.brave.browser", name: "Brave"),
        SupportedBrowser(bundleID: "com.microsoft.edgemac", name: "Edge")
    ]

    public static let supportedBrowserNames: [String] = supportedBrowsers.map(\.name)

    public static let supportedBrowserBundleIDs: Set<String> = Set(supportedBrowsers.map(\.bundleID))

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
        var pendingTitleRefreshWorkItem: DispatchWorkItem?
        var titleDebounceToken: UInt64 = 0
    }

    private final class CachedBrowserScript: @unchecked Sendable {
        private let lock = NSLock()
        private let source: String
        private var compiledScript: NSAppleScript?

        init(source: String) {
            self.source = source
        }

        func executeForHost() -> String? {
            lock.lock()
            defer { lock.unlock() }

            let script: NSAppleScript
            if let existing = compiledScript {
                script = existing
            } else {
                guard let created = NSAppleScript(source: source) else {
                    return nil
                }
                var compileError: NSDictionary?
                guard created.compileAndReturnError(&compileError), compileError == nil else {
                    return nil
                }
                compiledScript = created
                script = created
            }

            var err: NSDictionary?
            let descriptor = script.executeAndReturnError(&err)
            guard err == nil,
                let rawURL = descriptor.stringValue,
                let url = URL(string: rawURL)
            else {
                return nil
            }
            return url.host
        }
    }

    /// Runs all Accessibility observer creation, registration, window inspection, notification delivery,
    /// and teardown on a dedicated background `Thread` with its own `CFRunLoop` so `CFRunLoopGetMain()`
    /// never blocks on cross-process AX IPC.
    private final class AXObserverWorker: @unchecked Sendable {
        private let lock = NSLock()
        private var thread: Thread?
        private var runLoop: CFRunLoop?
        private var wakeupSource: CFRunLoopSource?
        private var pendingBlocks: [() -> Void] = []
        private var isInvalidated = false

        // Accessed exclusively on the worker thread
        private var axObserver: AXObserver?
        private var observedPID: pid_t?
        private var observedBundleID: String?
        private var observedWindow: AXUIElement?

        private let trustProvider: @Sendable () -> Bool
        private let axAttachHandler: (@Sendable (_ pid: pid_t, _ bundleID: String) -> Void)?
        private let axDetachHandler: (@Sendable () -> Void)?
        var onNotification: (@Sendable (_ notification: String, _ bundleID: String) -> Void)?

        init(
            trustProvider: @escaping @Sendable () -> Bool,
            axAttachHandler: (@Sendable (_ pid: pid_t, _ bundleID: String) -> Void)?,
            axDetachHandler: (@Sendable () -> Void)?
        ) {
            self.trustProvider = trustProvider
            self.axAttachHandler = axAttachHandler
            self.axDetachHandler = axDetachHandler
        }

        func scheduleAttach(for pid: pid_t, bundleID: String) {
            enqueue { [weak self] in
                guard let self = self else { return }
                if let customAttach = self.axAttachHandler {
                    customAttach(pid, bundleID)
                } else {
                    self.attachAXObserver(for: pid, bundleID: bundleID)
                }
            }
        }

        func scheduleDetach() {
            lock.lock()
            let hasThread = thread != nil
            let hasCustomDetach = axDetachHandler != nil
            lock.unlock()
            guard hasThread || hasCustomDetach else { return }

            enqueue { [weak self] in
                guard let self = self else { return }
                if let customDetach = self.axDetachHandler {
                    customDetach()
                } else {
                    self.detachAXObserver()
                }
            }
        }

        func invalidate() {
            lock.lock()
            guard !isInvalidated else {
                lock.unlock()
                return
            }
            isInvalidated = true
            pendingBlocks.removeAll()
            let rl = runLoop
            let source = wakeupSource
            lock.unlock()

            if let source = source {
                CFRunLoopSourceSignal(source)
            }
            if let rl = rl {
                CFRunLoopWakeUp(rl)
                CFRunLoopStop(rl)
            }
        }

        private func enqueue(_ block: @escaping () -> Void) {
            let rl: CFRunLoop?
            let source: CFRunLoopSource?

            lock.lock()
            guard !isInvalidated else {
                lock.unlock()
                return
            }
            pendingBlocks.append(block)
            if thread == nil {
                let workerThread = Thread {
                    self.runLoopMain()
                }
                workerThread.name = "app.keyloo.browser-ax-observer"
                workerThread.qualityOfService = .utility
                thread = workerThread
                workerThread.start()
            }
            rl = runLoop
            source = wakeupSource
            lock.unlock()

            if let source = source, let rl = rl {
                CFRunLoopSourceSignal(source)
                CFRunLoopWakeUp(rl)
            }
        }

        private func runLoopMain() {
            autoreleasepool {
                guard let currentRunLoop = CFRunLoopGetCurrent() else { return }

                var context = CFRunLoopSourceContext(
                    version: 0,
                    info: Unmanaged.passUnretained(self).toOpaque(),
                    retain: nil,
                    release: nil,
                    copyDescription: nil,
                    equal: nil,
                    hash: nil,
                    schedule: nil,
                    cancel: nil,
                    perform: { info in
                        guard let info = info else { return }
                        let worker = Unmanaged<AXObserverWorker>.fromOpaque(info).takeUnretainedValue()
                        worker.drainPendingBlocks()
                    }
                )
                guard let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context) else {
                    return
                }

                CFRunLoopAddSource(currentRunLoop, source, .commonModes)

                lock.lock()
                runLoop = currentRunLoop
                wakeupSource = source
                let alreadyInvalidated = isInvalidated
                lock.unlock()

                if alreadyInvalidated {
                    detachAXObserver()
                    CFRunLoopRemoveSource(currentRunLoop, source, .commonModes)
                    lock.lock()
                    runLoop = nil
                    wakeupSource = nil
                    pendingBlocks.removeAll()
                    lock.unlock()
                    return
                }

                drainPendingBlocks()

                while true {
                    lock.lock()
                    let stopped = isInvalidated
                    lock.unlock()
                    if stopped { break }

                    autoreleasepool {
                        CFRunLoopRun()
                    }
                }

                detachAXObserver()
                CFRunLoopRemoveSource(currentRunLoop, source, .commonModes)

                lock.lock()
                runLoop = nil
                wakeupSource = nil
                pendingBlocks.removeAll()
                lock.unlock()
            }
        }

        private func drainPendingBlocks() {
            while true {
                lock.lock()
                if isInvalidated {
                    pendingBlocks.removeAll()
                    lock.unlock()
                    if let currentRunLoop = CFRunLoopGetCurrent() {
                        CFRunLoopStop(currentRunLoop)
                    }
                    return
                }
                guard !pendingBlocks.isEmpty else {
                    lock.unlock()
                    return
                }
                let blocks = pendingBlocks
                pendingBlocks.removeAll()
                lock.unlock()

                for block in blocks {
                    lock.lock()
                    let stopped = isInvalidated
                    lock.unlock()
                    if stopped {
                        if let currentRunLoop = CFRunLoopGetCurrent() {
                            CFRunLoopStop(currentRunLoop)
                        }
                        return
                    }
                    block()
                }
            }
        }

        private func attachAXObserver(for pid: pid_t, bundleID: String) {
            guard trustProvider() else {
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
                let worker = Unmanaged<AXObserverWorker>.fromOpaque(refcon).takeUnretainedValue()
                worker.handleAXCallback(notification as String)
            }

            let err = AXObserverCreate(pid, callback, &observer)
            guard err == .success, let createdObserver = observer,
                let currentRunLoop = CFRunLoopGetCurrent()
            else {
                return
            }

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let axApp = AXUIElementCreateApplication(pid)

            _ = AXObserverAddNotification(
                createdObserver, axApp, kAXFocusedWindowChangedNotification as CFString, refcon)
            _ = AXObserverAddNotification(createdObserver, axApp, kAXMainWindowChangedNotification as CFString, refcon)
            _ = AXObserverAddNotification(createdObserver, axApp, kAXTitleChangedNotification as CFString, refcon)

            let runLoopSource = AXObserverGetRunLoopSource(createdObserver)
            CFRunLoopAddSource(currentRunLoop, runLoopSource, .commonModes)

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

            guard trustProvider(),
                let window = AXElementInspector.frontWindowElement(pid: pid)
            else {
                return
            }

            let refcon = Unmanaged.passUnretained(self).toOpaque()
            if AXObserverAddNotification(observer, window, kAXTitleChangedNotification as CFString, refcon) == .success
            {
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

            if let currentRunLoop = CFRunLoopGetCurrent() {
                let runLoopSource = AXObserverGetRunLoopSource(observer)
                CFRunLoopRemoveSource(currentRunLoop, runLoopSource, .commonModes)
            }

            axObserver = nil
            observedPID = nil
            observedBundleID = nil
            observedWindow = nil
        }

        private func handleAXCallback(_ notification: String) {
            guard let bundleID = observedBundleID else { return }
            if notification == kAXFocusedWindowChangedNotification || notification == kAXMainWindowChangedNotification {
                reattachFocusedWindowTitleObserver()
            }
            onNotification?(notification, bundleID)
        }
    }

    private static let browserScriptCacheLock = NSLock()
    private static var browserScriptCache: [String: CachedBrowserScript] = [:]

    private let lock = NSLock()
    private var state = State()
    private let workerQueue: DispatchQueue
    private let titleChangeDebounceInterval: TimeInterval
    private let hostFetcher: HostFetcher
    private let trustProvider: @Sendable () -> Bool
    private let frontmostAppProvider: @Sendable () -> (bundleID: String?, pid: pid_t)?
    private let axWorker: AXObserverWorker

    // Workspace observer
    private var workspaceObserver: NSObjectProtocol?

    public convenience init(
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.browser-host-cache",
            qos: .userInitiated,
            attributes: .concurrent
        ),
        titleChangeDebounceInterval: TimeInterval = 0.2,
        hostFetcher: @escaping HostFetcher = { ActiveBrowserHostCache.fetchBrowserHost(for: $0) }
    ) {
        self.init(
            workerQueue: workerQueue,
            titleChangeDebounceInterval: titleChangeDebounceInterval,
            trustProvider: { AXIsProcessTrusted() },
            frontmostAppProvider: {
                guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
                return (front.bundleIdentifier, front.processIdentifier)
            },
            axAttachHandler: nil,
            axDetachHandler: nil,
            hostFetcher: hostFetcher
        )
    }

    internal static func makeForTesting(
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.browser-host-cache.test",
            qos: .userInitiated,
            attributes: .concurrent
        ),
        titleChangeDebounceInterval: TimeInterval = 0.2,
        trustProvider: @escaping @Sendable () -> Bool = { true },
        frontmostAppProvider: @escaping @Sendable () -> (bundleID: String?, pid: pid_t)? = { nil },
        axAttachHandler: (@Sendable (_ pid: pid_t, _ bundleID: String) -> Void)? = nil,
        axDetachHandler: (@Sendable () -> Void)? = nil,
        hostFetcher: @escaping HostFetcher = { _ in nil }
    ) -> ActiveBrowserHostCache {
        ActiveBrowserHostCache(
            workerQueue: workerQueue,
            titleChangeDebounceInterval: titleChangeDebounceInterval,
            trustProvider: trustProvider,
            frontmostAppProvider: frontmostAppProvider,
            axAttachHandler: axAttachHandler,
            axDetachHandler: axDetachHandler,
            hostFetcher: hostFetcher
        )
    }

    private init(
        workerQueue: DispatchQueue,
        titleChangeDebounceInterval: TimeInterval,
        trustProvider: @escaping @Sendable () -> Bool,
        frontmostAppProvider: @escaping @Sendable () -> (bundleID: String?, pid: pid_t)?,
        axAttachHandler: (@Sendable (_ pid: pid_t, _ bundleID: String) -> Void)?,
        axDetachHandler: (@Sendable () -> Void)?,
        hostFetcher: @escaping HostFetcher
    ) {
        self.workerQueue = workerQueue
        self.titleChangeDebounceInterval = max(0, titleChangeDebounceInterval)
        self.trustProvider = trustProvider
        self.frontmostAppProvider = frontmostAppProvider
        self.hostFetcher = hostFetcher
        self.axWorker = AXObserverWorker(
            trustProvider: trustProvider,
            axAttachHandler: axAttachHandler,
            axDetachHandler: axDetachHandler
        )
        self.axWorker.onNotification = { [weak self] notification, bundleID in
            self?.handleAXNotification(notification, bundleID: bundleID)
        }
    }

    deinit {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
        cancelPendingTitleRefresh()
        axWorker.invalidate()
    }

    public static func isSupportedBrowser(bundleID: String?) -> Bool {
        normalizedSupportedBundleID(bundleID) != nil
    }

    private static func normalizedSupportedBundleID(_ bundleID: String?) -> String? {
        guard let normalized = bundleID?.lowercased(),
            supportedBrowserBundleIDs.contains(normalized)
        else {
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

        if let front = frontmostAppProvider() {
            updateActiveApplication(
                bundleID: front.bundleID,
                pid: front.pid,
                refreshIfBrowser: true
            )
        }
    }

    /// Stops observing workspace and accessibility notifications without blocking the caller.
    public func stop() {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
        cancelPendingTitleRefresh()
        scheduleAXDetach()
    }

    /// Re-attaches the AX observer for the current frontmost browser if Accessibility permission
    /// was granted after `start()`. All AX IPC executes asynchronously on the background worker thread.
    public func refreshAXObserverIfNeeded() {
        guard trustProvider(),
            let front = frontmostAppProvider(),
            let normalized = Self.normalizedSupportedBundleID(front.bundleID)
        else {
            return
        }
        scheduleAXAttach(for: front.pid, bundleID: normalized)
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
    /// switching to a non-browser app or to a different browser, cancels any pending debounced
    /// title-change refresh, and optionally schedules a background refresh for supported browsers.
    public func updateActiveApplication(
        bundleID: String?,
        pid: pid_t? = nil,
        refreshIfBrowser: Bool = true
    ) {
        let normalized = Self.normalizedSupportedBundleID(bundleID)

        let shouldRefresh: Bool
        let cancelledTitleWorkItem: DispatchWorkItem?
        lock.lock()
        cancelledTitleWorkItem = state.pendingTitleRefreshWorkItem
        state.pendingTitleRefreshWorkItem = nil
        state.titleDebounceToken &+= 1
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

        cancelledTitleWorkItem?.cancel()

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

        let shouldRunTrailing =
            bundleState.needsTrailingRefresh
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
        axWorker.scheduleAttach(for: pid, bundleID: bundleID)
    }

    private func scheduleAXDetach() {
        axWorker.scheduleDetach()
    }

    private func cancelPendingTitleRefresh() {
        lock.lock()
        let workItem = state.pendingTitleRefreshWorkItem
        state.pendingTitleRefreshWorkItem = nil
        state.titleDebounceToken &+= 1
        lock.unlock()
        workItem?.cancel()
    }

    internal func handleAXNotification(_ notification: String, bundleID: String) {
        guard let normalized = Self.normalizedSupportedBundleID(bundleID) else { return }

        if notification == kAXFocusedWindowChangedNotification || notification == kAXMainWindowChangedNotification {
            cancelPendingTitleRefresh()
            requestRefresh(for: normalized)
            return
        }

        if notification == kAXTitleChangedNotification && titleChangeDebounceInterval > 0 {
            let previousWorkItem: DispatchWorkItem?
            let workItem: DispatchWorkItem

            lock.lock()
            guard state.activeBundleID == normalized else {
                lock.unlock()
                return
            }
            let generation = state.generation
            state.titleDebounceToken &+= 1
            let token = state.titleDebounceToken
            previousWorkItem = state.pendingTitleRefreshWorkItem

            workItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                let shouldRefresh: Bool
                self.lock.lock()
                if self.state.titleDebounceToken == token
                    && self.state.activeBundleID == normalized
                    && self.state.generation == generation
                {
                    self.state.pendingTitleRefreshWorkItem = nil
                    shouldRefresh = true
                } else {
                    shouldRefresh = false
                }
                self.lock.unlock()

                if shouldRefresh {
                    self.requestRefresh(for: normalized)
                }
            }
            state.pendingTitleRefreshWorkItem = workItem
            lock.unlock()

            previousWorkItem?.cancel()
            workerQueue.asyncAfter(deadline: .now() + titleChangeDebounceInterval, execute: workItem)
            return
        }

        requestRefresh(for: normalized)
    }

    // MARK: - AppleScript Host Lookup (Background Worker Only)

    private static func scriptSource(for normalizedBundleID: String) -> String? {
        switch normalizedBundleID {
        case "com.apple.safari":
            return "tell application \"Safari\" to get URL of current tab of front window"
        case "com.google.chrome", "com.google.chrome.canary":
            return "tell application \"Google Chrome\" to get URL of active tab of front window"
        case "company.thebrowser.browser":
            return "tell application \"Arc\" to get URL of active tab of front window"
        case "com.brave.browser":
            return "tell application \"Brave Browser\" to get URL of active tab of front window"
        case "com.microsoft.edgemac":
            return "tell application \"Microsoft Edge\" to get URL of active tab of front window"
        default:
            return nil
        }
    }

    /// Synchronous active-tab host lookup for the supported macOS browsers.
    /// Compiles and caches each browser's `NSAppleScript` instance per bundle identifier.
    /// Intended for background worker execution only — never call on `@MainActor` or an event tap.
    public static func fetchBrowserHost(for bundleID: String?) -> String? {
        guard let normalized = bundleID?.lowercased(),
            let source = scriptSource(for: normalized)
        else {
            return nil
        }

        let cachedScript: CachedBrowserScript
        browserScriptCacheLock.lock()
        if let existing = browserScriptCache[normalized] {
            cachedScript = existing
        } else {
            let created = CachedBrowserScript(source: source)
            browserScriptCache[normalized] = created
            cachedScript = created
        }
        browserScriptCacheLock.unlock()

        return cachedScript.executeForHost()
    }
}
