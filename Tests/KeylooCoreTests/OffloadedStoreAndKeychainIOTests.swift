import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private final class CountingURLTriggerSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var _storedSecret: String?
    private var _loadCount: Int = 0
    private var _saveCount: Int = 0
    private var _loadRanOnMainThread: [Bool] = []
    private var _saveRanOnMainThread: [Bool] = []
    private let simulatedDelayMicroseconds: useconds_t

    init(initialSecret: String? = nil, simulatedDelayMicroseconds: useconds_t = 0) {
        self._storedSecret = initialSecret
        self.simulatedDelayMicroseconds = simulatedDelayMicroseconds
    }

    var storedSecret: String? {
        get { lock.withLock { _storedSecret } }
        set { lock.withLock { _storedSecret = newValue } }
    }

    var loadCount: Int {
        lock.withLock { _loadCount }
    }

    var saveCount: Int {
        lock.withLock { _saveCount }
    }

    var loadRanOnMainThread: [Bool] {
        lock.withLock { _loadRanOnMainThread }
    }

    var saveRanOnMainThread: [Bool] {
        lock.withLock { _saveRanOnMainThread }
    }

    func loadSecret() throws -> String? {
        if simulatedDelayMicroseconds > 0 {
            usleep(simulatedDelayMicroseconds)
        }
        return lock.withLock {
            _loadCount += 1
            _loadRanOnMainThread.append(Thread.isMainThread)
            return _storedSecret
        }
    }

    func saveSecret(_ secret: String) throws {
        if simulatedDelayMicroseconds > 0 {
            usleep(simulatedDelayMicroseconds)
        }
        lock.withLock {
            _saveCount += 1
            _saveRanOnMainThread.append(Thread.isMainThread)
            _storedSecret = secret
        }
    }
}

private final class ThreadTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var _ranOnMainThread: [Bool] = []

    var ranOnMainThread: [Bool] {
        lock.withLock { _ranOnMainThread }
    }

    func record(isMainThread: Bool) {
        lock.withLock {
            _ranOnMainThread.append(isMainThread)
        }
    }
}

private final class NoOpCountingExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var _executionCount: Int = 0

    var executionCount: Int {
        lock.withLock { _executionCount }
    }

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() {
            throw MacroRunnerError.aborted
        }
        lock.withLock {
            _executionCount += 1
        }
    }
}

@MainActor
final class OffloadedStoreAndKeychainIOTests: XCTestCase {
    private let preferencesKey = "app.keyloo.preferences.v1"

    private func makePreferencesData(enableURLTriggers: Bool, confirmURLTriggers: Bool) throws -> Data {
        var prefs = KeylooPreferences()
        prefs.enableURLTriggers = enableURLTriggers
        prefs.confirmURLTriggers = confirmURLTriggers
        return try JSONEncoder().encode(prefs)
    }

    private func makeBenchmarkLibrary(count: Int) -> [Macro] {
        (0..<count).map { index in
            Macro(
                name: "Benchmark Macro \(index)",
                actions: [
                    MacroAction(kind: .typedText(text: "Payload for benchmark macro \(index)")),
                    MacroAction(kind: .pasteText(text: "Snippet \(index)", strategy: .customText)),
                    MacroAction(kind: .executeAppleScript(script: "return \"macro-\(index)\""))
                ],
                keyboardShortcut: index < 20 ? Keystroke(key: .a, modifiers: [.control, .option, .command]) : nil,
                allowURLTrigger: index == 0
            )
        }
    }

