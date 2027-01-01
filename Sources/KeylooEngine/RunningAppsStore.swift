import AppKit
import Combine
import Foundation

/// Metadata for a running or installed regular macOS application shown in app pickers.
public struct RunningAppInfo: Equatable, Hashable, Sendable {
    public let bundleID: String
    public let name: String
    public let isRunning: Bool

    public init(bundleID: String, name: String, isRunning: Bool = true) {
        self.bundleID = bundleID
        self.name = name
        self.isRunning = isRunning
    }
}

internal final class WorkspaceObserverBag: @unchecked Sendable {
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

/// Maintains an event-driven list of currently running regular macOS applications merged with
/// an asynchronously indexed list of installed `.app` bundles from standard application directories,
/// so app pickers stay up to date without notifying unrelated icon views or performing synchronous
/// `NSWorkspace` / filesystem I/O during SwiftUI rendering.
@MainActor
public final class RunningAppsStore: ObservableObject {
    public typealias RunningAppsProvider = @MainActor () -> [RunningAppInfo]
    public typealias InstalledAppsProvider = @Sendable () -> [RunningAppInfo]

    public static let shared = RunningAppsStore()

    /// Sorted, deduplicated list of currently running regular applications, refreshed only when
    /// `NSWorkspace.didLaunchApplicationNotification` or
    /// `NSWorkspace.didTerminateApplicationNotification` fires.
    public private(set) var runningApps: [RunningAppInfo] = []

    /// Sorted, deduplicated list of installed `.app` bundles indexed asynchronously on `workerQueue`.
    @Published public private(set) var diskInstalledApps: [RunningAppInfo] = []

    /// Merged list of running apps (`isRunning == true`, listed first) and closed installed apps
    /// (`isRunning == false`, listed below), deduplicated case-insensitively by bundle identifier.
    @Published public private(set) var allInstalledApps: [RunningAppInfo] = []

    /// `true` once the initial asynchronous disk scan of installed applications has completed.
    @Published public private(set) var hasLoadedInstalledApps: Bool = false

    private let runningAppsProvider: RunningAppsProvider
    private let installedAppsProvider: InstalledAppsProvider
    private let workerQueue: DispatchQueue
    private let pendingInstalledAppsGroup = DispatchGroup()
    private let observerBag: WorkspaceObserverBag
    private var isLoadingInstalledApps = false
    private var needsInstalledAppsRefresh = false

