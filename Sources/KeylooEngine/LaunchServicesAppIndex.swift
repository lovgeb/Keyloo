import AppKit
import Foundation

/// Metadata for a registered HTTPS web browser discovered via LaunchServices.
public struct RegisteredWebBrowser: Equatable, Hashable, Sendable {
    public let bundleID: String
    public let name: String
    public let appURL: URL

    public init(bundleID: String, name: String, appURL: URL) {
        self.bundleID = bundleID
        self.name = name
        self.appURL = appURL.standardizedFileURL
    }
}

/// Thread-safe, `Sendable` shared index caching registered HTTPS web browsers and resolved
/// application bundle URLs from LaunchServices so playback, bundle imports, and background
/// app monitoring avoid redundant XPC queries and repeated `Info.plist` disk reads.
public final class LaunchServicesAppIndex: @unchecked Sendable {
    public typealias BrowserURLsProvider = @Sendable () -> [URL]
    public typealias AppInfoLoader = @Sendable (_ url: URL) -> RunningAppInfo?
    public typealias AppURLResolver = @Sendable (_ bundleID: String) -> URL?
    public typealias DirectoryModDatesProvider = @Sendable () -> [Date]
    public typealias NowProvider = @Sendable () -> TimeInterval

    public static let shared = LaunchServicesAppIndex()

    public static let defaultBrowserTTL: TimeInterval = 300.0
    public static let defaultPositiveAppURLTTL: TimeInterval = 300.0
    public static let defaultNegativeAppURLTTL: TimeInterval = 15.0

    private struct AppURLCacheEntry {
        let url: URL?
        let cachedAt: TimeInterval
    }

    private struct State {
        var browsers: [RegisteredWebBrowser] = []
        var rawBrowserURLs: [URL] = []
        var browsersByNormalizedID: [String: RegisteredWebBrowser] = [:]
        var browserStandardizedURLs: Set<URL> = []
        var browsersLoadedAt: TimeInterval?
        var browsersDirectoryModDates: [Date] = []
        var knownNonBrowserBundleIDs: Set<String> = []
        var appURLCache: [String: AppURLCacheEntry] = [:]
    }

    private let stateLock = NSLock()
    private let refreshLock = NSLock()
    private var state = State()

    private let browserURLsProvider: BrowserURLsProvider
    private let appInfoLoader: AppInfoLoader
    private let appURLResolver: AppURLResolver
    private let directoryModDatesProvider: DirectoryModDatesProvider
    private let nowProvider: NowProvider
    private let browserTTL: TimeInterval
    private let positiveAppURLTTL: TimeInterval
    private let negativeAppURLTTL: TimeInterval

