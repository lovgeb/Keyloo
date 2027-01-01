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
    var deleteError: Error?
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

    func deleteSecret() throws {
        if let deleteError {
            throw deleteError
        }
        storedSecret = nil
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
           let savedJSON = String(data: savedData, encoding: .utf8) {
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
        XCTAssertTrue(MacroRecorder.isConcealedOrTransientPasteboard(env.pasteboard))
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
}