    func testRepeatedIncomingURLsInvokeLoadSecretAtMostOnceAfterWarmup() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-url-cache-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)

        let macro = Macro(
            name: "Cached URL Macro",
            actions: [MacroAction(kind: .typedText(text: "run"))],
            allowURLTrigger: true
        )
        try persistence.save([macro])

        let suiteName = "app.keyloo.url-cache.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.set(
            try makePreferencesData(enableURLTriggers: true, confirmURLTriggers: false),
            forKey: preferencesKey
        )

        let secret = MacroURLParser.generateSecretToken()
        let secretStore = CountingURLTriggerSecretStore(initialSecret: secret)
        let pasteboard = NSPasteboard.withUniqueName()
        let executor = NoOpCountingExecutor()
        let runner = MacroRunner(executor: executor)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: secretStore,
            pasteboard: pasteboard,
            runner: runner
        )
        await appState.waitForInitialLoad()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        XCTAssertEqual(secretStore.loadCount, 0)

        let validURL = MacroURLParser.makeRunURL(for: macro, token: secret)
        appState.handleIncomingURL(validURL)
        await appState.waitForPendingURLTriggers()

        XCTAssertEqual(secretStore.loadCount, 1)
        XCTAssertEqual(secretStore.loadRanOnMainThread, [false])

        for _ in 0..<10 {
            appState.handleIncomingURL(validURL)
        }
        await appState.waitForPendingURLTriggers()

        XCTAssertEqual(secretStore.loadCount, 1)
    }

    func testRegenerateURLTriggerSecretUpdatesCacheAndRejectsPreviousToken() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-url-regen-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)

        let macro = Macro(
            name: "Regenerated Token Macro",
            actions: [MacroAction(kind: .typedText(text: "ok"))],
            allowURLTrigger: true
        )
        try persistence.save([macro])

        let suiteName = "app.keyloo.url-regen.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.set(
            try makePreferencesData(enableURLTriggers: true, confirmURLTriggers: false),
            forKey: preferencesKey
        )

        let initialSecret = MacroURLParser.generateSecretToken()
        let secretStore = CountingURLTriggerSecretStore(initialSecret: initialSecret)
        let pasteboard = NSPasteboard.withUniqueName()
        let executor = NoOpCountingExecutor()
        let runner = MacroRunner(executor: executor)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: secretStore,
            pasteboard: pasteboard,
            runner: runner
        )
        await appState.waitForInitialLoad()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // Warm the secret cache using the initial secret.
        let oldURL = MacroURLParser.makeRunURL(for: macro, token: initialSecret)
        appState.handleIncomingURL(oldURL)
        await appState.waitForPendingURLTriggers()
        XCTAssertEqual(secretStore.loadCount, 1)

        // Regenerate the secret off the main thread.
        let didRegenerate = await appState.regenerateURLTriggerSecret()
        XCTAssertTrue(didRegenerate)
        XCTAssertEqual(secretStore.saveCount, 1)
        XCTAssertEqual(secretStore.saveRanOnMainThread, [false])

        let newSecret = try XCTUnwrap(secretStore.storedSecret)
        XCTAssertNotEqual(newSecret, initialSecret)

        // Previous token is immediately rejected via the updated in-memory cache (zero extra reads).
        appState.handleIncomingURL(oldURL)
        XCTAssertEqual(appState.statusMessage, "Rejected keyloo:// URL with invalid token")
        XCTAssertEqual(secretStore.loadCount, 1)

        // New token is accepted via the updated in-memory cache (zero extra reads).
        appState.statusMessage = nil
        let newURL = MacroURLParser.makeRunURL(for: macro, token: newSecret)
        appState.handleIncomingURL(newURL)
        XCTAssertNotEqual(appState.statusMessage, "Rejected keyloo:// URL with invalid token")
        XCTAssertEqual(secretStore.loadCount, 1)
    }

    func testExportMacrosWritesOffMainThreadWithoutCallingWriteQueueSync() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-export-offload-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let exportURL = tempDir.appendingPathComponent("exported.keyloo")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        let library = makeBenchmarkLibrary(count: 25)
        try persistence.save(library)

        let exportTracker = ThreadTracker()
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            bundleExportHandler: { bundle, url in
                exportTracker.record(isMainThread: Thread.isMainThread)
                try persistence.exportBundle(bundle, to: url)
            }
        )
        await appState.waitForInitialLoad()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        // Schedule a pending debounced save so we can verify exportMacros does not flush writeQueue.
        appState.persistenceWriter.scheduleSave(appState.macros)
        XCTAssertTrue(appState.persistenceWriter.hasPendingSave)

        appState.exportDestinationURLProvider = { _ in exportURL }
        appState.exportMacros(appState.macros, suggestedName: "Export-Offload")

        // Pending save must still be pending (no synchronous writeQueue.sync drain on @MainActor).
        XCTAssertTrue(appState.persistenceWriter.hasPendingSave)

        await appState.waitForPendingExport()

        XCTAssertEqual(exportTracker.ranOnMainThread, [false])
        XCTAssertTrue(appState.persistenceWriter.hasPendingSave)
        XCTAssertEqual(appState.statusMessage, "Exported 25 macro(s)")

        let loadedBundle = try persistence.loadBundle(from: exportURL)
        XCTAssertEqual(loadedBundle.macros.count, 25)
    }

    func testStartupLoadWithRecoveryRunsOffMainThreadGuardsWritesQueuesURLsAndHandlesCorruption() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-startup-offload-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)

        let macro = Macro(
            name: "Queued Startup Macro",
            actions: [MacroAction(kind: .typedText(text: "queued"))],
            allowURLTrigger: true
        )
        try persistence.save([macro])

        let suiteName = "app.keyloo.startup-offload.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.set(
            try makePreferencesData(enableURLTriggers: true, confirmURLTriggers: false),
            forKey: preferencesKey
        )

        let secret = MacroURLParser.generateSecretToken()
        let secretStore = CountingURLTriggerSecretStore(initialSecret: secret)
        let pasteboard = NSPasteboard.withUniqueName()
        let executor = NoOpCountingExecutor()
        let runner = MacroRunner(executor: executor)

        let loadTracker = ThreadTracker()
        let loadStarted = DispatchSemaphore(value: 0)
        let allowLoadFinish = DispatchSemaphore(value: 0)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: secretStore,
            pasteboard: pasteboard,
            runner: runner,
            macroLoadHandler: {
                loadTracker.record(isMainThread: Thread.isMainThread)
                loadStarted.signal()
                _ = allowLoadFinish.wait(timeout: .now() + 5.0)
                return persistence.loadWithRecovery()
            }
        )

        let writer = appState.persistenceWriter
        addTeardownBlock {
            allowLoadFinish.signal()
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // AppState.init() returned without blocking @MainActor while loadWithRecovery() runs off-main.
        XCTAssertFalse(appState.hasCompletedInitialMacroLoad)
        XCTAssertEqual(loadStarted.wait(timeout: .now() + 2.0), .success)

        // Writes are guarded while initial load is in flight so empty startup state cannot overwrite disk.
        appState.persistMacros()
        appState.persistMacrosImmediately()
        XCTAssertFalse(appState.persistenceWriter.hasPendingSave)
        XCTAssertEqual(try persistence.load().map(\.id), [macro.id])

        // Incoming keyloo:// URLs arriving before startup finishes are queued and replayed after load.
        let triggerURL = MacroURLParser.makeRunURL(for: macro, token: secret)
        appState.handleIncomingURL(triggerURL)
        XCTAssertNil(appState.statusMessage)

        allowLoadFinish.signal()
        await appState.waitForInitialLoad()
        await appState.waitForPendingURLTriggers()

        for _ in 0..<20 where executor.executionCount == 0 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(loadTracker.ranOnMainThread, [false])
        XCTAssertTrue(appState.hasCompletedInitialMacroLoad)
        XCTAssertEqual(appState.macros.map(\.id), [macro.id])
        XCTAssertEqual(executor.executionCount, 1)

        // Corruption recovery also runs off @MainActor without blocking UI.
        let corruptURL = tempDir.appendingPathComponent("corrupt-macros.json")
        try Data("{ invalid json".utf8).write(to: corruptURL)
        let corruptPersistence = MacroStorePersistence(fileURL: corruptURL)
        let corruptLoadTracker = ThreadTracker()

        let corruptAppState = AppState(
            persistence: corruptPersistence,
            persistenceDebounceInterval: 60.0,
            macroLoadHandler: {
                corruptLoadTracker.record(isMainThread: Thread.isMainThread)
                return corruptPersistence.loadWithRecovery()
            }
        )
        await corruptAppState.waitForInitialLoad()
        corruptAppState.persistenceWriter.cancelPendingSave()

        XCTAssertEqual(corruptLoadTracker.ranOnMainThread, [false])
        XCTAssertTrue(corruptAppState.isPersistenceBlocked)
        XCTAssertNotNil(corruptAppState.storeCorruptionBackupURL)
    }

    func testSaveImmediatelyAsyncRunsOffMainThreadWithoutBlockingCaller() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-async-save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        let tracker = ThreadTracker()
        let writeEntered = DispatchSemaphore(value: 0)
        let allowWriteFinish = DispatchSemaphore(value: 0)
        let saveFinished = expectation(description: "Async immediate save completes")

        let writer = DebouncedMacroPersistence(
            debounceInterval: 60.0,
            queueLabel: "com.keyloo.test.save-immediately-async",
            saveHandler: { macros in
                tracker.record(isMainThread: Thread.isMainThread)
                writeEntered.signal()
                _ = allowWriteFinish.wait(timeout: .now() + 2.0)
                try store.save(macros)
            },
            onSaveResult: { _ in
                saveFinished.fulfill()
            }
        )

        let expected = [Macro(name: "Async Recovery Save")]
        let start = CFAbsoluteTimeGetCurrent()
        writer.saveImmediatelyAsync(expected)
        let callerElapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertLessThan(callerElapsed, 0.2)
        XCTAssertEqual(writeEntered.wait(timeout: .now() + 2.0), .success)
        allowWriteFinish.signal()

        wait(for: [saveFinished], timeout: 2.0)
        XCTAssertEqual(tracker.ranOnMainThread, [false])
        XCTAssertEqual(try store.load(), expected)
    }

    func testBenchmarkStartupLoad100MacroExportAnd50IncomingURLTriggersReducesMainThreadLatency() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-offload-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let syncExportURL = tempDir.appendingPathComponent("sync-export.keyloo")
        let asyncExportURL = tempDir.appendingPathComponent("async-export.keyloo")

        let persistence = MacroStorePersistence(fileURL: storeURL)
        let library = makeBenchmarkLibrary(count: 100)
        try persistence.save(library)

        let suiteName = "app.keyloo.offload-bench.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.set(
            try makePreferencesData(enableURLTriggers: true, confirmURLTriggers: false),
            forKey: preferencesKey
        )

        let secret = MacroURLParser.generateSecretToken()
        let syncSecretStore = CountingURLTriggerSecretStore(
            initialSecret: secret,
            simulatedDelayMicroseconds: 2_000
        )
        let cachedSecretStore = CountingURLTriggerSecretStore(
            initialSecret: secret,
            simulatedDelayMicroseconds: 2_000
        )
        let pasteboard = NSPasteboard.withUniqueName()
        let executor = NoOpCountingExecutor()
        let runner = MacroRunner(executor: executor)

        // Baseline (Before): synchronous startup load, synchronous 100-macro export,
        // and 50 synchronous Keychain reads on @MainActor.
        let beforeStartupStart = CFAbsoluteTimeGetCurrent()
        _ = persistence.loadWithRecovery()
        let beforeStartupElapsed = CFAbsoluteTimeGetCurrent() - beforeStartupStart

        let beforeExportStart = CFAbsoluteTimeGetCurrent()
        try persistence.exportBundle(MacroExportBundle(macros: library), to: syncExportURL)
        let beforeExportElapsed = CFAbsoluteTimeGetCurrent() - beforeExportStart

        let targetURL = MacroURLParser.makeRunURL(for: library[0], token: secret)
        let beforeURLStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            if let command = MacroURLParser.parse(targetURL),
                let stored = try syncSecretStore.loadSecret()
            {
                _ = MacroURLParser.constantTimeEquals(command.token, stored)
            }
        }
        let beforeURLElapsed = CFAbsoluteTimeGetCurrent() - beforeURLStart
        let beforeTotal = beforeStartupElapsed + beforeExportElapsed + beforeURLElapsed

        // Offloaded (After): background load, background export, and in-memory secret cache.
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: cachedSecretStore,
            pasteboard: pasteboard,
            runner: runner
        )
        await appState.waitForInitialLoad()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let afterStartupStart = CFAbsoluteTimeGetCurrent()
        appState.retryLoadMacros()
        let afterStartupElapsed = CFAbsoluteTimeGetCurrent() - afterStartupStart
        await appState.waitForInitialLoad()

        appState.exportDestinationURLProvider = { _ in asyncExportURL }
        let afterExportStart = CFAbsoluteTimeGetCurrent()
        appState.exportMacros(library, suggestedName: "Benchmark-100")
        let afterExportElapsed = CFAbsoluteTimeGetCurrent() - afterExportStart
        await appState.waitForPendingExport()

        // Warm the secret cache once, then fire 50 incoming URL triggers on @MainActor.
        appState.handleIncomingURL(targetURL)
        await appState.waitForPendingURLTriggers()

        let afterURLStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<50 {
            appState.handleIncomingURL(targetURL)
        }
        let afterURLElapsed = CFAbsoluteTimeGetCurrent() - afterURLStart
        await appState.waitForPendingURLTriggers()
        let afterTotal = afterStartupElapsed + afterExportElapsed + afterURLElapsed

        XCTAssertEqual(syncSecretStore.loadCount, 50)
        XCTAssertEqual(cachedSecretStore.loadCount, 1)
        XCTAssertLessThan(afterStartupElapsed, beforeStartupElapsed)
        XCTAssertLessThan(afterExportElapsed, beforeExportElapsed)
        XCTAssertLessThan(afterURLElapsed, beforeURLElapsed)
        XCTAssertLessThan(afterTotal, beforeTotal)
        XCTAssertEqual(try persistence.loadBundle(from: asyncExportURL).macros.count, 100)
    }
}
