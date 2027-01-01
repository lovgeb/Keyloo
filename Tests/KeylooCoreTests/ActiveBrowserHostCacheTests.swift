import ApplicationServices
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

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

final class ActiveBrowserHostCacheTests: XCTestCase {
    func testSupportedBrowserBundleIdentifiers() {
        let supported = [
            "com.apple.Safari",
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "company.thebrowser.Browser",
            "com.brave.Browser",
            "com.microsoft.edgemac"
        ]
        for bundleID in supported {
            XCTAssertTrue(
                ActiveBrowserHostCache.isSupportedBrowser(bundleID: bundleID),
                "Expected \(bundleID) to be supported"
            )
        }

        XCTAssertFalse(ActiveBrowserHostCache.isSupportedBrowser(bundleID: nil))
        XCTAssertFalse(ActiveBrowserHostCache.isSupportedBrowser(bundleID: "com.apple.Notes"))
        XCTAssertFalse(ActiveBrowserHostCache.isSupportedBrowser(bundleID: "org.mozilla.firefox"))
    }

    func testCacheInvalidationOnSwitchToNonBrowserAndStaleFetchIgnored() {
        let firstFetchStarted = DispatchSemaphore(value: 0)
        let allowFirstFetchFinish = DispatchSemaphore(value: 0)
        let fetchIndex = LockedBox(0)

        let cache = ActiveBrowserHostCache { _ in
            let idx = fetchIndex.withLock { count -> Int in
                count += 1
                return count
            }
            if idx == 1 {
                return "github.com"
            }
            firstFetchStarted.signal()
            allowFirstFetchFinish.wait()
            return "stale.example.com"
        }

        // Seed cache for Chrome
        let initialExp = expectation(description: "Initial Chrome host fetched")
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        cache.requestRefresh(for: "com.google.Chrome") { host in
            XCTAssertEqual(host, "github.com")
            initialExp.fulfill()
        }
        wait(for: [initialExp], timeout: 2.0)
        XCTAssertEqual(cache.cachedHost(for: "com.google.Chrome"), "github.com")
        XCTAssertEqual(cache.cachedBrowserBundleID, "com.google.chrome")

        // Start a slow refresh that will finish AFTER switching to Notes
        let slowExp = expectation(description: "Slow fetch finished")
        cache.requestRefresh(for: "com.google.Chrome") { _ in
            slowExp.fulfill()
        }
        XCTAssertEqual(firstFetchStarted.wait(timeout: .now() + 2.0), .success)

        // Switch to non-browser app: cache must clear immediately
        cache.updateActiveApplication(bundleID: "com.apple.Notes")
        XCTAssertNil(cache.cachedBrowserBundleID)
        XCTAssertNil(cache.cachedHost(for: "com.google.Chrome"))
        XCTAssertNil(cache.cachedHost(for: "com.apple.Notes"))

        // Let the slow in-flight Chrome fetch complete; stale result must not repopulate cache
        allowFirstFetchFinish.signal()
        wait(for: [slowExp], timeout: 2.0)
        XCTAssertNil(cache.cachedBrowserBundleID)
        XCTAssertNil(cache.cachedHost(for: "com.google.Chrome"))
    }

    func testCacheInvalidationWhenSwitchingBetweenBrowsers() {
        let hostsByBrowser: [String: String] = [
            "com.apple.safari": "docs.swift.org",
            "com.google.chrome": "github.com"
        ]
        let cache = ActiveBrowserHostCache { bundleID in
            hostsByBrowser[bundleID]
        }

        let safariExp = expectation(description: "Safari host loaded")
        cache.updateActiveApplication(bundleID: "com.apple.Safari", refreshIfBrowser: false)
        cache.requestRefresh(for: "com.apple.Safari") { _ in safariExp.fulfill() }
        wait(for: [safariExp], timeout: 2.0)
        XCTAssertEqual(cache.cachedHost(for: "com.apple.Safari"), "docs.swift.org")

        // Switch to Chrome without refreshing yet: Safari's host must immediately be inaccessible
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        XCTAssertNil(cache.cachedHost(for: "com.apple.Safari"))
        XCTAssertNil(cache.cachedHost(for: "com.google.Chrome"))

        let chromeExp = expectation(description: "Chrome host loaded")
        cache.requestRefresh(for: "com.google.Chrome") { _ in chromeExp.fulfill() }
        wait(for: [chromeExp], timeout: 2.0)
        XCTAssertEqual(cache.cachedHost(for: "com.google.Chrome"), "github.com")
    }

