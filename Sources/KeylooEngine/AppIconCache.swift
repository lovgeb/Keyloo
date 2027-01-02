import AppKit
import Combine
import Foundation
import KeylooCore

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

/// Caches macOS application icons asynchronously (including negative-cache entries for
/// uninstalled bundle IDs) with per-bundle-identifier subscriptions, and caches installed
/// web browsers asynchronously so SwiftUI view rendering never performs synchronous
/// `NSWorkspace` / LaunchServices IPC.
@MainActor
public final class AppIconCache: ObservableObject {
    public typealias IconLoader = @Sendable (_ bundleID: String) -> NSImage?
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

    private struct IconSubscriber {
        let id: UUID
        let bundleID: String
        let continuation: AsyncStream<NSImage>.Continuation
    }

    /// Monotonically incremented whenever a cached icon becomes available or a negative cache
    /// entry is invalidated. Intentionally not `@Published` so icon loads do not broadcast
    /// `objectWillChange` across unrelated SwiftUI views; views subscribe per bundle ID via
    /// `iconUpdates(forBundleID:)`.
    public private(set) var iconCacheRevision: UInt64 = 0

    /// Cached, deduplicated, case-insensitively sorted list of installed web browsers loaded
    /// asynchronously on `workerQueue`.
    @Published public private(set) var webBrowsers: [(bundleID: String, name: String)] = []

    /// `true` once the initial asynchronous load of installed web browsers has completed.
    @Published public private(set) var hasLoadedWebBrowsers: Bool = false

    public let fallbackIcon: NSImage

    private var entries: [String: IconCacheEntry] = [:]
    private var subscribers: [String: [UUID: IconSubscriber]] = [:]
    private var nextLoadToken: UInt64 = 1
    private var isLoadingWebBrowsers = false
    private var needsWebBrowsersRefresh = false
    private var knownNonBrowserBundleIDs: Set<String> = []
    private var pendingLaunchedBundleIDs: Set<String> = []
    private let iconLoader: IconLoader
    private let webBrowsersProvider: WebBrowsersProvider
    private let launchServicesIndex: LaunchServicesAppIndex
    private let usesCustomWebBrowsersProvider: Bool
    private let workerQueue: DispatchQueue
    private let pendingLoadGroup = DispatchGroup()
    private let pendingWebBrowserLoadGroup = DispatchGroup()
    private let observerBag: WorkspaceObserverBag

