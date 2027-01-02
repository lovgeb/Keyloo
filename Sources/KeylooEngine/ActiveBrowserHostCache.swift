import AppKit
import ApplicationServices
import Foundation
import KeylooCore

/// Snapshot of the most recently detected active browser tab host.
public struct RecentBrowserHost: Equatable, Sendable {
    public let host: String
    public let bundleID: String
    public let updatedAt: Date

    public init(host: String, bundleID: String, updatedAt: Date = Date()) {
        self.host = host
        self.bundleID = bundleID
        self.updatedAt = updatedAt
    }
}

/// Typed result of an active browser tab host lookup.
public enum BrowserHostLookupState: Equatable, Sendable {
    case host(String)
    case automationDenied(bundleID: String)
    case unsupportedBrowser(bundleID: String)
    case unavailable

    public var host: String? {
        if case .host(let value) = self {
            return value
        }
        return nil
    }
}

/// Maintains an in-memory cache of the active browser's bundle identifier and active tab host,
/// refreshing asynchronously on a background worker queue so global event taps and `@MainActor`
/// UI presentation never block on Accessibility or `NSAppleScript` IPC.
public final class ActiveBrowserHostCache: @unchecked Sendable {
    public typealias HostFetcher = @Sendable (_ bundleID: String) -> String?
    public typealias AXHostFetcher = @Sendable (_ bundleID: String, _ pid: pid_t?) -> String?
    public typealias LookupStateFetcher = @Sendable (_ bundleID: String) -> BrowserHostLookupState

    public static let automationDeniedErrorNumber: Int = -1743

