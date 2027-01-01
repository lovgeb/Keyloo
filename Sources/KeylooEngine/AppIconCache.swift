import AppKit
import Combine
import Foundation

/// Metadata for a running regular macOS application shown in app pickers.
public struct RunningAppInfo: Equatable, Hashable, Sendable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Cache state for a given application bundle identifier.
public enum AppIconCacheState: Equatable, Sendable {
    case uncached
    case loading
    case loaded
    case missing
}

private struct UncheckedSendableImage: @unchecked Sendable {
    let image: NSImage
}

private final class WorkspaceObserverBag: @unchecked Sendable {
    private let notificationCenter: NotificationCenter
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
    }

    func add(_ token: NSObjectProtocol) {
        lock.lock()
        tokens.append(token)
        lock.unlock()
    }

    deinit {
        lock.lock()
        let currentTokens = tokens
        tokens.removeAll()
        lock.unlock()
        for token in currentTokens {
            notificationCenter.removeObserver(token)
        }
    }
}

/// Caches macOS application icons asynchronously (including negative-cache entries for
/// uninstalled bundle IDs) and maintains an event-driven list of running regular applications
/// so SwiftUI view rendering never performs synchronous `NSWorkspace` / LaunchServices IPC.
@MainActor
public final class AppIconCache: ObservableObject {
    public typealias IconLoader = @Sendable (_ bundleID: String) -> NSImage?
    public typealias RunningAppsProvider = @MainActor () -> [RunningAppInfo]
    public typealias WebBrowsersProvider = @Sendable () -> [(bundleID: String, name: String)]

    /// Optional notification `userInfo` key carrying a launched bundle identifier as a `String`
    /// (used in unit tests where `NSRunningApplication` instances cannot be constructed directly).
    public nonisolated static let launchedBundleIDUserInfoKey = "KeylooLaunchedBundleID"

    public static let shared = AppIconCache()

    private enum IconCacheEntry {
        case loading(token: UInt64)
        case loaded(NSImage)
        case missing
    }

    /// Monotonically incremented whenever a cached icon becomes available or a negative cache
    /// entry is invalidated, notifying observing SwiftUI views to re-read `icon(forBundleID:)`.
    @Published public private(set) var iconCacheRevision: UInt64 = 0

    /// Sorted, deduplicated list of currently running regular applications, refreshed only when
    /// `NSWorkspace.didLaunchApplicationNotification` or
    /// `NSWorkspace.didTerminateApplicationNotification` fires.
    @Published public private(set) var runningApps: [RunningAppInfo] = []

    /// Cached, deduplicated, case-insensitively sorted list of installed web browsers loaded
    /// asynchronously on `workerQueue`.
    @Published public private(set) var webBrowsers: [(bundleID: String, name: String)] = []

    /// `true` once the initial asynchronous load of installed web browsers has completed.
    @Published public private(set) var hasLoadedWebBrowsers: Bool = false

    public let fallbackIcon: NSImage

    private var entries: [String: IconCacheEntry] = [:]
    private var nextLoadToken: UInt64 = 1
    private var isLoadingWebBrowsers = false
    private var needsWebBrowsersRefresh = false
    private let iconLoader: IconLoader
    private let runningAppsProvider: RunningAppsProvider
    private let webBrowsersProvider: WebBrowsersProvider
    private let workerQueue: DispatchQueue
    private let pendingLoadGroup = DispatchGroup()
    private let pendingWebBrowserLoadGroup = DispatchGroup()
    private let observerBag: WorkspaceObserverBag