    public init(
        iconLoader: @escaping IconLoader = { AppIconCache.defaultIconLoader(bundleID: $0) },
        webBrowsersProvider: WebBrowsersProvider? = nil,
        notificationCenter: NotificationCenter? = nil,
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.app-icon-cache",
            qos: .userInitiated,
            attributes: .concurrent
        ),
        launchServicesIndex: LaunchServicesAppIndex = .shared
    ) {
        let icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: "App") ?? NSImage()
        icon.isTemplate = true
        self.fallbackIcon = icon
        self.iconLoader = iconLoader
        self.launchServicesIndex = launchServicesIndex
        if let customProvider = webBrowsersProvider {
            self.usesCustomWebBrowsersProvider = true
            self.webBrowsersProvider = customProvider
        } else {
            self.usesCustomWebBrowsersProvider = false
            self.webBrowsersProvider = {
                launchServicesIndex.registeredWebBrowsers().map { (bundleID: $0.bundleID, name: $0.name) }
            }
        }
        self.workerQueue = workerQueue

        let center = notificationCenter ?? NSWorkspace.shared.notificationCenter
        self.observerBag = WorkspaceObserverBag(notificationCenter: center)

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
    }

    /// Returns a cached application icon immediately if already loaded, or `nil` without
    /// triggering a background lookup or performing synchronous workspace IPC.
    public func cachedIcon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID = bundleID, !bundleID.isEmpty else {
            return nil
        }
        let normalizedKey = Self.normalizedBundleKey(bundleID)
        if case .loaded(let image) = entries[normalizedKey] {
            return image
        }
        return nil
    }

    /// Returns a cached application icon immediately without performing synchronous workspace IPC.
    /// On a cache miss, returns `fallbackIcon` and schedules a single coalesced background lookup.
    public func icon(forBundleID bundleID: String?) -> NSImage {
        guard let bundleID = bundleID, !bundleID.isEmpty else {
            return fallbackIcon
        }
        let normalizedKey = Self.normalizedBundleKey(bundleID)
        if let entry = entries[normalizedKey] {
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

    /// Returns a per-bundle-identifier stream of resolved icons.
    /// - Yields immediately and finishes for nil/empty bundle IDs (`fallbackIcon`) or already-loaded icons.
    /// - On an uncached miss, registers a scoped subscriber for `bundleID` and schedules one coalesced
    ///   background lookup.
    /// - On a negative cache hit (`.missing`), stays subscribed without re-querying until
    ///   `NSWorkspace.didLaunchApplicationNotification` invalidates that bundle ID and loads the real icon.
    public func iconUpdates(forBundleID bundleID: String?) -> AsyncStream<NSImage> {
        guard let bundleID = bundleID, !bundleID.isEmpty else {
            let fallback = fallbackIcon
            return AsyncStream { continuation in
                continuation.yield(fallback)
                continuation.finish()
            }
        }

        let normalizedKey = Self.normalizedBundleKey(bundleID)
        if case .loaded(let image) = entries[normalizedKey] {
            return AsyncStream { continuation in
                continuation.yield(image)
                continuation.finish()
            }
        }

        return AsyncStream { continuation in
            let subscriberID = UUID()
            let subscriber = IconSubscriber(
                id: subscriberID,
                bundleID: bundleID,
                continuation: continuation
            )
            subscribers[normalizedKey, default: [:]][subscriberID] = subscriber

            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.removeSubscriber(id: subscriberID, normalizedKey: normalizedKey)
                }
            }

            if entries[normalizedKey] == nil {
                startIconLoad(for: bundleID)
            }
        }
    }

    /// Returns the current cache state for `bundleID` without triggering a load.
    public func cacheState(forBundleID bundleID: String) -> AppIconCacheState {
        let normalizedKey = Self.normalizedBundleKey(bundleID)
        guard let entry = entries[normalizedKey] else {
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

    /// Resolves a browser bundle identifier to a friendly display name using the cached
    /// `installedWebBrowsers()` list without performing synchronous workspace IPC.
    public func browserDisplayName(forBundleID bundleID: String?) -> String? {
        BrowserDisplayNameResolver.resolve(bundleID: bundleID, in: installedWebBrowsers())
    }

    // MARK: - Background Icon Loading

    private func startIconLoad(for bundleID: String) {
        let normalizedKey = Self.normalizedBundleKey(bundleID)
        let token = nextLoadToken
        nextLoadToken &+= 1
        entries[normalizedKey] = .loading(token: token)

        let loader = iconLoader
        let group = pendingLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let loaded = loader(bundleID).map(UncheckedSendableImage.init)
            Task { @MainActor [weak self] in
                self?.completeIconLoad(
                    forNormalizedKey: normalizedKey,
                    token: token,
                    loadedImage: loaded?.image
                )
                group.leave()
            }
        }
    }

    private func completeIconLoad(forNormalizedKey normalizedKey: String, token: UInt64, loadedImage: NSImage?) {
        guard case .loading(let currentToken) = entries[normalizedKey], currentToken == token else {
            return
        }
        if let image = loadedImage {
            entries[normalizedKey] = .loaded(image)
            iconCacheRevision &+= 1
            notifySubscribers(forNormalizedKey: normalizedKey, image: image)
        } else {
            entries[normalizedKey] = .missing
        }
    }

    private func notifySubscribers(forNormalizedKey normalizedKey: String, image: NSImage) {
        guard let activeSubscribers = subscribers.removeValue(forKey: normalizedKey) else {
            return
        }
        for subscriber in activeSubscribers.values {
            subscriber.continuation.yield(image)
            subscriber.continuation.finish()
        }
    }

    private func removeSubscriber(id: UUID, normalizedKey: String) {
        guard var bucket = subscribers[normalizedKey] else { return }
        bucket.removeValue(forKey: id)
        if bucket.isEmpty {
            subscribers.removeValue(forKey: normalizedKey)
        } else {
            subscribers[normalizedKey] = bucket
        }
    }

    // MARK: - Background Web Browser Loading

    private func startWebBrowsersLoad(forceRefresh: Bool = false) {
        isLoadingWebBrowsers = true

        let provider = webBrowsersProvider
        let index = launchServicesIndex
        let usesCustom = usesCustomWebBrowsersProvider
        let group = pendingWebBrowserLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let raw: [(bundleID: String, name: String)]
            if !usesCustom && forceRefresh {
                raw = index.registeredWebBrowsers(forceRefresh: true).map {
                    (bundleID: $0.bundleID, name: $0.name)
                }
            } else {
                raw = provider()
            }
            let loaded = AppIconCache.normalizeWebBrowsers(raw)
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
        let updatedKeys = Set(updated.map { Self.normalizedBundleKey($0.bundleID) })
        knownNonBrowserBundleIDs.subtract(updatedKeys)
        if !needsWebBrowsersRefresh {
            for pending in pendingLaunchedBundleIDs where !updatedKeys.contains(pending) {
                knownNonBrowserBundleIDs.insert(pending)
            }
            pendingLaunchedBundleIDs.removeAll()
        }
        isLoadingWebBrowsers = false

        if needsWebBrowsersRefresh {
            needsWebBrowsersRefresh = false
            startWebBrowsersLoad(forceRefresh: true)
        }
    }

    private func refreshWebBrowsersIfNeeded(forceRefresh: Bool = true) {
        if isLoadingWebBrowsers {
            needsWebBrowsersRefresh = true
        } else if hasLoadedWebBrowsers {
            startWebBrowsersLoad(forceRefresh: forceRefresh)
        }
    }

    private func evaluateWebBrowserRefreshOnAppLaunch(bundleID: String?) {
        guard hasLoadedWebBrowsers || isLoadingWebBrowsers else { return }

        let normalizedKey = bundleID.flatMap { id -> String? in
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : Self.normalizedBundleKey(trimmed)
        }

        if let normalizedKey {
            let isKnownBrowser = webBrowsers.contains {
                Self.normalizedBundleKey($0.bundleID) == normalizedKey
            }
            if isKnownBrowser || knownNonBrowserBundleIDs.contains(normalizedKey) {
                return
            }
        }

        if usesCustomWebBrowsersProvider {
            if let normalizedKey {
                pendingLaunchedBundleIDs.insert(normalizedKey)
            }
            refreshWebBrowsersIfNeeded(forceRefresh: true)
            return
        }

        if isLoadingWebBrowsers {
            if let normalizedKey {
                pendingLaunchedBundleIDs.insert(normalizedKey)
            }
            needsWebBrowsersRefresh = true
            return
        }

        let index = launchServicesIndex
        let group = pendingWebBrowserLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let shouldRefresh = index.shouldRefreshBrowsersForAppLaunch(bundleID: bundleID)
            let updated: [(bundleID: String, name: String)]?
            if shouldRefresh {
                let raw = index.registeredWebBrowsers(forceRefresh: true).map {
                    (bundleID: $0.bundleID, name: $0.name)
                }
                updated = AppIconCache.normalizeWebBrowsers(raw)
            } else {
                updated = nil
            }
            Task { @MainActor [weak self] in
                guard let self = self else {
                    group.leave()
                    return
                }
                if let updated {
                    if let normalizedKey {
                        self.pendingLaunchedBundleIDs.insert(normalizedKey)
                    }
                    self.completeWebBrowsersLoad(updated)
                } else if let normalizedKey {
                    self.knownNonBrowserBundleIDs.insert(normalizedKey)
                }
                group.leave()
            }
        }
    }

    // MARK: - Workspace Notifications

    private func handleApplicationDidLaunch(bundleID: String?) {
        launchServicesIndex.invalidateNegativeAppURLCache(forBundleIdentifier: bundleID)
        evaluateWebBrowserRefreshOnAppLaunch(bundleID: bundleID)

        guard let bundleID = bundleID, !bundleID.isEmpty else { return }
        let normalizedKey = Self.normalizedBundleKey(bundleID)
        var invalidated = false
        if let entry = entries[normalizedKey] {
            switch entry {
            case .missing, .loading:
                entries.removeValue(forKey: normalizedKey)
                invalidated = true
            case .loaded:
                break
            }
        }
        if invalidated {
            iconCacheRevision &+= 1
            if let activeSubscribers = subscribers[normalizedKey],
                let targetBundleID = activeSubscribers.values.first?.bundleID
            {
                startIconLoad(for: targetBundleID)
            }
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

    public nonisolated static func defaultInstalledApps(
        in directories: [URL] = RunningAppsStore.defaultApplicationDirectories
    ) -> [RunningAppInfo] {
        RunningAppsStore.defaultDiskInstalledApps(in: directories)
    }

    public nonisolated static func defaultInstalledWebBrowsers() -> [(bundleID: String, name: String)] {
        Self.normalizeWebBrowsers(Self.rawInstalledWebBrowsers())
    }

    nonisolated static func rawInstalledWebBrowsers() -> [(bundleID: String, name: String)] {
        LaunchServicesAppIndex.shared.registeredWebBrowsers().map {
            (bundleID: $0.bundleID, name: $0.name)
        }
    }

    nonisolated static func rawInstalledWebBrowsers(from urls: [URL]) -> [(bundleID: String, name: String)] {
        urls.compactMap { url in
            guard let info = RunningAppsStore.appInfo(fromAppBundleURL: url) else {
                return nil
            }
            return (bundleID: info.bundleID, name: info.name)
        }
    }

    private nonisolated static func normalizedBundleKey(_ bundleID: String) -> String {
        bundleID.lowercased()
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
}
