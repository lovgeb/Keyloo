import AppKit
import Foundation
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
            runningAppsProvider: { [] },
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
            runningAppsProvider: { [] },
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
            runningAppsProvider: { [] },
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

        let cache = AppIconCache(
            iconLoader: { _ in nil },
            runningAppsProvider: {
                providerCalls += 1
                return simulatedApps
            },
            notificationCenter: center
        )

        XCTAssertEqual(providerCalls, 1)
        XCTAssertEqual(
            cache.installedApps(),
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari")
            ]
        )

        // Repeated calls during SwiftUI rendering must not re-query the workspace.
        for _ in 0..<50 {
            _ = cache.installedApps()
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
            cache.runningApps,
            [
                RunningAppInfo(bundleID: "com.apple.finder", name: "Finder"),
                RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"),
                RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari")
            ]
        )
        XCTAssertEqual(cache.installedApps(), cache.runningApps)

        // Terminating an app refreshes the cached list.
        simulatedApps.removeAll { $0.bundleID == "com.apple.Safari" }
        center.post(
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )

        XCTAssertEqual(providerCalls, 3)
        XCTAssertEqual(
            cache.runningApps,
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
            Thread.sleep(forTimeInterval: 0.002) // Simulated 2 ms LaunchServices IPC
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

        // After: 50 repeated lookups through async AppIconCache on @MainActor.
        let asyncLoaderCalls = LockedBox(0)
        var runningAppsQueries = 0
        let cache = AppIconCache(
            iconLoader: { bundleID in
                asyncLoaderCalls.withLock { $0 += 1 }
                return slowLoader(bundleID)
            },
            runningAppsProvider: {
                runningAppsQueries += 1
                return [
                    RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
                    RunningAppInfo(bundleID: "com.apple.Notes", name: "Notes"),
                    RunningAppInfo(bundleID: "com.apple.Terminal", name: "Terminal")
                ]
            },
            notificationCenter: NotificationCenter()
        )

        let coldStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<50 {
            let bundleID = lookupBundleIDs[step % lookupBundleIDs.count]
            _ = cache.icon(forBundleID: bundleID)
            _ = cache.installedApps()
        }
        let coldMainThreadElapsed = CFAbsoluteTimeGetCurrent() - coldStart

        await cache.waitForPendingIconLoads()

        let warmStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<50 {
            let bundleID = lookupBundleIDs[step % lookupBundleIDs.count]
            _ = cache.icon(forBundleID: bundleID)
            _ = cache.installedApps()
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
}