    public init(
        runningAppsProvider: @escaping RunningAppsProvider = { RunningAppsStore.defaultRunningApps() },
        installedAppsProvider: @escaping InstalledAppsProvider = { RunningAppsStore.defaultDiskInstalledApps() },
        notificationCenter: NotificationCenter? = nil,
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.running-apps-store",
            qos: .utility,
            attributes: .concurrent
        )
    ) {
        self.runningAppsProvider = runningAppsProvider
        self.installedAppsProvider = installedAppsProvider
        self.workerQueue = workerQueue

        let center = notificationCenter ?? NSWorkspace.shared.notificationCenter
        self.observerBag = WorkspaceObserverBag(notificationCenter: center)

        let initialRunning = Self.normalizeRunningApps(runningAppsProvider())
        self.runningApps = initialRunning
        self.allInstalledApps = initialRunning

        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleApplicationDidLaunch()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleApplicationDidLaunch()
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

    /// Returns the cached, merged list of running and installed applications with zero synchronous
    /// workspace or filesystem I/O during SwiftUI rendering. On the first call, kicks off a single
    /// coalesced background scan of standard application directories on `workerQueue`.
    public func installedApps() -> [RunningAppInfo] {
        if !hasLoadedInstalledApps && !isLoadingInstalledApps {
            startInstalledAppsLoad()
        }
        return allInstalledApps
    }

    /// Requests a coalesced asynchronous rescan of installed `.app` bundles on `workerQueue`.
    public func refreshInstalledApps() {
        if isLoadingInstalledApps {
            needsInstalledAppsRefresh = true
        } else {
            startInstalledAppsLoad()
        }
    }

    /// Suspends until all currently in-flight background installed-app scans have completed on `@MainActor`.
    public func waitForPendingInstalledAppLoads() async {
        await withCheckedContinuation { continuation in
            pendingInstalledAppsGroup.notify(queue: .main) {
                continuation.resume()
            }
        }
    }

    private func handleApplicationDidLaunch() {
        refreshRunningApps()
        if hasLoadedInstalledApps || isLoadingInstalledApps {
            refreshInstalledApps()
        }
    }

    private func refreshRunningApps() {
        let updated = Self.normalizeRunningApps(runningAppsProvider())
        if runningApps != updated {
            runningApps = updated
            rebuildAllInstalledApps()
        }
    }

    private func startInstalledAppsLoad() {
        isLoadingInstalledApps = true

        let provider = installedAppsProvider
        let group = pendingInstalledAppsGroup
        group.enter()
        workerQueue.async { [weak self] in
            let loaded = RunningAppsStore.normalizeDiskInstalledApps(provider())
            Task { @MainActor [weak self] in
                self?.completeInstalledAppsLoad(loaded)
                group.leave()
            }
        }
    }

    private func completeInstalledAppsLoad(_ updated: [RunningAppInfo]) {
        if diskInstalledApps != updated {
            diskInstalledApps = updated
            rebuildAllInstalledApps()
        }
        if !hasLoadedInstalledApps {
            hasLoadedInstalledApps = true
        }
        isLoadingInstalledApps = false

        if needsInstalledAppsRefresh {
            needsInstalledAppsRefresh = false
            startInstalledAppsLoad()
        }
    }

    private func rebuildAllInstalledApps() {
        let merged = Self.mergeApps(running: runningApps, installed: diskInstalledApps)
        if allInstalledApps != merged {
            allInstalledApps = merged
        }
    }

    // MARK: - Default Providers & App Indexing

    public nonisolated static var defaultApplicationDirectories: [URL] {
        let homeApplications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Applications",
            isDirectory: true
        )
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            homeApplications,
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
        ]
    }

    public static func defaultRunningApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier,
                let name = app.localizedName,
                app.activationPolicy == .regular
            else { return nil }
            return RunningAppInfo(bundleID: id, name: name, isRunning: true)
        }
    }

    /// Reads bundle identifier and display name metadata from an `.app` bundle URL on disk.
    public nonisolated static func appInfo(fromAppBundleURL url: URL, isRunning: Bool = false) -> RunningAppInfo? {
        appInfo(fromBundleURL: url, isRunning: isRunning)
    }

    /// Extracts bundle identifier and display name from a `.app` bundle URL.
    public nonisolated static func appInfo(
        fromBundleURL url: URL,
        isRunning: Bool = false,
        fileManager: FileManager = .default
    ) -> RunningAppInfo? {
        guard url.pathExtension.lowercased() == "app" else {
            return nil
        }
        let resolvedURL = url.resolvingSymlinksInPath()
        guard let bundle = Bundle(url: resolvedURL),
            let rawBundleID = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawBundleID.isEmpty
        else {
            return nil
        }

        let rawDisplayName = fileManager.displayName(atPath: url.path)
        let strippedDisplayName =
            rawDisplayName.lowercased().hasSuffix(".app")
            ? String(rawDisplayName.dropLast(4))
            : rawDisplayName

        let displayName =
            nonEmptyTrimmed(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? nonEmptyTrimmed(bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? nonEmptyTrimmed(strippedDisplayName)
            ?? url.deletingPathExtension().lastPathComponent

        return RunningAppInfo(bundleID: rawBundleID, name: displayName, isRunning: isRunning)
    }

    /// Scans `directories` for `.app` bundles up to `maxDepth` subdirectories deep without
    /// descending into `.app` bundles (so nested helper apps are never listed as standalone apps).
    public nonisolated static func scanApplications(
        in directories: [URL],
        maxDepth: Int = 2,
        fileManager: FileManager = .default
    ) -> [RunningAppInfo] {
        guard maxDepth >= 1 else { return [] }
        var discovered: [RunningAppInfo] = []
        var visitedDirectories = Set<String>()

        func scan(directory: URL, depth: Int) {
            let canonicalPath = directory.resolvingSymlinksInPath().path
            guard visitedDirectories.insert(canonicalPath).inserted else { return }

            let resourceKeys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
            let contents = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: resourceKeys,
                options: [.skipsHiddenFiles]
            )
            guard let contents else {
                return
            }

            for itemURL in contents {
                if itemURL.pathExtension.lowercased() == "app" {
                    if let info = appInfo(fromBundleURL: itemURL, isRunning: false, fileManager: fileManager) {
                        discovered.append(info)
                    }
                    continue
                }

                guard depth < maxDepth else { continue }
                let values = try? itemURL.resourceValues(forKeys: Set(resourceKeys))
                guard let values,
                    values.isDirectory == true,
                    values.isPackage != true,
                    values.isSymbolicLink != true
                else {
                    continue
                }
                scan(directory: itemURL, depth: depth + 1)
            }
        }

        for directory in directories {
            scan(directory: directory, depth: 1)
        }

        return discovered
    }

    /// Scans the specified directories for `.app` bundles off the main thread.
    /// Never descends into `.app` bundle contents and limits subdirectory traversal depth to 2.
    public nonisolated static func defaultDiskInstalledApps(
        in directories: [URL] = defaultApplicationDirectories
    ) -> [RunningAppInfo] {
        normalizeDiskInstalledApps(scanApplications(in: directories, maxDepth: 2))
    }

    /// Merges running apps (`isRunning: true`) and disk-installed apps (`isRunning: false`),
    /// listing running apps first and closed installed apps below with case-insensitive deduplication.
    public nonisolated static func mergeApps(
        running: [RunningAppInfo],
        installed: [RunningAppInfo]
    ) -> [RunningAppInfo] {
        let normalizedRunning = normalizeRunningApps(running)
        var seen = Set(normalizedRunning.map { $0.bundleID.lowercased() })

        var closed: [RunningAppInfo] = []
        closed.reserveCapacity(installed.count)
        for item in installed {
            let trimmedID = item.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty, seen.insert(trimmedID.lowercased()).inserted else {
                continue
            }
            closed.append(RunningAppInfo(bundleID: trimmedID, name: item.name, isRunning: false))
        }

        return normalizedRunning + sortApps(closed)
    }

    /// Filters an app list by matching `query` case-insensitively against app name or bundle ID.
    public nonisolated static func filterApps(_ apps: [RunningAppInfo], query: String) -> [RunningAppInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return apps
        }
        return apps.filter { app in
            app.name.localizedCaseInsensitiveContains(trimmed)
                || app.bundleID.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private nonisolated static func normalizeRunningApps(_ apps: [RunningAppInfo]) -> [RunningAppInfo] {
        var seen = Set<String>()
        var unique: [RunningAppInfo] = []
        unique.reserveCapacity(apps.count)
        for item in apps where !item.bundleID.isEmpty && seen.insert(item.bundleID.lowercased()).inserted {
            unique.append(RunningAppInfo(bundleID: item.bundleID, name: item.name, isRunning: true))
        }
        return sortApps(unique)
    }

    private nonisolated static func normalizeDiskInstalledApps(_ apps: [RunningAppInfo]) -> [RunningAppInfo] {
        var seen = Set<String>()
        var unique: [RunningAppInfo] = []
        unique.reserveCapacity(apps.count)
        for item in apps where !item.bundleID.isEmpty && seen.insert(item.bundleID.lowercased()).inserted {
            unique.append(RunningAppInfo(bundleID: item.bundleID, name: item.name, isRunning: false))
        }
        return sortApps(unique)
    }

    private nonisolated static func sortApps(_ apps: [RunningAppInfo]) -> [RunningAppInfo] {
        apps.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            if order == .orderedSame {
                return $0.bundleID.localizedCaseInsensitiveCompare($1.bundleID) == .orderedAscending
            }
            return order == .orderedAscending
        }
    }

    private nonisolated static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
