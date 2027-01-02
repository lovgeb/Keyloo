import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import Security
import XCTest

private final class ExternalTriggerMockExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var errorToThrow: Error?
    private(set) var executedCount: Int = 0

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() {
            throw MacroRunnerError.aborted
        }
        let error = lock.withLock { errorToThrow }
        if let error {
            throw error
        }
        lock.withLock {
            executedCount += 1
        }
    }
}

private final class StubSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var _secret: String?
    private var _loadError: Error?
    private var _saveError: Error?

    var secret: String? {
        get { lock.withLock { _secret } }
        set { lock.withLock { _secret = newValue } }
    }

    var loadError: Error? {
        get { lock.withLock { _loadError } }
        set { lock.withLock { _loadError = newValue } }
    }

    var saveError: Error? {
        get { lock.withLock { _saveError } }
        set { lock.withLock { _saveError = newValue } }
    }

    init(secret: String? = nil) {
        self._secret = secret
    }

    func loadSecret() throws -> String? {
        try lock.withLock {
            if let error = _loadError {
                throw error
            }
            return _secret
        }
    }

    func saveSecret(_ secret: String) throws {
        try lock.withLock {
            if let error = _saveError {
                throw error
            }
            _secret = secret
        }
    }
}

@MainActor
final class ExternalTriggersTests: XCTestCase {
    private func makeTestAppState(
        macros: [Macro] = [],
        executor: ExternalTriggerMockExecutor = ExternalTriggerMockExecutor(),
        secretStore: StubSecretStore = StubSecretStore()
    ) async throws -> (
        appState: AppState,
        executor: ExternalTriggerMockExecutor,
        secretStore: StubSecretStore,
        pasteboard: NSPasteboard
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-external-triggers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let suiteName = "app.keyloo.external.tests.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let pasteboard = NSPasteboard.withUniqueName()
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
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        return (appState, executor, secretStore, pasteboard)
    }

    func testAppleScriptPreferenceDefaultsAndCodable() throws {
        let defaults = KeylooPreferences()
        XCTAssertFalse(defaults.enableAppleScriptTriggers)

        var enabled = KeylooPreferences()
        enabled.enableAppleScriptTriggers = true
        let encoded = try JSONEncoder().encode(enabled)
        let decoded = try JSONDecoder().decode(KeylooPreferences.self, from: encoded)
        XCTAssertTrue(decoded.enableAppleScriptTriggers)

        let legacyJSON = Data("{\"enableURLTriggers\": true}".utf8)
        let decodedLegacy = try JSONDecoder().decode(KeylooPreferences.self, from: legacyJSON)
        XCTAssertTrue(decodedLegacy.enableURLTriggers)
        XCTAssertFalse(decodedLegacy.enableAppleScriptTriggers)
    }

    func testRunMacroIntentClampsRepeatCount() {
        XCTAssertEqual(RunMacroIntent.clampedRepeatCount(-5), 1)
        XCTAssertEqual(RunMacroIntent.clampedRepeatCount(0), 1)
        XCTAssertEqual(RunMacroIntent.clampedRepeatCount(1), 1)
        XCTAssertEqual(RunMacroIntent.clampedRepeatCount(4), 4)
        XCTAssertEqual(RunMacroIntent.clampedRepeatCount(5_000), MacroLimits.maxRepeatCount)
    }

