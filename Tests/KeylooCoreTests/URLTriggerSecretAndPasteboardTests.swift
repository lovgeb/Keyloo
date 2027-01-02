import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import Security
import XCTest

private final class InMemoryURLTriggerSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var _storedSecret: String?
    private var _loadError: Error?
    private var _saveError: Error?
    private var _saveHistory: [String] = []

    var storedSecret: String? {
        get { lock.withLock { _storedSecret } }
        set { lock.withLock { _storedSecret = newValue } }
    }

    var loadError: Error? {
        get { lock.withLock { _loadError } }
        set { lock.withLock { _loadError = newValue } }
    }

    var saveError: Error? {
        get { lock.withLock { _saveError } }
        set { lock.withLock { _saveError = newValue } }
    }

    var saveHistory: [String] {
        lock.withLock { _saveHistory }
    }

    init(initialSecret: String? = nil) {
        self._storedSecret = initialSecret
    }

    func loadSecret() throws -> String? {
        try lock.withLock {
            if let loadError = _loadError {
                throw loadError
            }
            return _storedSecret
        }
    }

    func saveSecret(_ secret: String) throws {
        try lock.withLock {
            if let saveError = _saveError {
                throw saveError
            }
            _storedSecret = secret
            _saveHistory.append(secret)
        }
    }
}

@MainActor
final class URLTriggerSecretAndPasteboardTests: XCTestCase {
    private let preferencesKey = "app.keyloo.preferences.v1"

    private func makeTestEnvironment(
        macros: [Macro] = [],
        initialLegacyPreferencesJSON: String? = nil,
        secretStore: InMemoryURLTriggerSecretStore = InMemoryURLTriggerSecretStore()
    ) async throws -> (
        appState: AppState,
        userDefaults: UserDefaults,
        secretStore: InMemoryURLTriggerSecretStore,
        pasteboard: NSPasteboard
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-url-secret-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let suiteName = "app.keyloo.tests.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        if let initialLegacyPreferencesJSON {
            userDefaults.set(Data(initialLegacyPreferencesJSON.utf8), forKey: preferencesKey)
        }

        let pasteboard = NSPasteboard.withUniqueName()
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: secretStore,
            pasteboard: pasteboard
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