    func testRequestCoalescingDuringRapidTabChanges() {
        let firstFetchStarted = DispatchSemaphore(value: 0)
        let releaseFirstFetch = DispatchSemaphore(value: 0)
        let fetchCount = LockedBox(0)
        let currentTabHost = LockedBox("tab-1.example.com")

        let cache = ActiveBrowserHostCache { _ in
            let callNumber = fetchCount.withLock { count -> Int in
                count += 1
                return count
            }
            if callNumber == 1 {
                firstFetchStarted.signal()
                releaseFirstFetch.wait()
            }
            return currentTabHost.withLock { $0 }
        }

        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)

        let firstExp = expectation(description: "First fetch completes")
        cache.requestRefresh(for: "com.google.Chrome") { _ in
            firstExp.fulfill()
        }
        XCTAssertEqual(firstFetchStarted.wait(timeout: .now() + 2.0), .success)

        // Simulate 10 rapid tab switches while the first fetch is still in-flight
        let trailingExp = expectation(description: "Trailing coalesced fetch completes")
        for i in 2...11 {
            currentTabHost.withLock { $0 = "tab-\(i).example.com" }
            if i == 11 {
                cache.requestRefresh(for: "com.google.Chrome") { host in
                    XCTAssertEqual(host, "tab-11.example.com")
                    trailingExp.fulfill()
                }
            } else {
                cache.requestRefresh(for: "com.google.Chrome")
            }
        }

        releaseFirstFetch.signal()
        wait(for: [firstExp, trailingExp], timeout: 2.0)

