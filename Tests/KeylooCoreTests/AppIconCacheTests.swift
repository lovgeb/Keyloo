import AppKit
import Combine
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

final class AppIconCacheTests: XCTestCase {
    @MainActor
    func testNegativeCachingAvoidsRepeatedLookupsForMissingApp() async {
        let lookupCount = LockedBox(0)
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { _ in
                lookupCount.withLock { $0 += 1 }
                return nil
            },
            notificationCenter: center
        )

        // Nil and empty bundle IDs never invoke the loader.
        XCTAssertTrue(cache.icon(forBundleID: nil) === cache.fallbackIcon)
        XCTAssertTrue(cache.icon(forBundleID: "") === cache.fallbackIcon)
        XCTAssertEqual(lookupCount.withLock { $0 }, 0)

        let missingID = "com.example.UninstalledApp"
        XCTAssertEqual(cache.cacheState(forBundleID: missingID), .uncached)

        let firstIcon = cache.icon(forBundleID: missingID)
        XCTAssertTrue(firstIcon === cache.fallbackIcon)
        XCTAssertEqual(cache.cacheState(forBundleID: missingID), .loading)

        await cache.waitForPendingIconLoads()

        XCTAssertEqual(cache.cacheState(forBundleID: missingID), .missing)
        XCTAssertEqual(lookupCount.withLock { $0 }, 1)
        XCTAssertEqual(cache.iconCacheRevision, 0)

        // Subsequent lookups must hit the negative cache without invoking the loader again.
        for _ in 0..<25 {
            XCTAssertTrue(cache.icon(forBundleID: missingID) === cache.fallbackIcon)
        }
        await cache.waitForPendingIconLoads()