    public static let supportedBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "company.thebrowser.browser",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.canary",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "io.github.zen-browser.zen",
        "com.vivaldi.vivaldi",
        "com.kagi.kagimacos"
    ]

    private static let skippedAXTraversalRoles: Set<String> = [
        "AXMenuBar",
        "AXMenu",
        "AXSheet",
        "AXDrawer",
        "AXScrollBar",
        "AXTable",
        "AXOutline",
        "AXList"
    ]

    private static let addressBarKeywords: [String] = [
        "address",
        "url",
        "location",
        "omnibox",
        "web_browser_address"
    ]

    private struct BundleRefreshState {
        var isInFlight: Bool = false
        var needsTrailingRefresh: Bool = false
        var inFlightCompletions: [(String?) -> Void] = []
        var trailingCompletions: [(String?) -> Void] = []
    }

    private struct State {
        var activeBundleID: String?
        var activePID: pid_t?
        var cachedLookupState: BrowserHostLookupState = .unavailable
        var lastDetectedHost: RecentBrowserHost?
        var discoveredBrowserBundleIDs: Set<String> = []
        var registeredWebBrowserBundleIDs: Set<String> = []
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

        func executeForLookupState(bundleID: String) -> BrowserHostLookupState {
            lock.lock()
            defer { lock.unlock() }

            let script: NSAppleScript
            if let existing = compiledScript {
                script = existing
            } else {
                guard let created = NSAppleScript(source: source) else {
                    return .unavailable
                }
                var compileError: NSDictionary?
                guard created.compileAndReturnError(&compileError), compileError == nil else {
                    return .unavailable
                }
                compiledScript = created
                script = created
            }

            var err: NSDictionary?
            let descriptor = script.executeAndReturnError(&err)
            if let err = err {
                return ActiveBrowserHostCache.lookupState(forAppleScriptError: err, bundleID: bundleID)
            }
            guard let rawURL = descriptor.stringValue,
                let host = ActiveBrowserHostCache.extractHost(fromRawURLString: rawURL)
            else {
                return .unavailable
            }
            return .host(host)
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
    private let customHostFetcher: HostFetcher?
    private let axHostFetcher: AXHostFetcher
    private let appleScriptLookupFetcher: LookupStateFetcher
    private let registeredBrowserBundleIDsProvider: (@Sendable () -> Set<String>)?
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
        hostFetcher: HostFetcher? = nil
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
            hostFetcher: hostFetcher,
            axHostFetcher: { bundleID, pid in
                ActiveBrowserHostCache.fetchBrowserHostViaAccessibility(for: bundleID, pid: pid)
            },
            appleScriptLookupFetcher: { bundleID in
                ActiveBrowserHostCache.fetchBrowserHostLookupViaAppleScript(for: bundleID)
            },
            registeredBrowserBundleIDs: [],
            registeredBrowserBundleIDsProvider: {
                LaunchServicesAppIndex.shared.registeredWebBrowserBundleIDs()
            }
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
        hostFetcher: HostFetcher? = nil,
        axHostFetcher: AXHostFetcher? = nil,
        appleScriptHostFetcher: HostFetcher? = nil,
        appleScriptLookupFetcher: LookupStateFetcher? = nil,
        registeredBrowserBundleIDs: Set<String> = [],
        registeredBrowserBundleIDsProvider: (@Sendable () -> Set<String>)? = nil
    ) -> ActiveBrowserHostCache {
        let resolvedAppleScriptFetcher: LookupStateFetcher
        if let appleScriptLookupFetcher = appleScriptLookupFetcher {
            resolvedAppleScriptFetcher = appleScriptLookupFetcher
        } else if let appleScriptHostFetcher = appleScriptHostFetcher {
            resolvedAppleScriptFetcher = { bundleID in
                if let host = appleScriptHostFetcher(bundleID), !host.isEmpty {
                    return .host(host)
                }
                return .unavailable
            }
        } else {
            resolvedAppleScriptFetcher = { _ in .unavailable }
        }

        return ActiveBrowserHostCache(
            workerQueue: workerQueue,
            titleChangeDebounceInterval: titleChangeDebounceInterval,
            trustProvider: trustProvider,
            frontmostAppProvider: frontmostAppProvider,
            axAttachHandler: axAttachHandler,
            axDetachHandler: axDetachHandler,
            hostFetcher: hostFetcher,
            axHostFetcher: axHostFetcher ?? { _, _ in nil },
            appleScriptLookupFetcher: resolvedAppleScriptFetcher,
            registeredBrowserBundleIDs: registeredBrowserBundleIDs,
            registeredBrowserBundleIDsProvider: registeredBrowserBundleIDsProvider
        )
    }

    private init(
        workerQueue: DispatchQueue,
        titleChangeDebounceInterval: TimeInterval,
        trustProvider: @escaping @Sendable () -> Bool,
        frontmostAppProvider: @escaping @Sendable () -> (bundleID: String?, pid: pid_t)?,
        axAttachHandler: (@Sendable (_ pid: pid_t, _ bundleID: String) -> Void)?,
        axDetachHandler: (@Sendable () -> Void)?,
        hostFetcher: HostFetcher?,
        axHostFetcher: @escaping AXHostFetcher,
        appleScriptLookupFetcher: @escaping LookupStateFetcher,
        registeredBrowserBundleIDs: Set<String>,
        registeredBrowserBundleIDsProvider: (@Sendable () -> Set<String>)?
    ) {
        self.workerQueue = workerQueue
        self.titleChangeDebounceInterval = max(0, titleChangeDebounceInterval)
        self.trustProvider = trustProvider
        self.frontmostAppProvider = frontmostAppProvider
        self.customHostFetcher = hostFetcher
        self.axHostFetcher = axHostFetcher
        self.appleScriptLookupFetcher = appleScriptLookupFetcher
        self.registeredBrowserBundleIDsProvider = registeredBrowserBundleIDsProvider
        if !registeredBrowserBundleIDs.isEmpty {
            self.state.registeredWebBrowserBundleIDs = Self.normalizeBundleIDs(registeredBrowserBundleIDs)
        }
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
        normalizedBuiltInSupportedBundleID(bundleID) != nil
    }

    /// Returns `true` when `bundleID` matches either a built-in supported browser or a web browser
    /// registered via `updateDiscoveredBrowserBundleIDs(_:)`.
    public func isSupportedBrowser(bundleID: String?) -> Bool {
        normalizedSupportedBundleID(bundleID) != nil
    }

    /// Registers dynamically discovered browser bundle identifiers (e.g. from `AppIconCache.installedWebBrowsers()`).
    public func updateDiscoveredBrowserBundleIDs<S: Sequence>(_ bundleIDs: S) where S.Element == String {
        let normalized = Self.normalizeBundleIDs(bundleIDs)
        lock.lock()
        state.discoveredBrowserBundleIDs = normalized
        lock.unlock()
    }

    /// Caches registered web browser bundle identifiers (e.g. from LaunchServices) so `cachedLookupState(for:)`
    /// can identify unsupported web browsers purely in memory without IPC.
    public func updateRegisteredWebBrowserBundleIDs<S: Sequence>(_ bundleIDs: S) where S.Element == String {
        let normalized = Self.normalizeBundleIDs(bundleIDs)
        lock.lock()
        state.registeredWebBrowserBundleIDs = normalized
        lock.unlock()
    }

    private static func normalizeBundleIDs<S: Sequence>(_ bundleIDs: S) -> Set<String> where S.Element == String {
        Set(
            bundleIDs.compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return trimmed.isEmpty ? nil : trimmed
            }
        )
    }

    private static func normalizedBuiltInSupportedBundleID(_ bundleID: String?) -> String? {
        guard let normalized = bundleID?.lowercased(),
            supportedBrowserBundleIDs.contains(normalized)
        else {
            return nil
        }
        return normalized
    }

    private func normalizedSupportedBundleID(_ bundleID: String?) -> String? {
        guard let normalized = bundleID?.lowercased(), !normalized.isEmpty else {
            return nil
        }
        if Self.supportedBrowserBundleIDs.contains(normalized) {
            return normalized
        }
        lock.lock()
        let isDiscovered = state.discoveredBrowserBundleIDs.contains(normalized)
        lock.unlock()
        return isDiscovered ? normalized : nil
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

        if let provider = registeredBrowserBundleIDsProvider {
            workerQueue.async { [weak self] in
                let registered = provider()
                self?.updateRegisteredWebBrowserBundleIDs(registered)
            }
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
            let normalized = normalizedSupportedBundleID(front.bundleID)
        else {
            return
        }
        lock.lock()
        if state.activeBundleID == normalized {
            state.activePID = front.pid
        }
        lock.unlock()
        scheduleAXAttach(for: front.pid, bundleID: normalized)
        requestRefresh(for: normalized)
    }

    /// Pure in-memory read of the cached active tab lookup state for `bundleID`.
    /// Never performs cross-process IPC and is safe to call from `CGEvent` tap callbacks.
    public func cachedLookupState(for bundleID: String?) -> BrowserHostLookupState {
        guard let normalized = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !normalized.isEmpty
        else {
            return .unavailable
        }

        lock.lock()
        defer { lock.unlock() }

        let isBuiltIn = Self.supportedBrowserBundleIDs.contains(normalized)
        let isDiscovered = state.discoveredBrowserBundleIDs.contains(normalized)
        if !isBuiltIn && !isDiscovered {
            if state.registeredWebBrowserBundleIDs.contains(normalized) {
                return .unsupportedBrowser(bundleID: normalized)
            }
            return .unavailable
        }

        guard state.activeBundleID == normalized else {
            return .unavailable
        }
        return state.cachedLookupState
    }

    /// Pure in-memory read of the cached active tab host for `bundleID`.
    /// Never performs cross-process IPC and is safe to call from `CGEvent` tap callbacks.
    public func cachedHost(for bundleID: String?) -> String? {
        cachedLookupState(for: bundleID).host
    }

    /// Clears a cached `.automationDenied` state (for example after returning from System Settings)
    /// and optionally triggers a fresh background lookup for the active browser.
    public func clearAutomationDeniedState(refreshIfActive: Bool = true) {
        let bundleToRefresh: String?
        lock.lock()
        if case .automationDenied = state.cachedLookupState {
            state.cachedLookupState = .unavailable
            bundleToRefresh = refreshIfActive ? state.activeBundleID : nil
        } else {
            bundleToRefresh = nil
        }
        lock.unlock()

        if let bundleID = bundleToRefresh {
            requestRefresh(for: bundleID)
        }
    }

    /// Returns the currently cached active browser bundle identifier (lowercased), if any.
    public var cachedBrowserBundleID: String? {
        lock.lock()
        defer { lock.unlock() }
        return state.activeBundleID
    }

    /// Returns the most recently detected active browser tab host, preserved across switches to
    /// non-browser apps (such as Keyloo) so `ScopePickerPopover` can offer a one-click active tab option.
    public var mostRecentBrowserHost: RecentBrowserHost? {
        lock.lock()
        defer { lock.unlock() }
        return state.lastDetectedHost
    }

    /// Convenience accessor for the normalized host string of `mostRecentBrowserHost`.
    public var mostRecentHost: String? {
        mostRecentBrowserHost?.host
    }

    /// Updates the active frontmost application. Immediately invalidates the cached host when
    /// switching to a non-browser app or to a different browser, cancels any pending debounced
    /// title-change refresh, and optionally schedules a background refresh for supported browsers.
    public func updateActiveApplication(
        bundleID: String?,
        pid: pid_t? = nil,
        refreshIfBrowser: Bool = true
    ) {
        let normalized = normalizedSupportedBundleID(bundleID)

        let shouldRefresh: Bool
        let cancelledTitleWorkItem: DispatchWorkItem?
        lock.lock()
        cancelledTitleWorkItem = state.pendingTitleRefreshWorkItem
        state.pendingTitleRefreshWorkItem = nil
        state.titleDebounceToken &+= 1
        if let normalized = normalized {
            if state.activeBundleID != normalized {
                state.activeBundleID = normalized
                state.activePID = pid
                state.cachedLookupState = .unavailable
                state.generation &+= 1
            } else if let pid = pid {
                state.activePID = pid
            }
            shouldRefresh = refreshIfBrowser
        } else {
            state.activeBundleID = nil
            state.activePID = nil
            state.cachedLookupState = .unavailable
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
    /// plus a single trailing lookup so rapid tab switches never pile up browser IPC.
    public func requestRefresh(
        for bundleID: String?,
        completion: ((String?) -> Void)? = nil
    ) {
        guard let normalized = normalizedSupportedBundleID(bundleID) else {
            completion?(nil)
            return
        }

        let shouldStartNow: Bool
        let generation: UInt64
        let pid: pid_t?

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
            pid = state.activeBundleID == normalized ? state.activePID : nil
        } else {
            bundleState.isInFlight = true
            bundleState.needsTrailingRefresh = false
            if let completion = completion {
                bundleState.inFlightCompletions.append(completion)
            }
            state.refreshStates[normalized] = bundleState
            shouldStartNow = true
            generation = state.generation
            pid = state.activeBundleID == normalized ? state.activePID : nil
        }
        lock.unlock()

        if shouldStartNow {
            dispatchFetch(for: normalized, pid: pid, generation: generation)
        }
    }

    private func dispatchFetch(for bundleID: String, pid: pid_t?, generation: UInt64) {
        workerQueue.async { [weak self] in
            guard let self = self else { return }
            let lookupState = self.resolveLookupState(for: bundleID, pid: pid)
            self.finishFetch(for: bundleID, generation: generation, lookupState: lookupState)
        }
    }

    private func resolveLookupState(for bundleID: String, pid: pid_t?) -> BrowserHostLookupState {
        if let customHostFetcher = customHostFetcher {
            if let host = customHostFetcher(bundleID), !host.isEmpty {
                return .host(host)
            }
            return .unavailable
        }
        if trustProvider(),
            let axHost = axHostFetcher(bundleID, pid),
            !axHost.isEmpty
        {
            return .host(axHost)
        }
        if Self.isScriptableBrowser(bundleID: bundleID) {
            return appleScriptLookupFetcher(bundleID)
        }
        if !Self.supportedBrowserBundleIDs.contains(bundleID) {
            return .unsupportedBrowser(bundleID: bundleID)
        }
        return .unavailable
    }

    private func finishFetch(for bundleID: String, generation: UInt64, lookupState: BrowserHostLookupState) {
        let completionsToCall: [(String?) -> Void]
        let nextGeneration: UInt64?
        let nextPID: pid_t?
        let host = lookupState.host

        lock.lock()
        if state.activeBundleID == bundleID && state.generation == generation {
            state.cachedLookupState = lookupState
            if let host = host {
                let normalized = ShortcutScope.normalizeHost(host)
                if !normalized.isEmpty {
                    state.lastDetectedHost = RecentBrowserHost(
                        host: normalized,
                        bundleID: bundleID,
                        updatedAt: Date()
                    )
                }
            }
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
            nextPID = state.activeBundleID == bundleID ? state.activePID : nil
        } else {
            bundleState.isInFlight = false
            bundleState.needsTrailingRefresh = false
            state.refreshStates.removeValue(forKey: bundleID)
            nextGeneration = nil
            nextPID = nil
        }
        lock.unlock()

        for completion in completionsToCall {
            completion(host)
        }

        if let nextGeneration = nextGeneration {
            dispatchFetch(for: bundleID, pid: nextPID, generation: nextGeneration)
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
        guard let normalized = normalizedSupportedBundleID(bundleID) else { return }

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

    // MARK: - Accessibility URL Extraction (Background Worker Only)

    /// Extracts a normalized web host from an Accessibility attribute value (`URL` or `String`).
    public static func extractHost(from rawValue: AnyObject?) -> String? {
        if let url = rawValue as? URL {
            return extractHost(from: url)
        }
        if let string = rawValue as? String {
            return extractHost(fromRawURLString: string)
        }
        return nil
    }

    /// Extracts a normalized web host from a `URL`, accepting only `http` and `https` schemes.
    public static func extractHost(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = url.host,
            isValidWebHost(host)
        else {
            return nil
        }
        return ShortcutScope.normalizeHost(host)
    }

    /// Parses a raw URL or scheme-less address bar string and returns its normalized web host.
    /// Rejects non-web schemes (`about:`, `chrome:`, `file:`, `javascript:`, etc.) and plain search queries.
    public static func extractHost(fromRawURLString raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        else {
            return nil
        }

        if trimmed.contains("://") {
            guard let components = URLComponents(string: trimmed),
                let scheme = components.scheme?.lowercased(),
                scheme == "http" || scheme == "https",
                let host = components.host,
                isValidWebHost(host)
            else {
                return nil
            }
            return ShortcutScope.normalizeHost(host)
        }

        let authorityEnd =
            trimmed.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? trimmed.endIndex
        let authority = trimmed[..<authorityEnd]
        if let colonIndex = authority.firstIndex(of: ":") {
            let afterColon = authority[authority.index(after: colonIndex)...]
            guard !afterColon.isEmpty, afterColon.allSatisfy(\.isASCII), afterColon.allSatisfy(\.isNumber) else {
                return nil
            }
        }

        guard let components = URLComponents(string: "https://" + trimmed),
            let host = components.host,
            isValidWebHost(host)
        else {
            return nil
        }
        return ShortcutScope.normalizeHost(host)
    }

    private static func isValidWebHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return false }
        if host == "localhost" {
            return true
        }
        if host.contains(":") {
            return true
        }
        let invalidChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/?#@\\"))
        guard host.rangeOfCharacter(from: invalidChars) == nil,
            host.contains("."),
            !host.hasPrefix("."),
            !host.hasSuffix("."),
            !host.contains("..")
        else {
            return false
        }
        let labels = host.split(separator: ".")
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else {
            return false
        }
        let allNumericLabels = labels.allSatisfy { label in
            label.allSatisfy(\.isASCII) && label.allSatisfy(\.isNumber)
        }
        if allNumericLabels {
            return labels.count == 4
        }
        guard let tld = labels.last, tld.count >= 2 else {
            return false
        }
        return true
    }

    internal static func extractHostFromWindow<Provider: AXAttributeProvider>(
        _ window: Provider.Element,
        provider: Provider,
        maxDepth: Int = 10,
        maxNodes: Int = 250
    ) -> String? {
        let initialChildren: [Provider.Element]?
        if let batchedWindow = provider.copyMultipleAttributes(
            window,
            [kAXDocumentAttribute, kAXChildrenAttribute]
        ) {
            if let documentHost = extractHost(from: batchedWindow[kAXDocumentAttribute]) {
                return documentHost
            }
            initialChildren = AXElementInspector.elementArrayValue(
                for: kAXChildrenAttribute,
                in: batchedWindow,
                provider: provider
            )
        } else {
            if let documentHost = extractHost(from: provider.copyAttribute(window, kAXDocumentAttribute)) {
                return documentHost
            }
            initialChildren = provider.copyElementArray(window, kAXChildrenAttribute)
        }

        var queue: [(element: Provider.Element, depth: Int)] = []
        if let initialChildren {
            queue.reserveCapacity(min(initialChildren.count * 2, maxNodes))
            for child in initialChildren {
                queue.append((element: child, depth: 1))
            }
        }

        var head = 0
        var visited = 0
        var addressBarHost: String?
        var fallbackTextFieldHost: String?

        while head < queue.count && visited < maxNodes {
            let current = queue[head]
            head += 1
            visited += 1

            let requestAttributes =
                current.depth < maxDepth
                ? [kAXRoleAttribute, kAXURLAttribute, kAXValueAttribute, kAXChildrenAttribute]
                : [kAXRoleAttribute, kAXURLAttribute, kAXValueAttribute]

            if let batched = provider.copyMultipleAttributes(current.element, requestAttributes) {
                let role = AXElementInspector.stringValue(for: kAXRoleAttribute, in: batched)

                if role == "AXWebArea" {
                    if let webAreaHost = extractHost(from: batched[kAXURLAttribute]) {
                        return webAreaHost
                    }
                    continue
                }

                if role == "AXTextField" || role == "AXComboBox" {
                    if let host = extractHost(from: batched[kAXValueAttribute]) {
                        if isAddressBarElement(current.element, provider: provider) {
                            if addressBarHost == nil {
                                addressBarHost = host
                            }
                        } else if fallbackTextFieldHost == nil {
                            fallbackTextFieldHost = host
                        }
                    }
                    continue
                }

                if let role = role, skippedAXTraversalRoles.contains(role) {
                    continue
                }

                if current.depth < maxDepth,
                    let children = AXElementInspector.elementArrayValue(
                        for: kAXChildrenAttribute,
                        in: batched,
                        provider: provider
                    )
                {
                    for child in children {
                        queue.append((element: child, depth: current.depth + 1))
                    }
                }
                continue
            }

            let role = provider.copyAttribute(current.element, kAXRoleAttribute) as? String

            if role == "AXWebArea" {
                if let webAreaHost = extractHost(from: provider.copyAttribute(current.element, kAXURLAttribute)) {
                    return webAreaHost
                }
                continue
            }

            if role == "AXTextField" || role == "AXComboBox" {
                let rawValue = provider.copyAttribute(current.element, kAXValueAttribute)
                if let host = extractHost(from: rawValue) {
                    if isAddressBarElement(current.element, provider: provider) {
                        if addressBarHost == nil {
                            addressBarHost = host
                        }
                    } else if fallbackTextFieldHost == nil {
                        fallbackTextFieldHost = host
                    }
                }
                continue
            }

            if let role = role, skippedAXTraversalRoles.contains(role) {
                continue
            }

            if current.depth < maxDepth,
                let children = provider.copyElementArray(current.element, kAXChildrenAttribute)
            {
                for child in children {
                    queue.append((element: child, depth: current.depth + 1))
                }
            }
        }

        return addressBarHost ?? fallbackTextFieldHost
    }

    internal static func isAddressBarElement<Provider: AXAttributeProvider>(
        _ element: Provider.Element,
        provider: Provider
    ) -> Bool {
        let attributes = [
            kAXIdentifierAttribute,
            kAXDescriptionAttribute,
            kAXTitleAttribute,
            kAXPlaceholderValueAttribute
        ]
        let fetched = AXElementInspector.fetchAttributes(attributes, from: element, provider: provider)
        for attribute in attributes {
            guard let text = AXElementInspector.stringValue(for: attribute, in: fetched)?.lowercased(),
                !text.isEmpty
            else {
                continue
            }
            for keyword in addressBarKeywords where text.contains(keyword) {
                return true
            }
        }
        return false
    }

    /// Reads the active tab host from the browser's focused window via macOS Accessibility.
    /// Intended for background worker execution only — never call on `@MainActor` or an event tap.
    public static func fetchBrowserHostViaAccessibility(
        for bundleID: String?,
        pid: pid_t? = nil
    ) -> String? {
        guard AXIsProcessTrusted() else {
            return nil
        }

        let resolvedPID: pid_t?
        if let pid = pid, pid > 0 {
            resolvedPID = pid
        } else if let bundleID = bundleID, !bundleID.isEmpty {
            resolvedPID = resolveRunningBrowserPID(for: bundleID)
        } else {
            resolvedPID = nil
        }

        guard let targetPID = resolvedPID,
            let window = AXElementInspector.frontWindowElement(pid: targetPID)
        else {
            return nil
        }

        return extractHostFromWindow(window, provider: SystemAXAttributeProvider())
    }

    private static func resolveRunningBrowserPID(for bundleID: String) -> pid_t? {
        let exactMatches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if let active = exactMatches.first(where: { $0.isActive }) ?? exactMatches.first {
            return active.processIdentifier
        }
        let lower = bundleID.lowercased()
        let fallback = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier?.lowercased() == lower
        }
        return fallback?.processIdentifier
    }

    // MARK: - AppleScript Host Lookup (Secondary Fallback, Background Worker Only)

    /// Returns `true` when `bundleID` supports AppleScript active-tab URL queries as a secondary fallback.
    /// Gecko browsers (Firefox, Zen) are intentionally excluded to avoid Automation permission prompts.
    public static func isScriptableBrowser(bundleID: String?) -> Bool {
        guard let normalized = bundleID?.lowercased() else {
            return false
        }
        return scriptSource(for: normalized) != nil
    }

    private static func scriptSource(for normalizedBundleID: String) -> String? {
        switch normalizedBundleID {
        case "com.apple.safari":
            return "tell application \"Safari\" to get URL of current tab of front window"
        case "com.apple.safaritechnologypreview":
            return "tell application \"Safari Technology Preview\" to get URL of current tab of front window"
        case "com.kagi.kagimacos":
            return "tell application \"Orion\" to get URL of current tab of front window"
        case "com.google.chrome":
            return "tell application \"Google Chrome\" to get URL of active tab of front window"
        case "com.google.chrome.canary":
            return "tell application \"Google Chrome Canary\" to get URL of active tab of front window"
        case "com.google.chrome.beta":
            return "tell application \"Google Chrome Beta\" to get URL of active tab of front window"
        case "com.google.chrome.dev":
            return "tell application \"Google Chrome Dev\" to get URL of active tab of front window"
        case "company.thebrowser.browser":
            return "tell application \"Arc\" to get URL of active tab of front window"
        case "com.brave.browser":
            return "tell application \"Brave Browser\" to get URL of active tab of front window"
        case "com.brave.browser.beta":
            return "tell application \"Brave Browser Beta\" to get URL of active tab of front window"
        case "com.brave.browser.nightly":
            return "tell application \"Brave Browser Nightly\" to get URL of active tab of front window"
        case "com.microsoft.edgemac":
            return "tell application \"Microsoft Edge\" to get URL of active tab of front window"
        case "com.microsoft.edgemac.beta":
            return "tell application \"Microsoft Edge Beta\" to get URL of active tab of front window"
        case "com.microsoft.edgemac.dev":
            return "tell application \"Microsoft Edge Dev\" to get URL of active tab of front window"
        case "com.microsoft.edgemac.canary":
            return "tell application \"Microsoft Edge Canary\" to get URL of active tab of front window"
        case "com.vivaldi.vivaldi":
            return "tell application \"Vivaldi\" to get URL of active tab of front window"
        default:
            return nil
        }
    }

    internal static func lookupState(
        forAppleScriptError errorInfo: NSDictionary?,
        bundleID: String
    ) -> BrowserHostLookupState {
        guard let errorNumber = (errorInfo?[NSAppleScript.errorNumber] as? NSNumber)?.intValue else {
            return .unavailable
        }
        if errorNumber == automationDeniedErrorNumber {
            return .automationDenied(bundleID: bundleID.lowercased())
        }
        return .unavailable
    }

    /// Secondary AppleScript active-tab lookup for scriptable macOS browsers returning a typed lookup state.
    /// Compiles and caches each browser's `NSAppleScript` instance per bundle identifier.
    /// Intended for background worker execution only — never call on `@MainActor` or an event tap.
    public static func fetchBrowserHostLookupViaAppleScript(for bundleID: String?) -> BrowserHostLookupState {
        guard let normalized = bundleID?.lowercased(),
            let source = scriptSource(for: normalized)
        else {
            return .unavailable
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

        return cachedScript.executeForLookupState(bundleID: normalized)
    }
}
