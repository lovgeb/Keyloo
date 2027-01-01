import AppKit
import Combine
import Foundation

/// Metadata for a macOS application shown in app pickers.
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

/// Maintains an event-driven, sorted, deduplicated catalog of running and installed macOS
/// applications so app pickers stay up to date without notifying unrelated icon views or
/// performing synchronous `NSWorkspace` or `FileManager` queries during SwiftUI rendering.
@MainActor
public final class RunningAppsStore: ObservableObject {
    public typealias RunningAppsProvider = @MainActor () -> [RunningAppInfo]
    public typealias InstalledAppsProvider = @Sendable () -> [RunningAppInfo]

    public static let shared = RunningAppsStore(
        runningAppsProvider: { RunningAppsStore.defaultRunningApps() },
        installedAppsProvider: { RunningAppsStore.defaultInstalledApps() }
    )

    /// Sorted, deduplicated list of currently running regular applications, refreshed only when
    /// `NSWorkspace.didLaunchApplicationNotification` or
    /// `NSWorkspace.didTerminateApplicationNotification` fires.
    public private(set) var runningApps: [RunningAppInfo] = []

    /// Merged, deduplicated, sorted catalog combining running applications (`isRunning == true`)
    /// and background-discovered installed applications (`isRunning == false`).
    public private(set) var catalogApps: [RunningAppInfo] = []

    /// `true` once the initial asynchronous installed-application scan has completed.
    public private(set) var hasLoadedInstalledApps: Bool = false

    private var discoveredInstalledApps: [RunningAppInfo] = []
    private var isLoadingInstalledApps = false
    private var needsInstalledAppsRefresh = false
    private let runningAppsProvider: RunningAppsProvider
    private let installedAppsProvider: InstalledAppsProvider?
    private let workerQueue: DispatchQueue
    private let pendingInstalledLoadGroup = DispatchGroup()
    private let observerBag: WorkspaceObserverBag

    public init(
        runningAppsProvider: @escaping RunningAppsProvider = { RunningAppsStore.defaultRunningApps() },
        installedAppsProvider: InstalledAppsProvider? = nil,
        notificationCenter: NotificationCenter? = nil,
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.running-apps-store",
            qos: .userInitiated,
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
        self.catalogApps = initialRunning
        self.hasLoadedInstalledApps = installedAppsProvider == nil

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

        if installedAppsProvider != nil {
            startInstalledAppsLoad()
        }
    }

    /// Returns the cached, sorted, deduplicated catalog of running and installed applications
    /// with zero workspace or filesystem queries during SwiftUI rendering.
    public func installedApps() -> [RunningAppInfo] {
        catalogApps
    }

    /// Triggers an asynchronous refresh of the installed-applications catalog on `workerQueue`.
    public func refreshInstalledApps() {
        guard installedAppsProvider != nil else { return }
        if isLoadingInstalledApps {
            needsInstalledAppsRefresh = true
        } else {
            startInstalledAppsLoad()
        }
    }

    /// Suspends until all currently in-flight background installed-app scans complete on `@MainActor`.
    public func waitForPendingInstalledAppsLoads() async {
        await withCheckedContinuation { continuation in
            pendingInstalledLoadGroup.notify(queue: .main) {
                continuation.resume()
            }
        }
    }

    private func handleApplicationDidLaunch() {
        refreshRunningApps()
        refreshInstalledApps()
    }

    private func refreshRunningApps() {
        let updatedRunning = Self.normalizeRunningApps(runningAppsProvider())
        let updatedCatalog = Self.mergeCatalog(
            runningApps: updatedRunning,
            installedApps: discoveredInstalledApps
        )
        guard runningApps != updatedRunning || catalogApps != updatedCatalog else {
            return
        }
        objectWillChange.send()
        runningApps = updatedRunning
        catalogApps = updatedCatalog
    }

    private func startInstalledAppsLoad() {
        guard let provider = installedAppsProvider else { return }
        isLoadingInstalledApps = true

        let group = pendingInstalledLoadGroup
        group.enter()
        workerQueue.async { [weak self] in
            let discovered = provider()
            Task { @MainActor [weak self] in
                self?.completeInstalledAppsLoad(discovered)
                group.leave()
            }
        }
    }

    private func completeInstalledAppsLoad(_ discovered: [RunningAppInfo]) {
        discoveredInstalledApps = discovered
        let updatedCatalog = Self.mergeCatalog(
            runningApps: runningApps,
            installedApps: discoveredInstalledApps
        )
        let shouldNotify = catalogApps != updatedCatalog || !hasLoadedInstalledApps
        if shouldNotify {
            objectWillChange.send()
            catalogApps = updatedCatalog
            hasLoadedInstalledApps = true
        }
        isLoadingInstalledApps = false

        if needsInstalledAppsRefresh {
            needsInstalledAppsRefresh = false
            startInstalledAppsLoad()
        }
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

    public nonisolated static func defaultApplicationDirectories() -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Applications",
                isDirectory: true
            )
        ]
    }

    public nonisolated static func defaultInstalledApps() -> [RunningAppInfo] {
        scanApplications(in: defaultApplicationDirectories())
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

    /// Merges running and discovered installed applications into a single deduplicated,
    /// case-insensitively sorted catalog while preserving running-state metadata.
    public nonisolated static func mergeCatalog(
        runningApps: [RunningAppInfo],
        installedApps: [RunningAppInfo]
    ) -> [RunningAppInfo] {
        var seen = Set<String>()
        var merged: [RunningAppInfo] = []
        merged.reserveCapacity(runningApps.count + installedApps.count)

        for item in runningApps {
            let key = item.bundleID.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            merged.append(RunningAppInfo(bundleID: item.bundleID, name: item.name, isRunning: true))
        }

        for item in installedApps {
            let key = item.bundleID.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            merged.append(RunningAppInfo(bundleID: item.bundleID, name: item.name, isRunning: false))
        }

        return sortApps(merged)
    }

    private nonisolated static func normalizeRunningApps(_ apps: [RunningAppInfo]) -> [RunningAppInfo] {
        var seen = Set<String>()
        var unique: [RunningAppInfo] = []
        unique.reserveCapacity(apps.count)
        for item in apps {
            let key = item.bundleID.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            unique.append(RunningAppInfo(bundleID: item.bundleID, name: item.name, isRunning: true))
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
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}