        // 1 initial fetch + 1 coalesced trailing fetch (not 11)
        XCTAssertEqual(fetchCount.withLock { $0 }, 2)
        XCTAssertEqual(cache.cachedHost(for: "com.google.Chrome"), "tab-11.example.com")
    }

    func testHandleKeystrokeNeverInvokesFetcherSynchronouslyAndReturnsUnder1ms() {
        let fetcherCalls = LockedBox(0)
        let cache = ActiveBrowserHostCache { _ in
            fetcherCalls.withLock { $0 += 1 }
            Thread.sleep(forTimeInterval: 0.15)  // Slow 150ms mock browser IPC
            return "github.com"
        }

        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        let seedExp = expectation(description: "Seed cache with slow fetcher")
        cache.requestRefresh(for: "com.google.Chrome") { _ in seedExp.fulfill() }
        wait(for: [seedExp], timeout: 2.0)

        let callsBeforeKeystroke = fetcherCalls.withLock { $0 }
        XCTAssertEqual(callsBeforeKeystroke, 1)

        let shortcut = Keystroke(key: .k, modifiers: [.control, .option])
        let websiteMacro = Macro(
            name: "GitHub Action",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .website(host: "github.com")
        )

        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: cache,
            activeAppBundleIDProvider: { "com.google.Chrome" }
        )
        recognizer.macros = [websiteMacro]

        var triggeredMacro: Macro?
        recognizer.onMacroTriggered = { triggeredMacro = $0 }

        // Warm up once, then benchmark handleKeystroke
        _ = recognizer.handleKeystroke(shortcut)
        triggeredMacro = nil

        let start = CFAbsoluteTimeGetCurrent()
        let swallowed = recognizer.handleKeystroke(shortcut)
        let elapsedSeconds = CFAbsoluteTimeGetCurrent() - start

        XCTAssertTrue(swallowed)
        XCTAssertEqual(triggeredMacro?.id, websiteMacro.id)
        XCTAssertEqual(
            fetcherCalls.withLock { $0 },
            callsBeforeKeystroke,
            "handleKeystroke must never invoke the host fetcher synchronously"
        )
        XCTAssertLessThan(
            elapsedSeconds,
            0.001,
            "Expected handleKeystroke to complete in under 1 ms, took \(elapsedSeconds * 1000) ms"
        )
    }

    func testHandleKeystrokeScopePrecedenceAndSwallowing() {
        let currentHost = LockedBox<String?>("gist.github.com")
        let cache = ActiveBrowserHostCache { _ in
            currentHost.withLock { $0 }
        }

        let shortcut = Keystroke(key: .j, modifiers: [.control, .option])
        let globalMacro = Macro(
            name: "Global",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global
        )
        let chromeMacro = Macro(
            name: "Chrome",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .app(bundleID: "com.google.Chrome", appName: "Chrome")
        )
        let githubMacro = Macro(
            name: "GitHub",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .website(host: "www.github.com")
        )

        var activeBundleID: String? = "com.google.Chrome"
        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: cache,
            activeAppBundleIDProvider: { activeBundleID }
        )
        recognizer.macros = [globalMacro, chromeMacro, githubMacro]

        var lastTriggered: String?
        recognizer.onMacroTriggered = { lastTriggered = $0.name }

        // 1. Cached host matches website -> .website wins over .app and .global
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        let exp1 = expectation(description: "Fetch github host")
        cache.requestRefresh(for: "com.google.Chrome") { _ in exp1.fulfill() }
        wait(for: [exp1], timeout: 2.0)

        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(lastTriggered, "GitHub")

        // 2. Cached host changes to unmatched site -> .app wins over .global
        currentHost.withLock { $0 = "example.com" }
        let exp2 = expectation(description: "Fetch example.com host")
        cache.requestRefresh(for: "com.google.Chrome") { _ in exp2.fulfill() }
        wait(for: [exp2], timeout: 2.0)

        lastTriggered = nil
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(lastTriggered, "Chrome")

        // 3. Switch to non-browser app -> cache invalidated, .global wins
        activeBundleID = "com.apple.Notes"
        cache.updateActiveApplication(bundleID: "com.apple.Notes")

        lastTriggered = nil
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(lastTriggered, "Global")

        // 4. Only website-scoped macro exists on unmatched host -> keystroke NOT swallowed
        activeBundleID = "com.google.Chrome"
        recognizer.macros = [githubMacro]
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        let exp3 = expectation(description: "Fetch unmatched host")
        cache.requestRefresh(for: "com.google.Chrome") { _ in exp3.fulfill() }
        wait(for: [exp3], timeout: 2.0)

        lastTriggered = nil
        XCTAssertFalse(recognizer.handleKeystroke(shortcut))
        XCTAssertNil(lastTriggered)
    }

    func testQuickLauncherReranksWhenAsyncBrowserHostRefreshCompletes() {
        let releaseFetch = DispatchSemaphore(value: 0)
        let cache = ActiveBrowserHostCache { _ in
            releaseFetch.wait()
            return "linear.app"
        }

        let globalMacro = Macro(
            name: "Alpha Global",
            keyboardShortcut: Keystroke(key: .a, modifiers: [.control, .option]),
            keyboardShortcutScope: .global
        )
        let linearMacro = Macro(
            name: "Zeta Linear Issue",
            keyboardShortcutScope: .website(host: "linear.app")
        )
        let allMacros = [globalMacro, linearMacro]

        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)

        // Immediately before async refresh finishes, cached host is nil -> global macro ranks first
        let initialHost = cache.cachedHost(for: "com.google.Chrome")
        XCTAssertNil(initialHost)
        let initialResults = QuickLauncherMatcher.match(
            query: "",
            in: allMacros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: initialHost
        )
        XCTAssertEqual(initialResults.first?.macro.id, globalMacro.id)

        // Trigger async refresh (non-blocking) and verify re-ranking once it returns
        let refreshExp = expectation(description: "Async refresh returns linear.app")
        let updatedHostBox = LockedBox<String?>(nil)
        cache.requestRefresh(for: "com.google.Chrome") { host in
            updatedHostBox.withLock { $0 = host }
            refreshExp.fulfill()
        }

        // Release slow background fetch after caller has already proceeded
        releaseFetch.signal()
        wait(for: [refreshExp], timeout: 2.0)
        let updatedHost = updatedHostBox.withLock { $0 }
        XCTAssertEqual(updatedHost, "linear.app")

        let rerankedResults = QuickLauncherMatcher.match(
            query: "",
            in: allMacros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: updatedHost
        )
        XCTAssertEqual(rerankedResults.first?.macro.id, linearMacro.id)
        XCTAssertEqual(rerankedResults.first?.matchesCurrentContext, true)
    }

    func testRapidTitleChangeNotificationsDebounceIntoSingleRefresh() {
        let fetchCount = LockedBox(0)
        let currentHost = LockedBox("tab-1.example.com")
        let fetchCompleted = expectation(description: "Single debounced title refresh completes")

        let cache = ActiveBrowserHostCache(titleChangeDebounceInterval: 0.06) { _ in
            let count = fetchCount.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 1 {
                fetchCompleted.fulfill()
            }
            return currentHost.withLock { $0 }
        }

        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)

        // Emit 5 rapid title changes within the debounce window
        for i in 1...5 {
            currentHost.withLock { $0 = "tab-\(i).example.com" }
            cache.handleAXNotification(kAXTitleChangedNotification, bundleID: "com.google.Chrome")
            Thread.sleep(forTimeInterval: 0.01)
        }

        wait(for: [fetchCompleted], timeout: 2.0)
        // Wait past another debounce interval to verify no extra refreshes fire
        Thread.sleep(forTimeInterval: 0.1)

        XCTAssertEqual(fetchCount.withLock { $0 }, 1)
        XCTAssertEqual(cache.cachedHost(for: "com.google.Chrome"), "tab-5.example.com")
    }

    func testWindowFocusNotificationRefreshesImmediatelyAndCancelsPendingTitleDebounce() {
        let fetchCount = LockedBox(0)
        let focusRefreshCompleted = expectation(description: "Focused window refresh completes immediately")

        let cache = ActiveBrowserHostCache(titleChangeDebounceInterval: 0.25) { _ in
            let count = fetchCount.withLock { value -> Int in
                value += 1
                return value
            }
            if count == 1 {
                focusRefreshCompleted.fulfill()
            }
            return "docs.swift.org"
        }

        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)

        // Schedule a debounced title change, then immediately fire a focused-window change
        cache.handleAXNotification(kAXTitleChangedNotification, bundleID: "com.google.Chrome")
        let start = CFAbsoluteTimeGetCurrent()
        cache.handleAXNotification(kAXFocusedWindowChangedNotification, bundleID: "com.google.Chrome")

        wait(for: [focusRefreshCompleted], timeout: 2.0)
        let elapsedSeconds = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(
            elapsedSeconds,
            0.2,
            "Focused window notification should trigger an immediate refresh rather than waiting for debounce"
        )

        // Wait past the original 250ms debounce window to confirm it was cancelled
        Thread.sleep(forTimeInterval: 0.35)
        XCTAssertEqual(fetchCount.withLock { $0 }, 1)
        XCTAssertEqual(cache.cachedHost(for: "com.google.Chrome"), "docs.swift.org")
    }

    func testSwitchingAppsOrStoppingCancelsPendingDebouncedTitleRefresh() {
        let fetchCount = LockedBox(0)
        let cache = ActiveBrowserHostCache(titleChangeDebounceInterval: 0.08) { _ in
            fetchCount.withLock { $0 += 1 }
            return "github.com"
        }

        // 1. Switching to a non-browser app cancels pending debounced refresh
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        cache.handleAXNotification(kAXTitleChangedNotification, bundleID: "com.google.Chrome")
        cache.updateActiveApplication(bundleID: "com.apple.Notes")

        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(fetchCount.withLock { $0 }, 0)

        // 2. Calling stop() cancels pending debounced refresh
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        cache.handleAXNotification(kAXTitleChangedNotification, bundleID: "com.google.Chrome")
        cache.stop()

        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(fetchCount.withLock { $0 }, 0)
    }

    func testAXObserverAttachAndDetachExecuteOffMainThreadWithoutBlocking() {
        XCTAssertTrue(Thread.isMainThread)

        let attachCalls = LockedBox<[(pid: pid_t, bundleID: String, isMainThread: Bool)]>([])
        let detachCalls = LockedBox<[Bool]>([])

        let firstAttachExp = expectation(description: "updateActiveApplication AX attach finishes off main thread")
        let refreshAttachExp = expectation(description: "refreshAXObserverIfNeeded AX attach finishes off main thread")
        let detachExp = expectation(description: "stop AX detach finishes off main thread")

        let cache = ActiveBrowserHostCache.makeForTesting(
            trustProvider: { true },
            frontmostAppProvider: { ("com.google.Chrome", 4321) },
            axAttachHandler: { pid, bundleID in
                let onMain = Thread.isMainThread
                Thread.sleep(forTimeInterval: 0.15)
                let count = attachCalls.withLock { list -> Int in
                    list.append((pid: pid, bundleID: bundleID, isMainThread: onMain))
                    return list.count
                }
                if count == 1 {
                    firstAttachExp.fulfill()
                } else if count == 2 {
                    refreshAttachExp.fulfill()
                }
            },
            axDetachHandler: {
                let onMain = Thread.isMainThread
                Thread.sleep(forTimeInterval: 0.15)
                let count = detachCalls.withLock { list -> Int in
                    list.append(onMain)
                    return list.count
                }
                if count == 1 {
                    detachExp.fulfill()
                }
            },
            hostFetcher: { _ in "github.com" }
        )

        let updateStart = CFAbsoluteTimeGetCurrent()
        cache.updateActiveApplication(bundleID: "com.google.Chrome", pid: 4321, refreshIfBrowser: false)
        let updateElapsed = CFAbsoluteTimeGetCurrent() - updateStart
        XCTAssertLessThan(
            updateElapsed,
            0.05,
            "updateActiveApplication must not block the main thread on 150 ms AX attach"
        )

        let refreshStart = CFAbsoluteTimeGetCurrent()
        cache.refreshAXObserverIfNeeded()
        let refreshElapsed = CFAbsoluteTimeGetCurrent() - refreshStart
        XCTAssertLessThan(
            refreshElapsed,
            0.05,
            "refreshAXObserverIfNeeded must not block the main thread on 150 ms AX attach"
        )

        let stopStart = CFAbsoluteTimeGetCurrent()
        cache.stop()
        let stopElapsed = CFAbsoluteTimeGetCurrent() - stopStart
        XCTAssertLessThan(
            stopElapsed,
            0.05,
            "stop must not block the main thread on 150 ms AX detach"
        )

        wait(for: [firstAttachExp, refreshAttachExp, detachExp], timeout: 3.0)

        let recordedAttaches = attachCalls.withLock { $0 }
        XCTAssertEqual(recordedAttaches.count, 2)
        XCTAssertTrue(recordedAttaches.allSatisfy { !$0.isMainThread })
        XCTAssertEqual(recordedAttaches.map(\.pid), [4321, 4321])
        XCTAssertEqual(recordedAttaches.map(\.bundleID), ["com.google.chrome", "com.google.chrome"])

        let recordedDetaches = detachCalls.withLock { $0 }
        XCTAssertEqual(recordedDetaches.count, 1)
        XCTAssertEqual(recordedDetaches, [false])
    }

    func testSupportedBrowserNamesMatchSupportedBundleIdentifiers() {
        XCTAssertEqual(
            ActiveBrowserHostCache.supportedBrowserNames,
            ["Safari", "Chrome", "Chrome Canary", "Arc", "Brave", "Edge"]
        )
        XCTAssertEqual(
            Set(ActiveBrowserHostCache.supportedBrowsers.map(\.bundleID)),
            ActiveBrowserHostCache.supportedBrowserBundleIDs
        )
        XCTAssertEqual(ActiveBrowserHostCache.supportedBrowsers.count, 6)
    }
}