    public init(
        browserURLsProvider: @escaping BrowserURLsProvider = {
            LaunchServicesAppIndex.defaultBrowserURLs()
        },
        appInfoLoader: @escaping AppInfoLoader = {
            RunningAppsStore.appInfo(fromAppBundleURL: $0, isRunning: false)
        },
        appURLResolver: @escaping AppURLResolver = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        },
        directoryModDatesProvider: @escaping DirectoryModDatesProvider = {
            LaunchServicesAppIndex.defaultApplicationDirectoryModDates()
        },
        nowProvider: @escaping NowProvider = {
            ProcessInfo.processInfo.systemUptime
        },
        browserTTL: TimeInterval = defaultBrowserTTL,
        positiveAppURLTTL: TimeInterval = defaultPositiveAppURLTTL,
        negativeAppURLTTL: TimeInterval = defaultNegativeAppURLTTL
    ) {
        self.browserURLsProvider = browserURLsProvider
        self.appInfoLoader = appInfoLoader
        self.appURLResolver = appURLResolver
        self.directoryModDatesProvider = directoryModDatesProvider
        self.nowProvider = nowProvider
        self.browserTTL = max(0, browserTTL)
        self.positiveAppURLTTL = max(0, positiveAppURLTTL)
        self.negativeAppURLTTL = max(0, negativeAppURLTTL)
    }

    /// Returns cached registered HTTPS web browsers, refreshing once on initial load, TTL expiry,
    /// or explicit `forceRefresh`.
    public func registeredWebBrowsers(forceRefresh: Bool = false) -> [RegisteredWebBrowser] {
        ensureBrowsersLoaded(forceRefresh: forceRefresh)
        return stateLock.withLock { state.browsers }
    }

    /// Returns cached registered HTTPS web browser application URLs.
    public func registeredWebBrowserURLs(forceRefresh: Bool = false) -> [URL] {
        ensureBrowsersLoaded(forceRefresh: forceRefresh)
        return stateLock.withLock { state.rawBrowserURLs }
    }

    /// Returns cached registered HTTPS web browser bundle identifiers.
    public func registeredWebBrowserBundleIDs(forceRefresh: Bool = false) -> Set<String> {
        ensureBrowsersLoaded(forceRefresh: forceRefresh)
        return stateLock.withLock { Set(state.browsers.map(\.bundleID)) }
    }

    /// Resolves and caches the application URL for `bundleID` using bounded positive and short-lived
    /// negative TTLs.
    public func applicationURL(forBundleIdentifier bundleID: String, forceRefresh: Bool = false) -> URL? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed.lowercased()
        let now = nowProvider()

        if !forceRefresh {
            let cached: (hit: Bool, url: URL?) = stateLock.withLock {
                if let entry = state.appURLCache[key] {
                    let ttl = entry.url != nil ? positiveAppURLTTL : negativeAppURLTTL
                    if now - entry.cachedAt < ttl {
                        return (true, entry.url)
                    }
                }
                if let browser = state.browsersByNormalizedID[key],
                    let loadedAt = state.browsersLoadedAt,
                    now - loadedAt < browserTTL
                {
                    return (true, browser.appURL)
                }
                return (false, nil)
            }
            if cached.hit {
                return cached.url
            }
        }

        let resolved = appURLResolver(trimmed)?.standardizedFileURL
        let updatedAt = nowProvider()
        stateLock.withLock {
            state.appURLCache[key] = AppURLCacheEntry(url: resolved, cachedAt: updatedAt)
        }
        return resolved
    }

    /// Resolves `bundleID` against the cached registered web browser index, triggering a single
    /// synchronous refresh on cache miss before returning `nil` so newly installed browsers work
    /// immediately without waiting for TTL expiry.
    public func resolveRegisteredBrowserURL(forBundleIdentifier bundleID: String) -> URL? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed.lowercased()

        if let cachedURL = lookupRegisteredBrowserURL(
            trimmedBundleID: trimmed,
            normalizedKey: key,
            forceRefresh: false
        ) {
            return cachedURL
        }

        return lookupRegisteredBrowserURL(
            trimmedBundleID: trimmed,
            normalizedKey: key,
            forceRefresh: true
        )
    }

    /// Invalidates cached negative app-URL lookup results (all or for a specific bundle ID)
    /// when macOS reports an application launch.
    public func invalidateNegativeAppURLCache(forBundleIdentifier bundleID: String? = nil) {
        stateLock.withLock {
            if let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty {
                let key = bundleID.lowercased()
                if let entry = state.appURLCache[key], entry.url == nil {
                    state.appURLCache.removeValue(forKey: key)
                }
            } else {
                state.appURLCache = state.appURLCache.filter { $0.value.url != nil }
            }
        }
    }

    /// Returns `true` when an application launch should refresh the cached browser index
    /// (for example on TTL expiry or when application directories were modified).
    /// Returns `false` for already-known browsers and known non-browser apps when directories
    /// are unchanged.
    public func shouldRefreshBrowsersForAppLaunch(bundleID: String?) -> Bool {
        let now = nowProvider()
        let normalizedKey = bundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let quickCheck: (shouldSkip: Bool, needsRefresh: Bool, lastModDates: [Date]) = stateLock.withLock {
            guard let loadedAt = state.browsersLoadedAt else {
                return (true, false, [])
            }
            if let key = normalizedKey, !key.isEmpty {
                if state.browsersByNormalizedID[key] != nil || state.knownNonBrowserBundleIDs.contains(key) {
                    return (true, false, [])
                }
            }
            if now - loadedAt >= browserTTL {
                return (false, true, state.browsersDirectoryModDates)
            }
            return (false, false, state.browsersDirectoryModDates)
        }

        if quickCheck.shouldSkip {
            return false
        }
        if quickCheck.needsRefresh {
            return true
        }

        let currentModDates = directoryModDatesProvider()
        if currentModDates != quickCheck.lastModDates {
            return true
        }

        if let key = normalizedKey, !key.isEmpty {
            stateLock.withLock {
                _ = state.knownNonBrowserBundleIDs.insert(key)
            }
        }
        return false
    }

    /// Clears all cached browser and application URL entries.
    public func invalidateAll() {
        stateLock.withLock {
            state = State()
        }
    }

    // MARK: - Private Helpers

    private func lookupRegisteredBrowserURL(
        trimmedBundleID: String,
        normalizedKey: String,
        forceRefresh: Bool
    ) -> URL? {
        ensureBrowsersLoaded(forceRefresh: forceRefresh)

        let directMatch: (browserURL: URL?, registeredURLs: Set<URL>) = stateLock.withLock {
            (state.browsersByNormalizedID[normalizedKey]?.appURL, state.browserStandardizedURLs)
        }
        if let browserURL = directMatch.browserURL {
            return browserURL
        }

        guard let resolvedURL = applicationURL(forBundleIdentifier: trimmedBundleID, forceRefresh: forceRefresh)
        else {
            return nil
        }
        let standardized = resolvedURL.standardizedFileURL
        return directMatch.registeredURLs.contains(standardized) ? standardized : nil
    }

    private func ensureBrowsersLoaded(forceRefresh: Bool) {
        let now = nowProvider()
        if !forceRefresh {
            let isFresh: Bool = stateLock.withLock {
                guard let loadedAt = state.browsersLoadedAt else { return false }
                return now - loadedAt < browserTTL
            }
            if isFresh {
                return
            }
        }

        refreshLock.withLock {
            if !forceRefresh {
                let recheckNow = nowProvider()
                let isFresh: Bool = stateLock.withLock {
                    guard let loadedAt = state.browsersLoadedAt else { return false }
                    return recheckNow - loadedAt < browserTTL
                }
                if isFresh {
                    return
                }
            }

            let rawURLs = browserURLsProvider()
            let modDates = directoryModDatesProvider()
            let standardizedURLs = rawURLs.map(\.standardizedFileURL)
            let registeredURLSet = Set(standardizedURLs)

            var seen = Set<String>()
            var browsers: [RegisteredWebBrowser] = []
            browsers.reserveCapacity(standardizedURLs.count)
            var byNormalizedID: [String: RegisteredWebBrowser] = [:]
            byNormalizedID.reserveCapacity(standardizedURLs.count)

            for appURL in standardizedURLs {
                guard let info = appInfoLoader(appURL) else { continue }
                let normalized = info.bundleID.lowercased()
                guard seen.insert(normalized).inserted else { continue }
                let browser = RegisteredWebBrowser(
                    bundleID: info.bundleID,
                    name: info.name,
                    appURL: appURL
                )
                browsers.append(browser)
                byNormalizedID[normalized] = browser
            }

            browsers.sort {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }

            let refreshedAt = nowProvider()
            stateLock.withLock {
                state.browsers = browsers
                state.rawBrowserURLs = standardizedURLs
                state.browsersByNormalizedID = byNormalizedID
                state.browserStandardizedURLs = registeredURLSet
                state.browsersLoadedAt = refreshedAt
                state.browsersDirectoryModDates = modDates
                state.knownNonBrowserBundleIDs.subtract(byNormalizedID.keys)
                for (key, browser) in byNormalizedID {
                    state.appURLCache[key] = AppURLCacheEntry(url: browser.appURL, cachedAt: refreshedAt)
                }
            }
        }
    }

    public static func defaultBrowserURLs() -> [URL] {
        guard let probeURL = URL(string: "https://example.com") else { return [] }
        return NSWorkspace.shared.urlsForApplications(toOpen: probeURL)
    }

    public static func defaultApplicationDirectoryModDates(
        in directories: [URL] = RunningAppsStore.defaultApplicationDirectories
    ) -> [Date] {
        let fileManager = FileManager.default
        return directories.map { directory in
            let values = try? directory.resourceValues(forKeys: [.contentModificationDateKey])
            if let date = values?.contentModificationDate {
                return date
            }
            let attrs = try? fileManager.attributesOfItem(atPath: directory.path)
            return (attrs?[.modificationDate] as? Date) ?? .distantPast
        }
    }
}
