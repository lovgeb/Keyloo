import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import Security
import XCTest

private final class InMemoryURLTriggerSecretStore: URLTriggerSecretStore {
    var storedSecret: String?
    var loadError: Error?
    var saveError: Error?
    private(set) var saveHistory: [String] = []

    init(initialSecret: String? = nil) {
        self.storedSecret = initialSecret
    }

    func loadSecret() throws -> String? {
        if let loadError {
            throw loadError
        }
        return storedSecret
    }

    func saveSecret(_ secret: String) throws {
        if let saveError {
            throw saveError
        }
        storedSecret = secret
        saveHistory.append(secret)
    }
}

@MainActor
final class URLTriggerSecretAndPasteboardTests: XCTestCase {
    private let preferencesKey = "app.keyloo.preferences.v1"

    private func makeTestEnvironment(
        macros: [Macro] = [],
        initialLegacyPreferencesJSON: String? = nil,
        secretStore: InMemoryURLTriggerSecretStore = InMemoryURLTriggerSecretStore()
    ) throws -> (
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

    func testLegacyPreferencesMigrationMovesSecretToStoreAndScrubsUserDefaults() throws {
        let legacyToken = MacroURLParser.generateSecretToken()
        let macro = Macro(name: "Existing URL Macro")
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "confirmURLTriggers": false,
              "urlTriggerSecret": "\(legacyToken)"
            }
            """

        let env = try makeTestEnvironment(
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
        XCTAssertEqual(
            env.appState.statusMessage,
            "URL triggers are disabled for \"\(macro.name)\""
        )
    }

    func testMigrationDoesNotOverwriteExistingKeychainSecret() throws {
        let existingKeychainToken = MacroURLParser.generateSecretToken()
        let legacyUserDefaultsToken = MacroURLParser.generateSecretToken()
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "urlTriggerSecret": "\(legacyUserDefaultsToken)"
            }
            """

        let secretStore = InMemoryURLTriggerSecretStore(initialSecret: existingKeychainToken)
        let env = try makeTestEnvironment(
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

    func testPreferencesEncodingNeverWritesSecretToUserDefaults() throws {
        let env = try makeTestEnvironment()
        env.appState.preferences.enableURLTriggers = true

        let storedSecret = try XCTUnwrap(env.secretStore.storedSecret)
        XCTAssertEqual(storedSecret.count, 64)

        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertFalse(savedJSON.contains(storedSecret))
        XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))
    }