    public init(
        iconLoader: @escaping IconLoader = { AppIconCache.defaultIconLoader(bundleID: $0) },
        runningAppsProvider: @escaping RunningAppsProvider = { AppIconCache.defaultRunningApps() },
        webBrowsersProvider: @escaping WebBrowsersProvider = { AppIconCache.defaultInstalledWebBrowsers() },
        notificationCenter: NotificationCenter? = nil,
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.app-icon-cache",
            qos: .userInitiated,
            attributes: .concurrent
        )
    ) {
        let icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: "App") ?? NSImage()
        icon.isTemplate = true
        self.fallbackIcon = icon
        self.iconLoader = iconLoader
        self.runningAppsProvider = runningAppsProvider
        self.webBrowsersProvider = webBrowsersProvider
        self.workerQueue = workerQueue

        let center = notificationCenter ?? NSWorkspace.shared.notificationCenter
        self.observerBag = WorkspaceObserverBag(notificationCenter: center)

        self.runningApps = Self.normalizeRunningApps(runningAppsProvider())

        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let launchedBundleID =
                (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                ?? (note.userInfo?[AppIconCache.launchedBundleIDUserInfoKey] as? String)
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleApplicationDidLaunch(bundleID: launchedBundleID)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleApplicationDidLaunch(bundleID: launchedBundleID)
                }
            }
        }
        observerBag.add(launchToken)

        let terminateToken = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.refreshRunningApps()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.refreshRunningApps()
                }
            }
        }
        observerBag.add(terminateToken)
    }

    /// Returns a cached application icon immediately without performing synchronous workspace IPC.
    /// On a cache miss, returns `fallbackIcon` and schedules a single coalesced background lookup.
    public func icon(forBundleID bundleID: String?) -> NSImage {
        guard let bundleID = bundleID, !bundleID.isEmpty else {
            return fallbackIcon
        }
        if let entry = entries[bundleID] {
            switch entry {
            case .loaded(let image):
                return image
            case .loading, .missing:
                return fallbackIcon
            }
        }
        startIconLoad(for: bundleID)
        return fallbackIcon
    }

    /// Returns the cached, sorted, deduplicated list of running regular applications with zero
    /// workspace queries during SwiftUI rendering.
    public func installedApps() -> [RunningAppInfo] {
        runningApps
    }

    /// Returns the current cache state for `bundleID` without triggering a load.
    public func cacheState(forBundleID bundleID: String) -> AppIconCacheState {
        guard let entry = entries[bundleID] else {
            return .uncached
        }
        switch entry {
        case .loading:
            return .loading
        case .loaded:
            return .loaded
        case .missing:
            return .missing
        }
    }

    /// Suspends until all currently in-flight background icon loads have completed on `@MainActor`.
    public func waitForPendingIconLoads() async {
        await withCheckedContinuation { continuation in
            pendingLoadGroup.notify(queue: .main) {
                continuation.resume()
            }
        }
    }

    /// Suspends until all currently in-flight background web browser loads have completed on `@MainActor`.
    public func waitForPendingWebBrowserLoads() async {
        await withCheckedContinuation { continuation in
            pendingWebBrowserLoadGroup.notify(queue: .main) {
                continuation.resume()
            }
        }
    }

    /// Returns the cached list of installed web browsers immediately with zero main-thread I/O.
    /// On the first call, kicks off a single coalesced background load on `workerQueue`.
    public func installedWebBrowsers() -> [(bundleID: String, name: String)] {
        if !hasLoadedWebBrowsers && !isLoadingWebBrowsers {
            startWebBrowsersLoad()
        }
        return webBrowsers
    }

    // MARK: - Background Icon Loading

    private func startIconLoad(for bundleID: String) {
        let token = nextLoadToken
        nextLoadToken &+= 1
        entries[bundleID] = .loading(token: token)

        let loader = iconLoader
        let group = pendingLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let loaded = loader(bundleID).map(UncheckedSendableImage.init)
            Task { @MainActor [weak self] in
                self?.completeIconLoad(
                    for: bundleID,
                    token: token,
                    loadedImage: loaded?.image
                )
                group.leave()
            }
        }
    }

    private func completeIconLoad(for bundleID: String, token: UInt64, loadedImage: NSImage?) {
        guard case .loading(let currentToken) = entries[bundleID], currentToken == token else {
            return
        }
        if let image = loadedImage {
            entries[bundleID] = .loaded(image)
            iconCacheRevision &+= 1
        } else {
            entries[bundleID] = .missing
        }
    }

    // MARK: - Background Web Browser Loading

    private func startWebBrowsersLoad() {
        isLoadingWebBrowsers = true

        let provider = webBrowsersProvider
        let group = pendingWebBrowserLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let loaded = AppIconCache.normalizeWebBrowsers(provider())
            Task { @MainActor [weak self] in
                self?.completeWebBrowsersLoad(loaded)
                group.leave()
            }
        }
    }

    private func completeWebBrowsersLoad(_ updated: [(bundleID: String, name: String)]) {
        if !Self.webBrowsersEqual(webBrowsers, updated) {
            webBrowsers = updated
        }
        if !hasLoadedWebBrowsers {
            hasLoadedWebBrowsers = true
        }
        isLoadingWebBrowsers = false

        if needsWebBrowsersRefresh {
            needsWebBrowsersRefresh = false
            startWebBrowsersLoad()
        }
    }

    private func refreshWebBrowsersIfNeeded() {
        if isLoadingWebBrowsers {
            needsWebBrowsersRefresh = true
        } else if hasLoadedWebBrowsers {
            startWebBrowsersLoad()
        }
    }

    // MARK: - Workspace Notifications

    private func handleApplicationDidLaunch(bundleID: String?) {
        refreshRunningApps()
        refreshWebBrowsersIfNeeded()

        guard let bundleID = bundleID, !bundleID.isEmpty else { return }
        var invalidated = false
        let matchingKeys = entries.keys.filter {
            $0.caseInsensitiveCompare(bundleID) == .orderedSame
        }
        for key in matchingKeys {
            guard let entry = entries[key] else { continue }
            switch entry {
            case .missing, .loading:
                entries.removeValue(forKey: key)
                invalidated = true
            case .loaded:
                break
            }
        }
        if invalidated {
            iconCacheRevision &+= 1
        }
    }

    private func refreshRunningApps() {
        let updated = Self.normalizeRunningApps(runningAppsProvider())
        if runningApps != updated {
            runningApps = updated
        }
    }

    // MARK: - Default Workspace Providers

    public nonisolated static func defaultIconLoader(bundleID: String) -> NSImage? {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let img = NSWorkspace.shared.icon(forFile: appURL.path)
        img.size = NSSize(width: 32, height: 32)
        return img
    }

    public static func defaultRunningApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier,
                  let name = app.localizedName,
                  app.activationPolicy == .regular else { return nil }
            return RunningAppInfo(bundleID: id, name: name)
        }
    }

    public nonisolated static func defaultInstalledWebBrowsers() -> [(bundleID: String, name: String)] {
        guard let probeURL = URL(string: "https://example.com") else { return [] }
        let urls = NSWorkspace.shared.urlsForApplications(toOpen: probeURL)
        var seen = Set<String>()
        var browsers: [(bundleID: String, name: String)] = []
        browsers.reserveCapacity(urls.count)
        for url in urls {
            guard let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier,
                  !bundleID.isEmpty,
                  seen.insert(bundleID.lowercased()).inserted else {
                continue
            }
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? FileManager.default.displayName(atPath: url.path)
            browsers.append((bundleID: bundleID, name: displayName))
        }
        return browsers.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func normalizeWebBrowsers(
        _ browsers: [(bundleID: String, name: String)]
    ) -> [(bundleID: String, name: String)] {
        var seen = Set<String>()
        var unique: [(bundleID: String, name: String)] = []
        unique.reserveCapacity(browsers.count)
        for item in browsers where !item.bundleID.isEmpty && seen.insert(item.bundleID.lowercased()).inserted {
            unique.append(item)
        }
        return unique.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func webBrowsersEqual(
        _ lhs: [(bundleID: String, name: String)],
        _ rhs: [(bundleID: String, name: String)]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy {
            $0.bundleID == $1.bundleID && $0.name == $1.name
        }
    }

    private static func normalizeRunningApps(_ apps: [RunningAppInfo]) -> [RunningAppInfo] {
        var seen = Set<String>()
        var unique: [RunningAppInfo] = []
        unique.reserveCapacity(apps.count)
        for item in apps where !item.bundleID.isEmpty && seen.insert(item.bundleID).inserted {
            unique.append(item)
        }
        return unique.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order == .orderedSame {
                return $0.bundleID.localizedCaseInsensitiveCompare($1.bundleID) == .orderedAscending
            }
            return order == .orderedAscending
        }
    }
}
