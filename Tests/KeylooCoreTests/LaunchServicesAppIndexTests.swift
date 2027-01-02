import AppKit
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.withLock { body(&storage) }
    }
}

private final class TestURLTriggerSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secret: String?
    func loadSecret() throws -> String? { lock.withLock { secret } }
    func saveSecret(_ secret: String) throws { lock.withLock { self.secret = secret } }
}

final class LaunchServicesAppIndexTests: XCTestCase {
    func test20ConsecutiveOpenURLValidationsQueryBrowserProviderOnceAndRefreshOnMiss() async throws {
        let browserQueryCount = LockedValue(0)
        let appURLQueryCount = LockedValue(0)
        let openedURLs = LockedValue<[(URL, URL)]>([])
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let arcURL = URL(fileURLWithPath: "/Applications/Arc.app")
        let notesURL = URL(fileURLWithPath: "/System/Applications/Notes.app")

        let installedBrowsers = LockedValue<[URL]>([safariURL])
        let infoByURL: [URL: RunningAppInfo] = [
            safariURL.standardizedFileURL: RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
            arcURL.standardizedFileURL: RunningAppInfo(bundleID: "company.thebrowser.Browser", name: "Arc")
        ]

        let index = LaunchServicesAppIndex(
            browserURLsProvider: {
                browserQueryCount.withLock { $0 += 1 }
                return installedBrowsers.withLock { $0 }
            },
            appInfoLoader: { url in infoByURL[url.standardizedFileURL] },
            appURLResolver: { bundleID in
                appURLQueryCount.withLock { $0 += 1 }
                if bundleID == "com.apple.Notes" { return notesURL }
                return nil
            },
            directoryModDatesProvider: { [Date(timeIntervalSince1970: 100)] },
            nowProvider: { 1000.0 }
        )

        var deps = LiveMacroActionExecutor.Dependencies.live(
            enhancedAXManager: EnhancedAXModeManager(),
            launchServicesIndex: index
        )
        deps.openURLWithApplication = { url, appURL in
            openedURLs.withLock { $0.append((url, appURL)) }
        }
        let executor = LiveMacroActionExecutor(dependencies: deps, launchServicesIndex: index)
        let macro = Macro(name: "Open URLs")
        let safariAction = MacroAction(
            kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari")
        )

        for _ in 0..<20 {
            try await executor.execute(action: safariAction, in: macro, isAborted: { false })
        }

        XCTAssertEqual(browserQueryCount.withLock { $0 }, 1)
        XCTAssertEqual(appURLQueryCount.withLock { $0 }, 0)
        XCTAssertEqual(openedURLs.withLock { $0.count }, 20)

        // Newly installed browser triggers one synchronous miss refresh and succeeds.
        installedBrowsers.withLock { $0.append(arcURL) }
        let arcAction = MacroAction(
            kind: .openURL(urlString: "https://swift.org", browserBundleID: "company.thebrowser.Browser")
        )
        try await executor.execute(action: arcAction, in: macro, isAborted: { false })
        XCTAssertEqual(browserQueryCount.withLock { $0 }, 2)

        // Non-browser app still throws MacroRunnerError.invalidBrowser.
        let notesAction = MacroAction(
            kind: .openURL(urlString: "https://swift.org", browserBundleID: "com.apple.Notes")
        )
        do {
            try await executor.execute(action: notesAction, in: macro, isAborted: { false })
            XCTFail("Expected invalidBrowser error for non-browser app")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .invalidBrowser("com.apple.Notes"))
        }
    }

    @MainActor
    func testAppIconCacheSkipsRescanOnNonBrowserAndKnownAppLaunchesButDetectsNewBrowser() async {
        let browserQueryCount = LockedValue(0)
        let infoReads = LockedValue(0)
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let firefoxURL = URL(fileURLWithPath: "/Applications/Firefox.app")
        let browserURLs = LockedValue<[URL]>([safariURL])
        let dirModDates = LockedValue<[Date]>([Date(timeIntervalSince1970: 500)])

        let infoByURL: [URL: RunningAppInfo] = [
            safariURL.standardizedFileURL: RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari"),
            firefoxURL.standardizedFileURL: RunningAppInfo(bundleID: "org.mozilla.firefox", name: "Firefox")
        ]

        let index = LaunchServicesAppIndex(
            browserURLsProvider: {
                browserQueryCount.withLock { $0 += 1 }
                return browserURLs.withLock { $0 }
            },
            appInfoLoader: { url in
                infoReads.withLock { $0 += 1 }
                return infoByURL[url.standardizedFileURL]
            },
            appURLResolver: { _ in nil },
            directoryModDatesProvider: { dirModDates.withLock { $0 } },
            nowProvider: { 1000.0 }
        )

        let center = NotificationCenter()
        let cache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: nil,
            notificationCenter: center,
            launchServicesIndex: index
        )

        _ = cache.installedWebBrowsers()
        await cache.waitForPendingWebBrowserLoads()
        XCTAssertEqual(browserQueryCount.withLock { $0 }, 1)
        XCTAssertEqual(infoReads.withLock { $0 }, 1)

        // Launching known browser or non-browser desktop apps with unchanged directories performs zero rescans.
        for bundleID in ["com.apple.Safari", "com.apple.Notes", "com.apple.TextEdit", "com.apple.Notes"] {
            center.post(
                name: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                userInfo: [AppIconCache.launchedBundleIDUserInfoKey: bundleID]
            )
        }
        await cache.waitForPendingWebBrowserLoads()
        XCTAssertEqual(browserQueryCount.withLock { $0 }, 1)
        XCTAssertEqual(infoReads.withLock { $0 }, 1)

        // Installing a new browser updates application directory mod date and refreshes on launch.
        browserURLs.withLock { $0.append(firefoxURL) }
        dirModDates.withLock { $0 = [Date(timeIntervalSince1970: 600)] }
        center.post(
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "org.mozilla.firefox"]
        )
        await cache.waitForPendingWebBrowserLoads()

        XCTAssertEqual(browserQueryCount.withLock { $0 }, 2)
        XCTAssertEqual(cache.installedWebBrowsers().map(\.bundleID), ["org.mozilla.firefox", "com.apple.Safari"])
    }

    @MainActor
    func testImportBundleSkipsLaunchServicesForRunningAppsStoreAppsAndReusesCachedBrowsers() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-import-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "app.keyloo.test.import-cache.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let browserQueryCount = LockedValue(0)
        let appURLQueries = LockedValue<[String]>([])
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let unknownInstalledURL = URL(fileURLWithPath: "/Applications/UnknownInstalled.app")

        let index = LaunchServicesAppIndex(
            browserURLsProvider: {
                browserQueryCount.withLock { $0 += 1 }
                return [safariURL]
            },
            appInfoLoader: { _ in RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari") },
            appURLResolver: { bundleID in
                appURLQueries.withLock { $0.append(bundleID) }
                return bundleID == "com.example.UnknownInstalled" ? unknownInstalledURL : nil
            },
            directoryModDatesProvider: { [Date(timeIntervalSince1970: 100)] },
            nowProvider: { 1000.0 }
        )

        // Pre-warm shared browser cache
        _ = index.registeredWebBrowserBundleIDs()
        XCTAssertEqual(browserQueryCount.withLock { $0 }, 1)

        let runningAppsStore = RunningAppsStore(
            runningAppsProvider: { [] },
            installedAppsProvider: {
                [
                    RunningAppInfo(bundleID: "com.example.KnownDiskApp1", name: "Known 1", isRunning: false),
                    RunningAppInfo(bundleID: "com.example.KnownDiskApp2", name: "Known 2", isRunning: false)
                ]
            },
            notificationCenter: NotificationCenter()
        )
        _ = runningAppsStore.installedApps()
        await runningAppsStore.waitForPendingInstalledAppLoads()

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 0.01,
            userDefaults: defaults,
            urlTriggerSecretStore: TestURLTriggerSecretStore(),
            launchServicesIndex: index,
            runningAppsStore: runningAppsStore
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let bundle = MacroExportBundle(
            macros: [
                Macro(
                    name: "Imported",
                    actions: [
                        MacroAction(
                            kind: .activateApp(
                                app: AppReference(bundleID: "com.example.KnownDiskApp1", name: "Known 1"),
                                windowTitle: nil
                            )
                        ),
                        MacroAction(
                            kind: .activateApp(
                                app: AppReference(bundleID: "com.example.KnownDiskApp2", name: "Known 2"),
                                windowTitle: nil
                            )
                        ),
                        MacroAction(
                            kind: .activateApp(
                                app: AppReference(bundleID: "com.example.UnknownInstalled", name: "Unknown"),
                                windowTitle: nil
                            )
                        ),
                        MacroAction(
                            kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari")
                        )
                    ]
                )
            ]
        )
        let bundleURL = tempDir.appendingPathComponent("test.keyloo")
        try persistence.exportBundle(bundle, to: bundleURL)

        appState.importBundle(from: bundleURL)
        for _ in 0..<100 where appState.pendingImportPlan == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        let plan = try XCTUnwrap(appState.pendingImportPlan)
        XCTAssertTrue(plan.missingAppBundleIDs.isEmpty)
        XCTAssertEqual(browserQueryCount.withLock { $0 }, 1)
        XCTAssertEqual(appURLQueries.withLock { $0 }, ["com.example.UnknownInstalled"])
    }

    @MainActor
    func testBenchmarkSharedIndexAcross50OpenURLs20AppLaunchesAnd30AppImport() async throws {
        let browserQueries = LockedValue(0)
        let appURLQueries = LockedValue(0)
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")

        let index = LaunchServicesAppIndex(
            browserURLsProvider: {
                browserQueries.withLock { $0 += 1 }
                return [safariURL]
            },
            appInfoLoader: { _ in RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari") },
            appURLResolver: { _ in
                appURLQueries.withLock { $0 += 1 }
                return nil
            },
            directoryModDatesProvider: { [Date(timeIntervalSince1970: 100)] },
            nowProvider: { 1000.0 }
        )

        var deps = LiveMacroActionExecutor.Dependencies.live(
            enhancedAXManager: EnhancedAXModeManager(),
            launchServicesIndex: index
        )
        deps.openURLWithApplication = { _, _ in }
        let executor = LiveMacroActionExecutor(dependencies: deps, launchServicesIndex: index)
        let center = NotificationCenter()
        let iconCache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: nil,
            notificationCenter: center,
            launchServicesIndex: index
        )

        let diskApps = (0..<30).map {
            RunningAppInfo(bundleID: "com.example.BenchApp\($0)", name: "Bench \($0)", isRunning: false)
        }
        let runningAppsStore = RunningAppsStore(
            runningAppsProvider: { [] },
            installedAppsProvider: { diskApps },
            notificationCenter: NotificationCenter()
        )
        _ = runningAppsStore.installedApps()
        await runningAppsStore.waitForPendingInstalledAppLoads()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "app.keyloo.test.bench.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 0.01,
            userDefaults: defaults,
            urlTriggerSecretStore: TestURLTriggerSecretStore(),
            launchServicesIndex: index,
            runningAppsStore: runningAppsStore
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let actions = diskApps.map { app in
            MacroAction(
                kind: .activateApp(
                    app: AppReference(bundleID: app.bundleID, name: app.name),
                    windowTitle: nil
                )
            )
        }
        let bundleURL = tempDir.appendingPathComponent("bench.keyloo")
        try persistence.exportBundle(MacroExportBundle(macros: [Macro(name: "Bench", actions: actions)]), to: bundleURL)

        let start = CFAbsoluteTimeGetCurrent()
        _ = iconCache.installedWebBrowsers()
        await iconCache.waitForPendingWebBrowserLoads()

        let openAction = MacroAction(
            kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari")
        )
        let macro = Macro(name: "Bench Open")
        for _ in 0..<50 {
            try await executor.execute(action: openAction, in: macro, isAborted: { false })
        }

        for i in 0..<20 {
            center.post(
                name: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                userInfo: [AppIconCache.launchedBundleIDUserInfoKey: "com.example.DesktopApp\(i)"]
            )
        }
        await iconCache.waitForPendingWebBrowserLoads()

        appState.importBundle(from: bundleURL)
        for _ in 0..<100 where appState.pendingImportPlan == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertNotNil(appState.pendingImportPlan)
        XCTAssertEqual(browserQueries.withLock { $0 }, 1)
        XCTAssertEqual(appURLQueries.withLock { $0 }, 0)
        XCTAssertLessThan(elapsed, 2.0)
    }
}