        XCTAssertEqual(cache.cacheState(forBundleID: missingID), .missing)
        XCTAssertEqual(lookupCount.withLock { $0 }, 1)
    }

    @MainActor
    func testConcurrentIconMissesDeduplicateIntoSingleBackgroundLoadAndNotifyObservers() async {
        let loadStarted = DispatchSemaphore(value: 0)
        let allowLoadFinish = DispatchSemaphore(value: 0)
        let lookupCount = LockedBox(0)
        let ranOnMainThread = LockedBox<Bool?>(nil)
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { _ in
                lookupCount.withLock { $0 += 1 }
                ranOnMainThread.withLock { $0 = Thread.isMainThread }
                loadStarted.signal()
                _ = allowLoadFinish.wait(timeout: .now() + 2.0)
                return NSImage(size: NSSize(width: 32, height: 32))
            },
            notificationCenter: center
        )

        let bundleID = "com.example.LoadedApp"

        // First call kicks off background load and returns fallback immediately.
        XCTAssertTrue(cache.icon(forBundleID: bundleID) === cache.fallbackIcon)
        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .loading)
        XCTAssertEqual(loadStarted.wait(timeout: .now() + 2.0), .success)

        // 10 more calls while the lookup is in flight must coalesce without spawning new tasks.
        for _ in 0..<10 {
            XCTAssertTrue(cache.icon(forBundleID: bundleID) === cache.fallbackIcon)
        }
        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .loading)

        allowLoadFinish.signal()
        await cache.waitForPendingIconLoads()

        XCTAssertEqual(lookupCount.withLock { $0 }, 1)
        XCTAssertEqual(ranOnMainThread.withLock { $0 }, false)
        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .loaded)
        XCTAssertEqual(cache.iconCacheRevision, 1)

        let resolvedIcon = cache.icon(forBundleID: bundleID)
        XCTAssertFalse(resolvedIcon === cache.fallbackIcon)
        XCTAssertEqual(resolvedIcon.size, NSSize(width: 32, height: 32))
        XCTAssertEqual(lookupCount.withLock { $0 }, 1)
    }

    @MainActor
    func testDidLaunchNotificationClearsNegativeCacheAndAllowsRealIconToLoad() async {
        let isInstalled = LockedBox(false)
        let lookupCount = LockedBox(0)
        let center = NotificationCenter()
        let bundleID = "com.example.NewlyInstalled"

        let cache = AppIconCache(
            iconLoader: { _ in
                lookupCount.withLock { $0 += 1 }
                guard isInstalled.withLock({ $0 }) else {
                    return nil
                }
                return NSImage(size: NSSize(width: 32, height: 32))
            },
            notificationCenter: center
        )

        // Initial lookup records a negative cache miss.
        XCTAssertTrue(cache.icon(forBundleID: bundleID) === cache.fallbackIcon)
        await cache.waitForPendingIconLoads()
        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .missing)
        XCTAssertEqual(lookupCount.withLock { $0 }, 1)

        // User installs and launches the app; workspace launch notification clears the miss.
        isInstalled.withLock { $0 = true }
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: bundleID]
        )

        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .uncached)
        XCTAssertEqual(cache.iconCacheRevision, 1)

        // Next render triggers a background reload and resolves the real icon.
        XCTAssertTrue(cache.icon(forBundleID: bundleID) === cache.fallbackIcon)
        await cache.waitForPendingIconLoads()

        XCTAssertEqual(lookupCount.withLock { $0 }, 2)
        XCTAssertEqual(cache.cacheState(forBundleID: bundleID), .loaded)
        XCTAssertEqual(cache.iconCacheRevision, 2)
        XCTAssertFalse(cache.icon(forBundleID: bundleID) === cache.fallbackIcon)
    }

    @MainActor
    func testRunningAppsCachedAndRefreshedOnlyOnWorkspaceNotifications() {
        let center = NotificationCenter()
        var providerCalls = 0
        var simulatedApps: [RunningAppInfo] = [
            RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
            RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
            RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari Duplicate")
        ]

        let store = RunningAppsStore(
            runningAppsProvider: {
                providerCalls += 1
                return simulatedApps
            },
            notificationCenter: center
        )

        XCTAssertEqual(providerCalls, 1)
        XCTAssertEqual(
            store.installedApps(),
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari")
            ]
        )

        // Repeated calls during SwiftUI rendering must not re-query the workspace.
        for _ in 0..<50 {
            _ = store.installedApps()
        }
        XCTAssertEqual(providerCalls, 1)

        // Launching a new app refreshes, deduplicates, and sorts the cached list.
        simulatedApps.append(RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"))
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.apple.Notes"]
        )

        XCTAssertEqual(providerCalls, 2)
        XCTAssertEqual(
            store.runningApps,
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari")
            ]
        )
        XCTAssertEqual(store.installedApps(), store.runningApps)

        // Terminating an app refreshes the cached list.
        simulatedApps.removeAll { $0.bundleID == "com.apple.Safari" }
        center.post(
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )

        XCTAssertEqual(providerCalls, 3)
        XCTAssertEqual(
            store.runningApps,
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes")
            ]
        )
    }

    @MainActor
    func testBenchmark50RepeatedLookupsAvoidMainThreadLatency() async {
        let installedBundleIDs: Set<String> = [
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.Terminal"
        ]
        let lookupBundleIDs = [
            "com.apple.Safari",
            "com.example.MissingOne",
            "com.apple.Notes",
            "com.example.MissingTwo",
            "com.apple.Terminal"
        ]

        let slowLoader: @Sendable (String) -> NSImage? = { bundleID in
            Thread.sleep(forTimeInterval: 0.002)  // Simulated 2 ms LaunchServices IPC
            if installedBundleIDs.contains(bundleID) {
                return NSImage(size: NSSize(width: 32, height: 32))
            }
            return nil
        }

        // Before: 50 synchronous lookups directly on the main thread (no negative cache).
        var legacyHitCache: [String: NSImage] = [:]
        let syncStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<50 {
            let bundleID = lookupBundleIDs[step % lookupBundleIDs.count]
            if legacyHitCache[bundleID] == nil {
                if let img = slowLoader(bundleID) {
                    legacyHitCache[bundleID] = img
                }
            }
        }
        let syncElapsed = CFAbsoluteTimeGetCurrent() - syncStart

        // After: 50 repeated lookups through async AppIconCache and RunningAppsStore on @MainActor.
        let asyncLoaderCalls = LockedBox(0)
        var runningAppsQueries = 0
        let center = NotificationCenter()
        let cache = AppIconCache(
            iconLoader: { bundleID in
                asyncLoaderCalls.withLock { $0 += 1 }
                return slowLoader(bundleID)
            },
            notificationCenter: center
        )
        let runningAppsStore = RunningAppsStore(
            runningAppsProvider: {
                runningAppsQueries += 1
                return [
                    RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
                    RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"),
                    RunningAppInfo(bundleID: "com.apple.Terminal", name: "Terminal")
                ]
            },
            notificationCenter: center
        )

        let coldStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<50 {
            let bundleID = lookupBundleIDs[step % lookupBundleIDs.count]
            _ = cache.icon(forBundleID: bundleID)
            _ = runningAppsStore.installedApps()
        }
        let coldMainThreadElapsed = CFAbsoluteTimeGetCurrent() - coldStart

        await cache.waitForPendingIconLoads()

        let warmStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<50 {
            let bundleID = lookupBundleIDs[step % lookupBundleIDs.count]
            _ = cache.icon(forBundleID: bundleID)
            _ = runningAppsStore.installedApps()
        }
        let warmMainThreadElapsed = CFAbsoluteTimeGetCurrent() - warmStart

        // Only 1 background lookup per distinct bundle ID (5 total) and 1 initial running-apps query.
        XCTAssertEqual(asyncLoaderCalls.withLock { $0 }, lookupBundleIDs.count)
        XCTAssertEqual(runningAppsQueries, 1)

        // Main-thread time is dramatically lower than synchronous IPC on both cold and warm passes.
        XCTAssertLessThan(coldMainThreadElapsed, syncElapsed)
        XCTAssertLessThan(warmMainThreadElapsed, syncElapsed)
        XCTAssertLessThan(coldMainThreadElapsed, 0.02)
        XCTAssertLessThan(warmMainThreadElapsed, 0.01)
    }

    @MainActor
    func testInstalledWebBrowsersCachedAfterSingleBackgroundLoadAndCoalescesConcurrentCalls() async {
        let loadStarted = DispatchSemaphore(value: 0)
        let allowLoadFinish = DispatchSemaphore(value: 0)
        let providerCalls = LockedBox(0)
        let ranOnMainThread = LockedBox<Bool?>(nil)
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: {
                providerCalls.withLock { $0 += 1 }
                ranOnMainThread.withLock { $0 = Thread.isMainThread }
                loadStarted.signal()
                _ = allowLoadFinish.wait(timeout: .now() + 2.0)
                return [
                    (bundleID: "com.apple.Safari", name: "Safari"),
                    (bundleID: "com.google.Chrome", name: "chrome"),
                    (bundleID: "COM.APPLE.SAFARI", name: "Safari Duplicate"),
                    (bundleID: "", name: "Empty ID"),
                    (bundleID: "org.mozilla.firefox", name: "Firefox")
                ]
            },
            notificationCenter: center
        )

        XCTAssertFalse(cache.hasLoadedWebBrowsers)
        XCTAssertTrue(cache.webBrowsers.isEmpty)
        XCTAssertEqual(providerCalls.withLock { $0 }, 0)

        // First call kicks off a single background load and returns cached empty list immediately.
        XCTAssertTrue(cache.installedWebBrowsers().isEmpty)
        XCTAssertFalse(cache.hasLoadedWebBrowsers)
        XCTAssertEqual(loadStarted.wait(timeout: .now() + 2.0), .success)

        // Concurrent calls while the load is in flight must coalesce without starting another load.
        for _ in 0..<10 {
            XCTAssertTrue(cache.installedWebBrowsers().isEmpty)
        }
        XCTAssertFalse(cache.hasLoadedWebBrowsers)

        allowLoadFinish.signal()
        await cache.waitForPendingWebBrowserLoads()

        XCTAssertEqual(providerCalls.withLock { $0 }, 1)
        XCTAssertEqual(ranOnMainThread.withLock { $0 }, false)
        XCTAssertTrue(cache.hasLoadedWebBrowsers)

        let browsers = cache.installedWebBrowsers()
        XCTAssertEqual(
            browsers.map { $0.bundleID },
            ["com.google.Chrome", "org.mozilla.firefox", "com.apple.Safari"]
        )
        XCTAssertEqual(
            browsers.map { $0.name },
            ["chrome", "Firefox", "Safari"]
        )

        // Repeated calls must return cached entries without invoking the provider again.
        for _ in 0..<25 {
            XCTAssertEqual(cache.installedWebBrowsers().count, 3)
        }
        await cache.waitForPendingWebBrowserLoads()
        XCTAssertEqual(providerCalls.withLock { $0 }, 1)
    }

    @MainActor
    func testDidLaunchNotificationRefreshesWebBrowsersAndQueuesFollowUpDuringActiveLoad() async {
        let providerCalls = LockedBox(0)
        let simulatedBrowsers = LockedBox<[(bundleID: String, name: String)]>([
            (bundleID: "com.apple.Safari", name: "Safari")
        ])
        let secondLoadStarted = DispatchSemaphore(value: 0)
        let allowSecondLoadFinish = DispatchSemaphore(value: 0)
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: {
                let callIndex = providerCalls.withLock { count -> Int in
                    count += 1
                    return count
                }
                if callIndex == 2 {
                    secondLoadStarted.signal()
                    _ = allowSecondLoadFinish.wait(timeout: .now() + 2.0)
                }
                return simulatedBrowsers.withLock { $0 }
            },
            notificationCenter: center
        )

        // Initial load populates Safari.
        _ = cache.installedWebBrowsers()
        await cache.waitForPendingWebBrowserLoads()
        XCTAssertEqual(providerCalls.withLock { $0 }, 1)
        XCTAssertEqual(cache.installedWebBrowsers().map { $0.bundleID }, ["com.apple.Safari"])

        // First launch notification starts refresh #2, which pauses while in flight.
        simulatedBrowsers.withLock {
            $0.append((bundleID: "org.mozilla.firefox", name: "Firefox"))
        }
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "org.mozilla.firefox"]
        )
        XCTAssertEqual(secondLoadStarted.wait(timeout: .now() + 2.0), .success)

        // While refresh #2 is active, multiple launch notifications arrive; they must coalesce into
        // one follow-up refresh (#3) so the newly installed browser appears without restarting.
        simulatedBrowsers.withLock {
            $0.append((bundleID: "company.thebrowser.Browser", name: "Arc"))
        }
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "company.thebrowser.Browser"]
        )
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.example.OtherApp"]
        )

        allowSecondLoadFinish.signal()
        await cache.waitForPendingWebBrowserLoads()

        XCTAssertEqual(providerCalls.withLock { $0 }, 3)
        XCTAssertEqual(
            cache.installedWebBrowsers().map { $0.bundleID },
            ["company.thebrowser.Browser", "org.mozilla.firefox", "com.apple.Safari"]
        )
    }

    @MainActor
    func testBenchmark50RepeatedWebBrowserLookupsAvoidMainThreadLatency() async {
        let slowBrowserProvider: @Sendable () -> [(bundleID: String, name: String)] = {
            Thread.sleep(forTimeInterval: 0.002)  // Simulated 2 ms LaunchServices + Info.plist lookup
            return [
                (bundleID: "com.apple.Safari", name: "Safari"),
                (bundleID: "com.google.Chrome", name: "Google Chrome"),
                (bundleID: "org.mozilla.firefox", name: "Firefox")
            ]
        }

        // Before: 50 uncached synchronous lookups directly on @MainActor.
        let syncStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            _ = slowBrowserProvider()
        }
        let syncElapsed = CFAbsoluteTimeGetCurrent() - syncStart

        // After: 50 repeated lookups through async cached AppIconCache on @MainActor.
        let providerCalls = LockedBox(0)
        let cache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: {
                providerCalls.withLock { $0 += 1 }
                return slowBrowserProvider()
            },
            notificationCenter: NotificationCenter()
        )

        let coldStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            _ = cache.installedWebBrowsers()
        }
        let coldMainThreadElapsed = CFAbsoluteTimeGetCurrent() - coldStart

        await cache.waitForPendingWebBrowserLoads()

        let warmStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            _ = cache.installedWebBrowsers()
        }
        let warmMainThreadElapsed = CFAbsoluteTimeGetCurrent() - warmStart

        XCTAssertEqual(providerCalls.withLock { $0 }, 1)
        XCTAssertTrue(cache.hasLoadedWebBrowsers)
        XCTAssertEqual(cache.installedWebBrowsers().count, 3)

        // Main-thread time is dramatically lower than synchronous IPC on both cold and warm passes.
        XCTAssertLessThan(coldMainThreadElapsed, syncElapsed)
        XCTAssertLessThan(warmMainThreadElapsed, syncElapsed)
        XCTAssertLessThan(coldMainThreadElapsed, 0.02)
        XCTAssertLessThan(warmMainThreadElapsed, 0.01)
    }

    @MainActor
    func testPerBundleIconUpdatesIsolateSubscribersAndReduceNotificationsFromKNToK() async {
        let subscriberCount = 20
        let resolvableCount = 5
        let resolvableIDs = Set((0..<resolvableCount).map { "com.example.App\($0)" })
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { bundleID in
                guard resolvableIDs.contains(bundleID) else { return nil }
                return NSImage(size: NSSize(width: 32, height: 32))
            },
            notificationCenter: center
        )

        // Regression guard: icon loads must never broadcast objectWillChange on AppIconCache.
        var objectWillChangeCount = 0
        let cancellable = cache.objectWillChange.sink {
            objectWillChangeCount += 1
        }

        var notificationsPerSubscriber = Array(repeating: 0, count: subscriberCount)
        var consumerTasks: [Task<Void, Never>] = []
        consumerTasks.reserveCapacity(subscriberCount)

        // Register all N subscribers synchronously on @MainActor before any background load can complete.
        for idx in 0..<subscriberCount {
            let bundleID = "com.example.App\(idx)"
            let stream = cache.iconUpdates(forBundleID: bundleID)
            let task = Task { @MainActor in
                for await _ in stream {
                    notificationsPerSubscriber[idx] += 1
                }
            }
            consumerTasks.append(task)
        }

        await cache.waitForPendingIconLoads()

        // The K resolvable icon streams finish deterministically once their icon resolves.
        for idx in 0..<resolvableCount {
            await consumerTasks[idx].value
        }

        // The remaining N - K missing icon streams stay subscribed without firing; cancel cleanly.
        for idx in resolvableCount..<subscriberCount {
            consumerTasks[idx].cancel()
            await consumerTasks[idx].value
        }

        let legacyBroadcastNotifications = resolvableCount * subscriberCount
        let totalNotifications = notificationsPerSubscriber.reduce(0, +)

        XCTAssertEqual(totalNotifications, resolvableCount)
        XCTAssertLessThan(totalNotifications, legacyBroadcastNotifications)
        XCTAssertEqual(objectWillChangeCount, 0)

        for idx in 0..<resolvableCount {
            XCTAssertEqual(notificationsPerSubscriber[idx], 1)
            XCTAssertNotNil(cache.cachedIcon(forBundleID: "com.example.App\(idx)"))
        }
        for idx in resolvableCount..<subscriberCount {
            XCTAssertEqual(notificationsPerSubscriber[idx], 0)
            XCTAssertEqual(cache.cacheState(forBundleID: "com.example.App\(idx)"), .missing)
        }

        _ = cancellable
    }

    @MainActor
    func testRunningAppsUpdatesDoNotNotifyAppIconSubscribers() async {
        let center = NotificationCenter()
        var simulatedApps = [RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari")]

        let runningAppsStore = RunningAppsStore(
            runningAppsProvider: { simulatedApps },
            notificationCenter: center
        )
        let iconCache = AppIconCache(
            iconLoader: { _ in nil },
            notificationCenter: center
        )

        var runningAppsChangeCount = 0
        let runningAppsCancellable = runningAppsStore.objectWillChange.sink {
            runningAppsChangeCount += 1
        }
        var iconCacheChangeCount = 0
        let iconCacheCancellable = iconCache.objectWillChange.sink {
            iconCacheChangeCount += 1
        }

        var unrelatedIconNotifications = 0
        let stream = iconCache.iconUpdates(forBundleID: "com.example.UnrelatedApp")
        let task = Task { @MainActor in
            for await _ in stream {
                unrelatedIconNotifications += 1
            }
        }

        await iconCache.waitForPendingIconLoads()
        XCTAssertEqual(unrelatedIconNotifications, 0)

        // Launch and terminate unrelated apps; only RunningAppsStore should publish updates.
        simulatedApps.append(RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"))
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.apple.Notes"]
        )

        simulatedApps.removeAll { $0.bundleID == "com.apple.Safari" }
        center.post(
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )

        await iconCache.waitForPendingIconLoads()

        task.cancel()
        await task.value

        XCTAssertEqual(runningAppsChangeCount, 2)
        XCTAssertEqual(iconCacheChangeCount, 0)
        XCTAssertEqual(unrelatedIconNotifications, 0)
        XCTAssertEqual(
            runningAppsStore.runningApps,
            [RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes")]
        )

        _ = runningAppsCancellable
        _ = iconCacheCancellable
    }

    @MainActor
    func testDidLaunchNotificationNotifiesOnlyMatchingMissingBundleSubscriber() async {
        let installedBundleIDs = LockedBox<Set<String>>([])
        let center = NotificationCenter()

        let cache = AppIconCache(
            iconLoader: { bundleID in
                let isInstalled = installedBundleIDs.withLock {
                    $0.contains(bundleID.lowercased())
                }
                guard isInstalled else { return nil }
                return NSImage(size: NSSize(width: 32, height: 32))
            },
            notificationCenter: center
        )

        var notificationsA = 0
        var notificationsB = 0

        let streamA = cache.iconUpdates(forBundleID: "com.example.MissingA")
        let streamB = cache.iconUpdates(forBundleID: "com.example.MissingB")
        let taskA = Task { @MainActor in
            for await _ in streamA {
                notificationsA += 1
            }
        }
        let taskB = Task { @MainActor in
            for await _ in streamB {
                notificationsB += 1
            }
        }

        await cache.waitForPendingIconLoads()
        XCTAssertEqual(cache.cacheState(forBundleID: "com.example.MissingA"), .missing)
        XCTAssertEqual(cache.cacheState(forBundleID: "com.example.MissingB"), .missing)
        XCTAssertEqual(notificationsA, 0)
        XCTAssertEqual(notificationsB, 0)

        // Install and launch MissingA (with different casing); only MissingA's subscriber updates.
        installedBundleIDs.withLock { _ = $0.insert("com.example.missinga") }
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.example.missinga"]
        )

        await cache.waitForPendingIconLoads()
        await taskA.value

        taskB.cancel()
        await taskB.value

        XCTAssertEqual(notificationsA, 1)
        XCTAssertEqual(notificationsB, 0)
        XCTAssertEqual(cache.cacheState(forBundleID: "com.example.MissingA"), .loaded)
        XCTAssertEqual(cache.cacheState(forBundleID: "com.example.MissingB"), .missing)
        XCTAssertNotNil(cache.cachedIcon(forBundleID: "com.example.MissingA"))
        XCTAssertNil(cache.cachedIcon(forBundleID: "com.example.MissingB"))
    }

    @MainActor
    func testActionRowViewContainsNoObservedObjectPropertiesAndPreservesEquatable() {
        let actionID = UUID()
        let action = MacroAction(id: actionID, kind: .typedText(text: "Hello"))
        let modifiedAction = MacroAction(id: actionID, kind: .typedText(text: "Updated"))

        func makeRow(
            _ macroAction: MacroAction,
            failureInfo: ActionStepFailureInfo? = nil,
            isHighlighted: Bool = false
        ) -> ActionRowView {
            ActionRowView(
                index: 0,
                totalCount: 1,
                action: macroAction,
                failureInfo: failureInfo,
                isHighlighted: isHighlighted,
                onUpdate: { _ in },
                onDelete: {},
                onConvertTypedTextToPaste: {},
                onConvertTypedTextToKeystrokes: {},
                onRepickClickElement: {},
                onConvertClickToCoordinate: {},
                onHotkeyRecordingChanged: { _ in },
                onRefreshShortcuts: {}
            )
        }

        let lhs = makeRow(action)
        let rhs = makeRow(action)
        let different = makeRow(modifiedAction)
        let failed = makeRow(
            action,
            failureInfo: ActionStepFailureInfo(errorKind: .elementNotFound, message: "Missing button")
        )
        let highlighted = makeRow(action, isHighlighted: true)

        XCTAssertEqual(lhs, rhs)
        XCTAssertNotEqual(lhs, different)
        XCTAssertNotEqual(lhs, failed)
        XCTAssertNotEqual(lhs, highlighted)

        for child in Mirror(reflecting: lhs).children {
            let typeName = String(describing: type(of: child.value))
            XCTAssertFalse(
                typeName.contains("ObservedObject"),
                "ActionRowView must not own @ObservedObject properties "
                    + "(found \(child.label ?? "<unnamed>"): \(typeName))"
            )
            XCTAssertFalse(
                typeName.contains("AppIconCache"),
                "ActionRowView must not observe AppIconCache directly "
                    + "(found \(child.label ?? "<unnamed>"): \(typeName))"
            )
            XCTAssertFalse(
                typeName.contains("RunningAppsStore"),
                "ActionRowView must not observe RunningAppsStore directly "
                    + "(found \(child.label ?? "<unnamed>"): \(typeName))"
            )
        }
    }

    @MainActor
    func testBackgroundInstalledAppsDiscoveryDeduplicatesWithRunningAppsAndRefreshesOnLaunch() async {
        let center = NotificationCenter()
        let loadStarted = DispatchSemaphore(value: 0)
        let allowLoadFinish = DispatchSemaphore(value: 0)
        let providerCalls = LockedBox(0)
        let ranOnMainThread = LockedBox<Bool?>(nil)
        var simulatedRunning = [
            RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
            RunningAppInfo(bundleID: "com.apple.finder", name: "Finder")
        ]
        let simulatedInstalled = LockedBox<[RunningAppInfo]>([
            RunningAppInfo(bundleID: "COM.APPLE.SAFARI", name: "Safari Disk Duplicate", isRunning: false),
            RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
            RunningAppInfo(bundleID: "com.apple.Terminal", name: "Terminal", isRunning: false)
        ])

        let store = RunningAppsStore(
            runningAppsProvider: { simulatedRunning },
            installedAppsProvider: {
                let callIndex = providerCalls.withLock { count -> Int in
                    count += 1
                    return count
                }
                ranOnMainThread.withLock { $0 = Thread.isMainThread }
                if callIndex == 1 {
                    loadStarted.signal()
                    _ = allowLoadFinish.wait(timeout: .now() + 2.0)
                }
                return simulatedInstalled.withLock { $0 }
            },
            notificationCenter: center
        )

        XCTAssertFalse(store.hasLoadedInstalledApps)

        // First call kicks off the async background scan and returns running apps immediately.
        _ = store.installedApps()
        XCTAssertEqual(loadStarted.wait(timeout: .now() + 2.0), .success)

        // Reading installedApps() during SwiftUI rendering never blocks or triggers extra scans.
        for _ in 0..<50 {
            _ = store.installedApps()
        }
        XCTAssertEqual(providerCalls.withLock { $0 }, 1)

        allowLoadFinish.signal()
        await store.waitForPendingInstalledAppLoads()

        XCTAssertTrue(store.hasLoadedInstalledApps)
        XCTAssertEqual(ranOnMainThread.withLock { $0 }, false)
        XCTAssertEqual(
            store.installedApps(),
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder", isRunning: true),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari", isRunning: true),
                RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
                RunningAppInfo(bundleID: "com.apple.Terminal", name: "Terminal", isRunning: false)
            ]
        )

        // Terminating Safari moves it from running to installed without losing it from the catalog.
        simulatedRunning.removeAll { $0.bundleID == "com.apple.Safari" }
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        XCTAssertEqual(
            store.installedApps().first(where: { $0.bundleID.lowercased() == "com.apple.safari" })?.isRunning,
            false
        )

        // Launching a new app refreshes both running apps and the background installed catalog.
        simulatedInstalled.withLock {
            $0.append(RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes", isRunning: false))
        }
        simulatedRunning.append(RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"))
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.apple.Notes"]
        )
        await store.waitForPendingInstalledAppLoads()

        XCTAssertEqual(providerCalls.withLock { $0 }, 2)
        XCTAssertEqual(
            store.installedApps().first(where: { $0.bundleID == "com.apple.Notes" })?.isRunning,
            true
        )
    }

    func testScanApplicationsRespectsMaxDepthAndSkipsNestedHelpersInsideAppBundles() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-app-scan-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: tempRoot)
        }

        func makeAppBundle(at appURL: URL, bundleID: String, displayName: String) throws {
            let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleDisplayName": displayName,
                "CFBundleName": displayName
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
        }

        // Depth 1 app
        let slackURL = tempRoot.appendingPathComponent("Slack.app", isDirectory: true)
        try makeAppBundle(at: slackURL, bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack")

        // Nested helper inside .app bundle must never be listed as a standalone app
        let helperURL = slackURL
            .appendingPathComponent("Contents/Library/LoginItems/SlackHelper.app", isDirectory: true)
        try makeAppBundle(at: helperURL, bundleID: "com.tinyspeck.slackmacgap.helper", displayName: "Slack Helper")

        // Depth 2 app inside Utilities subfolder must be discovered
        let terminalURL = tempRoot.appendingPathComponent("Utilities/Terminal.app", isDirectory: true)
        try makeAppBundle(at: terminalURL, bundleID: "com.apple.Terminal", displayName: "Terminal")

        // Depth 3 app beyond maxDepth == 2 must not be discovered
        let deepURL = tempRoot.appendingPathComponent("Utilities/Nested/DeepTool.app", isDirectory: true)
        try makeAppBundle(at: deepURL, bundleID: "com.example.DeepTool", displayName: "Deep Tool")

        let scanned = RunningAppsStore.scanApplications(in: [tempRoot], maxDepth: 2)
        let bundleIDs = Set(scanned.map(\.bundleID))

        XCTAssertEqual(bundleIDs, ["com.tinyspeck.slackmacgap", "com.apple.Terminal"])
        XCTAssertTrue(scanned.allSatisfy { !$0.isRunning })

        // Direct bundle lookup (used by Choose Application…) works for any depth
        let directDeep = RunningAppsStore.appInfo(fromBundleURL: deepURL)
        XCTAssertEqual(
            directDeep,
            RunningAppInfo(bundleID: "com.example.DeepTool", name: "Deep Tool", isRunning: false)
        )
    }

    func testAppPickerCatalogFiltersByNameOrBundleIDAndGroupsRunningAboveInstalled() {
        let catalog = [
            RunningAppInfo(bundleID: "com.apple.finder", name: "Finder", isRunning: true),
            RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari", isRunning: true),
            RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
            RunningAppInfo(bundleID: "com.apple.Terminal", name: "Terminal", isRunning: false)
        ]

        let allSections = AppPickerCatalog.sections(from: catalog, query: "")
        XCTAssertEqual(allSections.running.map(\.name), ["Finder", "Safari"])
        XCTAssertEqual(allSections.installed.map(\.name), ["Slack", "Terminal"])

        let byName = AppPickerCatalog.sections(from: catalog, query: "term")
        XCTAssertTrue(byName.running.isEmpty)
        XCTAssertEqual(byName.installed.map(\.bundleID), ["com.apple.Terminal"])

        let byBundleID = AppPickerCatalog.sections(from: catalog, query: "slackmacgap")
        XCTAssertTrue(byBundleID.running.isEmpty)
        XCTAssertEqual(byBundleID.installed.map(\.name), ["Slack"])

        let noMatches = AppPickerCatalog.sections(from: catalog, query: "nonexistent-app")
        XCTAssertTrue(noMatches.isEmpty)
    }

    @MainActor
    func testRunningAppsStoreMergesRunningAndInstalledAppsWithSearchAndStatus() async {
        let center = NotificationCenter()
        var running = [
            RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
            RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes")
        ]
        let installedOnDisk = [
            RunningAppInfo(bundleID: "COM.APPLE.SAFARI", name: "Safari", isRunning: false),
            RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma", isRunning: false),
            RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
            RunningAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode", isRunning: false)
        ]

        let store = RunningAppsStore(
            runningAppsProvider: { running },
            installedAppsProvider: { installedOnDisk },
            notificationCenter: center
        )

        // Initial synchronous call returns running apps immediately and triggers async disk scan.
        XCTAssertEqual(store.installedApps().map(\.bundleID), ["com.apple.Notes", "com.apple.Safari"])
        await store.waitForPendingInstalledAppLoads()

        XCTAssertTrue(store.hasLoadedInstalledApps)
        let merged = store.installedApps()
        XCTAssertEqual(
            merged,
            [
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes", isRunning: true),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari", isRunning: true),
                RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma", isRunning: false),
                RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
                RunningAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode", isRunning: false)
            ]
        )

        // Search filters by both app name and bundle identifier.
        XCTAssertEqual(
            RunningAppsStore.filterApps(merged, query: "figma").map(\.bundleID),
            ["com.figma.Desktop"]
        )
        XCTAssertEqual(
            RunningAppsStore.filterApps(merged, query: "tinyspeck").map(\.bundleID),
            ["com.tinyspeck.slackmacgap"]
        )
        XCTAssertEqual(RunningAppsStore.filterApps(merged, query: "   "), merged)

        // Launching Figma promotes it to the running section without duplicating it.
        running.append(RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma"))
        center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        XCTAssertEqual(
            store.installedApps(),
            [
                RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma", isRunning: true),
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes", isRunning: true),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari", isRunning: true),
                RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
                RunningAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode", isRunning: false)
            ]
        )

        // Terminating Safari moves it to the closed installed section because it exists on disk.
        running.removeAll { $0.bundleID == "com.apple.Safari" }
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        XCTAssertEqual(
            store.installedApps(),
            [
                RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma", isRunning: true),
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes", isRunning: true),
                RunningAppInfo(bundleID: "COM.APPLE.SAFARI", name: "Safari", isRunning: false),
                RunningAppInfo(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isRunning: false),
                RunningAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode", isRunning: false)
            ]
        )
    }

    func testDefaultDiskInstalledAppsScansMockAppBundles() throws {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(
            "KeylooInstalledAppsTest-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }

        func createMockApp(relativePath: String, bundleID: String?, displayName: String?) throws {
            let appURL = tempDir.appendingPathComponent(relativePath, isDirectory: true)
            let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
            try fileManager.createDirectory(at: contentsURL, withIntermediateDirectories: true)
            var plist: [String: Any] = ["CFBundlePackageType": "APPL"]
            if let bundleID = bundleID {
                plist["CFBundleIdentifier"] = bundleID
            }
            if let displayName = displayName {
                plist["CFBundleDisplayName"] = displayName
            }
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
        }

        try createMockApp(relativePath: "Figma.app", bundleID: "com.figma.Desktop", displayName: "Figma")
        try createMockApp(
            relativePath: "Setapp/CleanShot.app",
            bundleID: "pl.maketheweb.cleanshotx",
            displayName: "CleanShot X"
        )
        try createMockApp(relativePath: "NoBundleID.app", bundleID: nil, displayName: "Broken")

        let scanned = RunningAppsStore.defaultDiskInstalledApps(in: [tempDir])
        XCTAssertEqual(
            scanned,
            [
                RunningAppInfo(bundleID: "pl.maketheweb.cleanshotx", name: "CleanShot X", isRunning: false),
                RunningAppInfo(bundleID: "com.figma.Desktop", name: "Figma", isRunning: false)
            ]
        )
    }
}