        return (appState, userDefaults, secretStore, pasteboard)
    }

    func testLegacyPreferencesMigrationMovesSecretToStoreAndScrubsUserDefaults() async throws {
        let legacyToken = MacroURLParser.generateSecretToken()
        let macro = Macro(name: "Existing URL Macro")
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "confirmURLTriggers": false,
              "urlTriggerSecret": "\(legacyToken)"
            }
            """

        let env = try await makeTestEnvironment(
            macros: [macro],
            initialLegacyPreferencesJSON: legacyJSON
        )

        // Secret migrated into the Keychain store
        XCTAssertEqual(env.secretStore.storedSecret, legacyToken)
        XCTAssertEqual(env.secretStore.saveHistory, [legacyToken])
        XCTAssertTrue(env.appState.preferences.enableURLTriggers)
        XCTAssertFalse(env.appState.preferences.confirmURLTriggers)

        // Plaintext secret is scrubbed from UserDefaults
        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertFalse(savedJSON.contains(legacyToken))
        XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))

        // Previously copied keyloo:// URL continues to authenticate after migration
        let existingURL = MacroURLParser.makeRunURL(for: macro, token: legacyToken)
        env.appState.handleIncomingURL(existingURL)
        await env.appState.waitForPendingURLTriggers()
        XCTAssertEqual(
            env.appState.statusMessage,
            "URL triggers are disabled for \"\(macro.name)\""
        )
    }

    func testMigrationDoesNotOverwriteExistingKeychainSecret() async throws {
        let existingKeychainToken = MacroURLParser.generateSecretToken()
        let legacyUserDefaultsToken = MacroURLParser.generateSecretToken()
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "urlTriggerSecret": "\(legacyUserDefaultsToken)"
            }
            """

        let secretStore = InMemoryURLTriggerSecretStore(initialSecret: existingKeychainToken)
        let env = try await makeTestEnvironment(
            initialLegacyPreferencesJSON: legacyJSON,
            secretStore: secretStore
        )

        XCTAssertEqual(env.secretStore.storedSecret, existingKeychainToken)
        XCTAssertTrue(env.secretStore.saveHistory.isEmpty)

        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertFalse(savedJSON.contains(legacyUserDefaultsToken))
        XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))
    }

    func testPreferencesEncodingNeverWritesSecretToUserDefaults() async throws {
        let env = try await makeTestEnvironment()
        env.appState.preferences.enableURLTriggers = true
        await env.appState.waitForPendingURLTriggers()

        let storedSecret = try XCTUnwrap(env.secretStore.storedSecret)
        XCTAssertEqual(storedSecret.count, 64)

        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertFalse(savedJSON.contains(storedSecret))
        XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))
    }

    func testRegenerateURLTriggerSecretUpdatesStoreAndHandlesFailure() async throws {
        let initialToken = MacroURLParser.generateSecretToken()
        let secretStore = InMemoryURLTriggerSecretStore(initialSecret: initialToken)
        let env = try await makeTestEnvironment(secretStore: secretStore)

        let regeneratedOK = await env.appState.regenerateURLTriggerSecret()
        XCTAssertTrue(regeneratedOK)
        let regenerated = try XCTUnwrap(env.secretStore.storedSecret)
        XCTAssertEqual(regenerated.count, 64)
        XCTAssertNotEqual(regenerated, initialToken)

        // Failure shows error toast and does not fall back to UserDefaults
        env.secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)
        let failedRegen = await env.appState.regenerateURLTriggerSecret()
        XCTAssertFalse(failedRegen)
        XCTAssertEqual(env.secretStore.storedSecret, regenerated)
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        if let savedData = env.userDefaults.data(forKey: preferencesKey),
            let savedJSON = String(data: savedData, encoding: .utf8)
        {
            XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))
        }
    }

    func testCopyRunURLSetsConcealedAndTransientPasteboardMarkers() async throws {
        let macro = Macro(name: "Secret Trigger")
        let env = try await makeTestEnvironment(macros: [macro])
        env.appState.preferences.enableURLTriggers = true
        await env.appState.waitForPendingURLTriggers()

        let copied = await env.appState.copyRunURL(for: macro)
        XCTAssertTrue(copied)

        let copiedString = try XCTUnwrap(env.pasteboard.string(forType: .string))
        let copiedURL = try XCTUnwrap(URL(string: copiedString))
        let parsed = try XCTUnwrap(MacroURLParser.parse(copiedURL))
        XCTAssertEqual(parsed.macroID, macro.id)
        XCTAssertEqual(parsed.token, env.secretStore.storedSecret)

        let types = Set(env.pasteboard.types ?? [])
        XCTAssertTrue(types.contains(.string))
        XCTAssertTrue(types.contains(AppState.concealedPasteboardType))
        XCTAssertTrue(types.contains(AppState.transientPasteboardType))
        XCTAssertEqual(env.pasteboard.data(forType: AppState.concealedPasteboardType), Data())
        XCTAssertEqual(env.pasteboard.data(forType: AppState.transientPasteboardType), Data())
    }

    func testCopyRunURLAndIncomingURLFailClosedOnKeychainError() async throws {
        let macro = Macro(name: "Protected Macro")
        let secretStore = InMemoryURLTriggerSecretStore()
        let env = try await makeTestEnvironment(
            macros: [macro],
            initialLegacyPreferencesJSON: "{\"enableURLTriggers\": true}",
            secretStore: secretStore
        )
        env.secretStore.loadError = URLTriggerSecretStoreError.keychainError(errSecAuthFailed)

        let copied = await env.appState.copyRunURL(for: macro)
        XCTAssertFalse(copied)
        XCTAssertNil(env.pasteboard.string(forType: .string))
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)

        let launcherOutcome = await env.appState.copyRunURLFromLauncher(macro)
        XCTAssertFalse(launcherOutcome.success)

        let url = MacroURLParser.makeRunURL(for: macro, token: MacroURLParser.generateSecretToken())
        env.appState.handleIncomingURL(url)
        await env.appState.waitForPendingURLTriggers()
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
    }

    func testLegacyMigrationFailureShowsToastAndPreservesLegacyEntry() async throws {
        let legacyToken = MacroURLParser.generateSecretToken()
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "urlTriggerSecret": "\(legacyToken)"
            }
            """

        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)

        let env = try await makeTestEnvironment(
            initialLegacyPreferencesJSON: legacyJSON,
            secretStore: secretStore
        )

        XCTAssertNil(env.secretStore.storedSecret)
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
        // Legacy entry is not prematurely scrubbed when Keychain migration fails
        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertTrue(savedJSON.contains(legacyToken))
    }

    func testSetEnableURLTriggersRevertsAndPersistsError() async throws {
        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)
        let env = try await makeTestEnvironment(secretStore: secretStore)

        let enabledOnFailure = await env.appState.setEnableURLTriggers(true)
        XCTAssertFalse(enabledOnFailure)
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        let keychainError = try XCTUnwrap(env.appState.preferencesStore.urlTriggerKeychainError)
        XCTAssertTrue(keychainError.contains("Keychain"))
        XCTAssertFalse(keychainError.contains("OSStatus"))
        XCTAssertFalse(keychainError.contains("\(errSecInteractionNotAllowed)"))

        // Clearing Keychain failure and retrying enables triggers and clears the inline notice
        secretStore.saveError = nil
        let retried = await env.appState.retryURLTriggerKeychainAccess()
        XCTAssertTrue(retried)
        XCTAssertTrue(env.appState.preferences.enableURLTriggers)
        XCTAssertNil(env.appState.preferencesStore.urlTriggerKeychainError)
        XCTAssertNotNil(env.secretStore.storedSecret)

        // Turning off clears any error state cleanly
        let disabled = await env.appState.setEnableURLTriggers(false)
        XCTAssertTrue(disabled)
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertNil(env.appState.preferencesStore.urlTriggerKeychainError)
    }

    func testDirectEnableURLTriggersRevertsOnKeychainFailure() async throws {
        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecAuthFailed)
        let env = try await makeTestEnvironment(secretStore: secretStore)

        env.appState.preferences.enableURLTriggers = true
        await env.appState.waitForPendingURLTriggers()

        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let decoded = try JSONDecoder().decode(KeylooPreferences.self, from: savedData)
        XCTAssertFalse(decoded.enableURLTriggers)
    }

    func testURLTriggerErrorMessagesHideRawOSStatus() throws {
        let errors: [URLTriggerSecretStoreError] = [
            .keychainError(errSecAuthFailed),
            .keychainError(errSecInteractionNotAllowed),
            .keychainError(errSecUserCanceled),
            .keychainError(errSecNoSuchKeychain),
            .keychainError(errSecReadOnly),
            .keychainError(errSecDuplicateItem),
            .keychainError(errSecMissingEntitlement),
            .keychainError(-99_999),
            .invalidData
        ]

        for error in errors {
            let message = try XCTUnwrap(error.errorDescription)
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("OSStatus"))
            XCTAssertFalse(message.contains("-99999"))
            XCTAssertTrue(message.contains("Keychain"))
        }

        let invalidDataMessage = try XCTUnwrap(URLTriggerSecretStoreError.invalidData.errorDescription)
        XCTAssertTrue(invalidDataMessage.contains("URL trigger token"))
    }

    func testCopyRunURLDisabledProvidesOpenSettingsAction() async throws {
        let macro = Macro(name: "Disabled Global Trigger")
        let env = try await makeTestEnvironment(macros: [macro])
        var didOpenPreferences = false
        env.appState.onShowPreferences = {
            didOpenPreferences = true
        }

        let copied = await env.appState.copyRunURL(for: macro)
        XCTAssertFalse(copied)
        XCTAssertEqual(env.appState.feedbackStore.statusActionTitle, "Open Settings")
        let action = try XCTUnwrap(env.appState.feedbackStore.statusAction)

        action()

        XCTAssertTrue(didOpenPreferences)
        XCTAssertNil(env.appState.feedbackStore.statusMessage)
        XCTAssertNil(env.appState.feedbackStore.statusActionTitle)
    }

    func testCopyRunURLReportsWhenEnablingMacroTrigger() async throws {
        let macro = Macro(name: "Auto Enable Macro", allowURLTrigger: false)
        let env = try await makeTestEnvironment(macros: [macro])
        let enabled = await env.appState.setEnableURLTriggers(true)
        XCTAssertTrue(enabled)

        let firstCopied = await env.appState.copyRunURL(for: macro)
        XCTAssertTrue(firstCopied)
        XCTAssertTrue(env.appState.macros[0].allowURLTrigger)
        let firstToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(firstToast.contains("Enabled URL trigger"))
        XCTAssertTrue(firstToast.contains(macro.name))

        let enabledMacro = env.appState.macros[0]
        let secondCopied = await env.appState.copyRunURL(for: enabledMacro)
        XCTAssertTrue(secondCopied)
        let secondToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertFalse(secondToast.contains("Enabled URL trigger"))
        XCTAssertTrue(secondToast.contains("Copied run URL"))
    }

    func testRegenerateTokenToastUsesConsistentTerminology() async throws {
        let env = try await makeTestEnvironment(
            secretStore: InMemoryURLTriggerSecretStore(initialSecret: "initial")
        )

        let regenerated = await env.appState.regenerateURLTriggerSecret()
        XCTAssertTrue(regenerated)
        let successToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(successToast.contains("URL trigger token"))
        XCTAssertFalse(successToast.contains("URL trigger secret"))

        env.secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecReadOnly)
        let failedRegen = await env.appState.regenerateURLTriggerSecret()
        XCTAssertFalse(failedRegen)
        let failureToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(failureToast.contains("URL trigger token"))
        XCTAssertFalse(failureToast.contains("URL trigger secret"))
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
    }
}