    func testRunMacroIntentExecutesRecordsLogAndSurfacesErrors() async throws {
        let macro = Macro(
            name: "Daily Standup",
            actions: [MacroAction(kind: .typedText(text: "Done"))]
        )
        let env = try await makeTestAppState(macros: [macro])

        let summary = try await RunMacroIntent.execute(
            macroID: macro.id,
            fallbackName: macro.name,
            repeatCount: 2,
            using: env.appState
        )
        XCTAssertTrue(summary.contains("Daily Standup"))
        XCTAssertEqual(env.executor.executedCount, 2)
        XCTAssertEqual(env.appState.macros.first?.runLogs.count, 1)
        XCTAssertEqual(env.appState.macros.first?.runLogs.first?.succeeded, true)

        env.executor.errorToThrow = MacroRunnerError.aborted
        do {
            _ = try await RunMacroIntent.execute(
                macroID: macro.id,
                fallbackName: macro.name,
                repeatCount: 1,
                using: env.appState
            )
            XCTFail("Expected macroAborted error")
        } catch let error as KeylooIntentError {
            XCTAssertEqual(error, .macroAborted("Daily Standup"))
        }

        env.executor.errorToThrow = MacroRunnerError.elementNotFound("Submit")
        do {
            _ = try await RunMacroIntent.execute(
                macroID: macro.id,
                fallbackName: macro.name,
                repeatCount: 1,
                using: env.appState
            )
            XCTFail("Expected macroFailed error")
        } catch let error as KeylooIntentError {
            guard case .macroFailed(let name, let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
            XCTAssertEqual(name, "Daily Standup")
            XCTAssertTrue(message.contains("Submit"))
        }

        do {
            _ = try await RunMacroIntent.execute(
                macroID: UUID(),
                fallbackName: "Missing",
                repeatCount: 1,
                using: env.appState
            )
            XCTFail("Expected macroNotFound error")
        } catch let error as KeylooIntentError {
            XCTAssertEqual(error, .macroNotFound("Missing"))
        }
    }

    func testRunMacroIntentRejectsDisabledMacro() async throws {
        let macro = Macro(
            name: "Paused Standup",
            actions: [MacroAction(kind: .typedText(text: "Should not run"))],
            isEnabled: false
        )
        let env = try await makeTestAppState(macros: [macro])

        do {
            _ = try await RunMacroIntent.execute(
                macroID: macro.id,
                fallbackName: macro.name,
                repeatCount: 1,
                using: env.appState
            )
            XCTFail("Expected macroDisabled error")
        } catch let error as KeylooIntentError {
            XCTAssertEqual(error, .macroDisabled("Paused Standup"))
            XCTAssertTrue(error.errorDescription?.contains("disabled") ?? false)
        }
        XCTAssertEqual(env.executor.executedCount, 0)
        XCTAssertTrue(env.appState.macros.first?.runLogs.isEmpty ?? false)
    }

    func testMacroEntityQueryReflectsLiveRenamesAndDeletions() async throws {
        let first = Macro(name: "Morning Prep")
        let second = Macro(name: "Deploy Build")
        let env = try await makeTestAppState(macros: [first, second])

        let initial = ListMacrosIntent.execute(using: env.appState)
        XCTAssertEqual(initial.map(\.name), ["Morning Prep", "Deploy Build"])

        let matched = MacroEntityQuery.entities(matching: "deploy", in: env.appState.macros)
        XCTAssertEqual(matched.map(\.id), [second.id])

        env.appState.macros[0].name = "Standup Notes"
        env.appState.macros.removeAll { $0.id == second.id }

        let byID = MacroEntityQuery.entities(for: [first.id, second.id], in: env.appState.macros)
        XCTAssertEqual(byID, [MacroEntity(id: first.id, name: "Standup Notes")])
        XCTAssertEqual(MacroEntityQuery.suggestedEntities(in: env.appState.macros).map(\.name), ["Standup Notes"])
    }

    func testAppleScriptResolverHandlesUUIDNamesAndAmbiguity() {
        let alpha = Macro(name: "Daily Standup")
        let dupOne = Macro(name: "Deploy")
        let dupTwo = Macro(name: "deploy")
        let macros = [alpha, dupOne, dupTwo]

        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: alpha.id.uuidString, in: macros),
            .success(alpha)
        )
        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: "  daily standup ", in: macros),
            .success(alpha)
        )
        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: "Deploy", in: macros),
            .success(dupOne)
        )
        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: "DEPLOY", in: macros),
            .failure(.ambiguousMacroName("DEPLOY"))
        )
        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: "   ", in: macros),
            .failure(.emptyTarget)
        )
        XCTAssertEqual(
            AppleScriptMacroResolver.resolve(target: "Unknown", in: macros),
            .failure(.macroNotFound("Unknown"))
        )
    }

    func testAppleScriptBridgeRespectsOptInFlag() async throws {
        let macro = Macro(
            name: "Quick Sync",
            actions: [MacroAction(kind: .typedText(text: "ok"))]
        )
        let env = try await makeTestAppState(macros: [macro])

        XCTAssertEqual(
            AppleScriptTriggerBridge.shared.listMacros(using: env.appState),
            .failure(.disabled)
        )
        let blockedRun = await AppleScriptTriggerBridge.shared.runMacro(
            target: "Quick Sync",
            repeatCount: 1,
            using: env.appState
        )
        XCTAssertEqual(blockedRun, .failure(.disabled))
        XCTAssertEqual(env.executor.executedCount, 0)

        env.appState.preferences.enableAppleScriptTriggers = true

        XCTAssertEqual(
            AppleScriptTriggerBridge.shared.listMacros(using: env.appState),
            .success(["Quick Sync"])
        )
        let allowedRun = await AppleScriptTriggerBridge.shared.runMacro(
            target: "Quick Sync",
            repeatCount: 2,
            using: env.appState
        )
        guard case .success(let summary) = allowedRun else {
            XCTFail("Expected AppleScript run to succeed, got \(allowedRun)")
            return
        }
        XCTAssertTrue(summary.contains("Quick Sync"))
        XCTAssertEqual(env.executor.executedCount, 2)
    }

    func testAppleScriptBridgeRejectsDisabledMacro() async throws {
        let macro = Macro(
            name: "Paused Sync",
            actions: [MacroAction(kind: .typedText(text: "nope"))],
            isEnabled: false
        )
        let env = try await makeTestAppState(macros: [macro])
        env.appState.preferences.enableAppleScriptTriggers = true

        let result = await AppleScriptTriggerBridge.shared.runMacro(
            target: "Paused Sync",
            repeatCount: 1,
            using: env.appState
        )
        XCTAssertEqual(result, .failure(.macroDisabled("Paused Sync")))
        if case .failure(let error) = result {
            XCTAssertTrue(error.errorDescription?.contains("disabled") ?? false)
            XCTAssertEqual(error.scriptErrorNumber, -10_004)
        }
        XCTAssertEqual(env.executor.executedCount, 0)
    }

    func testGuidedCopyRunURLEnablesTriggersAndCopiesURL() async throws {
        let macro = Macro(name: "Stream Deck Trigger")
        let env = try await makeTestAppState(macros: [macro])
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertTrue(env.appState.preferences.confirmURLTriggers)
        XCTAssertFalse(macro.allowURLTrigger)

        var presentedAlerts: [AlertPresentation] = []
        env.appState.onPresentAlert = { presentation in
            presentedAlerts.append(presentation)
        }

        // Initial copy when disabled opens the guided prompt without mutating preferences
        let initialCopied = await env.appState.copyRunURL(for: macro)
        XCTAssertFalse(initialCopied)
        XCTAssertEqual(presentedAlerts.count, 1)
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertNil(env.pasteboard.string(forType: .string))

        // Quick Launcher entry point also routes through the guided prompt
        let launcherResult = await env.appState.copyRunURLFromLauncher(macro)
        XCTAssertFalse(launcherResult.success)
        XCTAssertEqual(presentedAlerts.count, 2)

        // Confirming with the unattended checkbox checked enables URL triggers, sets allowURLTrigger, and copies URL
        let prompt = try XCTUnwrap(presentedAlerts.last)
        let toggleOption = try XCTUnwrap(prompt.toggleOption)
        XCTAssertFalse(toggleOption.defaultChecked)
        toggleOption.onToggle(true)
        prompt.primaryAction?.handler()
        await env.appState.waitForPendingURLTriggers()

        XCTAssertTrue(env.appState.preferences.enableURLTriggers)
        XCTAssertFalse(env.appState.preferences.confirmURLTriggers)
        XCTAssertEqual(env.appState.macros.first?.allowURLTrigger, true)

        let copiedString = try XCTUnwrap(env.pasteboard.string(forType: .string))
        let copiedURL = try XCTUnwrap(URL(string: copiedString))
        let parsed = try XCTUnwrap(MacroURLParser.parse(copiedURL))
        XCTAssertEqual(parsed.macroID, macro.id)
        XCTAssertEqual(parsed.token, env.secretStore.secret)

        let types = Set(env.pasteboard.types ?? [])
        XCTAssertTrue(types.contains(AppState.concealedPasteboardType))
        XCTAssertTrue(types.contains(AppState.transientPasteboardType))
    }

    func testGuidedEnableFailsClosedOnKeychainError() async throws {
        let macro = Macro(name: "Keychain Protected")
        let secretStore = StubSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)
        let env = try await makeTestAppState(macros: [macro], secretStore: secretStore)

        let copied = await env.appState.enableURLTriggersAndCopyRunURL(for: macro, confirmBeforeRun: false)
        XCTAssertFalse(copied)
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertTrue(env.appState.preferences.confirmURLTriggers)
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
        XCTAssertNil(env.pasteboard.string(forType: .string))
    }
}