    func testRegenerateURLTriggerSecretUpdatesStoreAndHandlesFailure() throws {
        let initialToken = MacroURLParser.generateSecretToken()
        let secretStore = InMemoryURLTriggerSecretStore(initialSecret: initialToken)
        let env = try makeTestEnvironment(secretStore: secretStore)

        XCTAssertTrue(env.appState.regenerateURLTriggerSecret())
        let regenerated = try XCTUnwrap(env.secretStore.storedSecret)
        XCTAssertEqual(regenerated.count, 64)
        XCTAssertNotEqual(regenerated, initialToken)

        // Failure shows error toast and does not fall back to UserDefaults
        env.secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)
        XCTAssertFalse(env.appState.regenerateURLTriggerSecret())
        XCTAssertEqual(env.secretStore.storedSecret, regenerated)
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        if let savedData = env.userDefaults.data(forKey: preferencesKey),
            let savedJSON = String(data: savedData, encoding: .utf8)
        {
            XCTAssertFalse(savedJSON.contains("urlTriggerSecret"))
        }
    }

    func testCopyRunURLSetsConcealedAndTransientPasteboardMarkers() throws {
        let macro = Macro(name: "Secret Trigger")
        let env = try makeTestEnvironment(macros: [macro])
        env.appState.preferences.enableURLTriggers = true

        XCTAssertTrue(env.appState.copyRunURL(for: macro))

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

    func testCopyRunURLAndIncomingURLFailClosedOnKeychainError() throws {
        let macro = Macro(name: "Protected Macro")
        let secretStore = InMemoryURLTriggerSecretStore()
        let env = try makeTestEnvironment(macros: [macro], secretStore: secretStore)
        env.appState.preferences.enableURLTriggers = true

        env.secretStore.loadError = URLTriggerSecretStoreError.keychainError(errSecAuthFailed)

        XCTAssertFalse(env.appState.copyRunURL(for: macro))
        XCTAssertNil(env.pasteboard.string(forType: .string))
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)

        let launcherOutcome = env.appState.copyRunURLFromLauncher(macro)
        XCTAssertFalse(launcherOutcome.success)

        let url = MacroURLParser.makeRunURL(for: macro, token: MacroURLParser.generateSecretToken())
        env.appState.handleIncomingURL(url)
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
    }

    func testLegacyMigrationFailureShowsToastAndPreservesLegacyEntry() throws {
        let legacyToken = MacroURLParser.generateSecretToken()
        let legacyJSON = """
            {
              "enableURLTriggers": true,
              "urlTriggerSecret": "\(legacyToken)"
            }
            """

        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)

        let env = try makeTestEnvironment(
            initialLegacyPreferencesJSON: legacyJSON,
            secretStore: secretStore
        )

        XCTAssertNil(env.secretStore.storedSecret)
        XCTAssertTrue(env.appState.statusMessage?.contains("Keychain") ?? false)
        // Legacy entry is not prematurely scrubbed when Keychain migration fails
        let savedData = try XCTUnwrap(env.userDefaults.data(forKey: preferencesKey))
        let savedJSON = try XCTUnwrap(String(data: savedData, encoding: .utf8))
        XCTAssertTrue(savedJSON.contains(legacyToken))
    }

    func testSetEnableURLTriggersRevertsAndPersistsError() throws {
        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecInteractionNotAllowed)
        let env = try makeTestEnvironment(secretStore: secretStore)

        XCTAssertFalse(env.appState.setEnableURLTriggers(true))
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        let keychainError = try XCTUnwrap(env.appState.preferencesStore.urlTriggerKeychainError)
        XCTAssertTrue(keychainError.contains("Keychain"))
        XCTAssertFalse(keychainError.contains("OSStatus"))
        XCTAssertFalse(keychainError.contains("\(errSecInteractionNotAllowed)"))

        // Clearing Keychain failure and retrying enables triggers and clears the inline notice
        secretStore.saveError = nil
        XCTAssertTrue(env.appState.retryURLTriggerKeychainAccess())
        XCTAssertTrue(env.appState.preferences.enableURLTriggers)
        XCTAssertNil(env.appState.preferencesStore.urlTriggerKeychainError)
        XCTAssertNotNil(env.secretStore.storedSecret)

        // Turning off clears any error state cleanly
        XCTAssertTrue(env.appState.setEnableURLTriggers(false))
        XCTAssertFalse(env.appState.preferences.enableURLTriggers)
        XCTAssertNil(env.appState.preferencesStore.urlTriggerKeychainError)
    }

    func testDirectEnableURLTriggersRevertsOnKeychainFailure() throws {
        let secretStore = InMemoryURLTriggerSecretStore()
        secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecAuthFailed)
        let env = try makeTestEnvironment(secretStore: secretStore)

        env.appState.preferences.enableURLTriggers = true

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

    func testCopyRunURLDisabledProvidesOpenSettingsAction() throws {
        let macro = Macro(name: "Disabled Global Trigger")
        let env = try makeTestEnvironment(macros: [macro])
        var didOpenPreferences = false
        env.appState.onShowPreferences = {
            didOpenPreferences = true
        }

        XCTAssertFalse(env.appState.copyRunURL(for: macro))
        XCTAssertEqual(env.appState.feedbackStore.statusActionTitle, "Open Settings")
        let action = try XCTUnwrap(env.appState.feedbackStore.statusAction)

        action()

        XCTAssertTrue(didOpenPreferences)
        XCTAssertNil(env.appState.feedbackStore.statusMessage)
        XCTAssertNil(env.appState.feedbackStore.statusActionTitle)
    }

    func testCopyRunURLReportsWhenEnablingMacroTrigger() throws {
        let macro = Macro(name: "Auto Enable Macro", allowURLTrigger: false)
        let env = try makeTestEnvironment(macros: [macro])
        XCTAssertTrue(env.appState.setEnableURLTriggers(true))

        XCTAssertTrue(env.appState.copyRunURL(for: macro))
        XCTAssertTrue(env.appState.macros[0].allowURLTrigger)
        let firstToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(firstToast.contains("Enabled URL trigger"))
        XCTAssertTrue(firstToast.contains(macro.name))

        let enabledMacro = env.appState.macros[0]
        XCTAssertTrue(env.appState.copyRunURL(for: enabledMacro))
        let secondToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertFalse(secondToast.contains("Enabled URL trigger"))
        XCTAssertTrue(secondToast.contains("Copied run URL"))
    }

    func testRegenerateTokenToastUsesConsistentTerminology() throws {
        let env = try makeTestEnvironment(secretStore: InMemoryURLTriggerSecretStore(initialSecret: "initial"))

        XCTAssertTrue(env.appState.regenerateURLTriggerSecret())
        let successToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(successToast.contains("URL trigger token"))
        XCTAssertFalse(successToast.contains("URL trigger secret"))

        env.secretStore.saveError = URLTriggerSecretStoreError.keychainError(errSecReadOnly)
        XCTAssertFalse(env.appState.regenerateURLTriggerSecret())
        let failureToast = try XCTUnwrap(env.appState.statusMessage)
        XCTAssertTrue(failureToast.contains("URL trigger token"))
        XCTAssertFalse(failureToast.contains("URL trigger secret"))
        XCTAssertNotNil(env.appState.preferencesStore.urlTriggerKeychainError)
    }
}
