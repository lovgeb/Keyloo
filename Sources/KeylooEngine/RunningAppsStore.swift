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

/// Maintains an event-driven, sorted, deduplicated list of currently running regular macOS
/// applications so app pickers stay up to date without notifying unrelated icon views or
/// performing synchronous `NSWorkspace` queries during SwiftUI rendering.
@MainActor
public final class RunningAppsStore: ObservableObject {
    public typealias RunningAppsProvider = @MainActor () -> [RunningAppInfo]

    public static let shared = RunningAppsStore()

    /// Sorted, deduplicated list of currently running regular applications, refreshed only when
    /// `NSWorkspace.didLaunchApplicationNotification` or
    /// `NSWorkspace.didTerminateApplicationNotification` fires.
    @Published public private(set) var runningApps: [RunningAppInfo] = []

    private let runningAppsProvider: RunningAppsProvider
    private let observerBag: WorkspaceObserverBag

    public init(
        runningAppsProvider: @escaping RunningAppsProvider = { RunningAppsStore.defaultRunningApps() },
        notificationCenter: NotificationCenter? = nil
    ) {
        self.runningAppsProvider = runningAppsProvider

        let center = notificationCenter ?? NSWorkspace.shared.notificationCenter
        self.observerBag = WorkspaceObserverBag(notificationCenter: center)

        self.runningApps = Self.normalizeRunningApps(runningAppsProvider())

        let launchToken = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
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

    /// Returns the cached, sorted, deduplicated list of running regular applications with zero
    /// workspace queries during SwiftUI rendering.
    public func installedApps() -> [RunningAppInfo] {
        runningApps
    }

    private func refreshRunningApps() {
        let updated = Self.normalizeRunningApps(runningAppsProvider())
        if runningApps != updated {
            runningApps = updated
        }
    }

    public static func defaultRunningApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier,
                let name = app.localizedName,
                app.activationPolicy == .regular
            else { return nil }
            return RunningAppInfo(bundleID: id, name: name)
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
