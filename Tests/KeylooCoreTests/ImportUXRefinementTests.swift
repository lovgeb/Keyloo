import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private final class StubURLTriggerSecretStore: URLTriggerSecretStore {
    var secret: String?

    init(secret: String? = nil) {
        self.secret = secret
    }

    func loadSecret() throws -> String? { secret }
    func saveSecret(_ secret: String) throws { self.secret = secret }
}

final class ImportUXRefinementTests: XCTestCase {
    // MARK: - Requirement 1: Plain-Language Copy

    func testImportModeAndMatchReasonUsePlainLanguage() {
        for mode in MacroImportMode.allCases {
            XCTAssertFalse(mode.displayName.localizedCaseInsensitiveContains("uuid"))
            XCTAssertFalse(mode.displayName.localizedCaseInsensitiveContains("id"))
        }
        XCTAssertEqual(MacroImportMode.importAsCopies.displayName, "Import as Copies")
        XCTAssertEqual(MacroImportMode.restoreBackup.displayName, "Restore Backup")

        let matchReasons: [MacroDuplicateMatchReason] = [.matchingID, .matchingNameAndActionCount]
        for reason in matchReasons {
            XCTAssertFalse(reason.displayName.localizedCaseInsensitiveContains("uuid"))
            XCTAssertFalse(reason.displayName.localizedCaseInsensitiveContains("id"))
        }
        XCTAssertEqual(MacroDuplicateMatchReason.matchingID.displayName, "Same macro")
    }

    // MARK: - Requirement 2: Readable Missing App Names

    func testMissingAppDisplayNamesResolveReadableNamesAndFallbacks() {
        let macro = Macro(
            name: "Cross-App Flow",
            actions: [
                MacroAction(
                    kind: .activateApp(
                        app: AppReference(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"),
                        windowTitle: nil
                    )
                ),
                MacroAction(
                    kind: .typedText(text: "hello"),
                    appScope: AppReference(bundleID: "com.linear.app", name: "Linear")
                ),
                MacroAction(
                    kind: .dockItemClick(itemName: "Notion", targetBundleID: "notion.id")
                ),
                MacroAction(
                    kind: .openURL(urlString: "https://example.com", browserBundleID: "org.mozilla.firefox")
                )
            ],
            startingAppBundleID: "com.figma.Desktop",
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [macro]),
            existingMacros: [],
            installedBundleIDs: []
        )

        XCTAssertEqual(
            plan.missingAppDisplayNames,
            ["Figma", "Firefox", "Linear", "Notes", "Notion", "Slack"]
        )
        for displayName in plan.missingAppDisplayNames {
            XCTAssertFalse(displayName.contains("."))
        }
    }

    func testFallbackAppDisplayNameHandlesBundleIDFormats() {
        XCTAssertEqual(Macro.fallbackAppDisplayName(for: "com.apple.Safari"), "Safari")
        XCTAssertEqual(Macro.fallbackAppDisplayName(for: "com.missing.app"), "Missing")
        XCTAssertEqual(Macro.fallbackAppDisplayName(for: "com.figma.Desktop"), "Figma")
        XCTAssertEqual(Macro.fallbackAppDisplayName(for: "com.acme.code-editor"), "Code Editor")
        XCTAssertEqual(Macro.fallbackAppDisplayName(for: "   "), "Unknown App")
    }

    // MARK: - Requirement 4: User-Facing Import Errors & ByteCountFormatter

    func testBundleTooLargeFormatsHumanReadableMegabytes() {
        let error = MacroStoreError.bundleTooLarge(
            sizeBytes: 12 * 1024 * 1024,
            maxBytes: MacroLimits.maxBundleFileSizeBytes
        )
        let message = error.errorDescription ?? ""
        XCTAssertTrue(message.contains("MB"), "Expected MB size formatting, got: \(message)")
        XCTAssertFalse(message.contains("bytes"), "Raw byte counts should not appear, got: \(message)")
        XCTAssertTrue(
            message.localizedCaseInsensitiveContains("try again"),
            "Expected recovery guidance, got: \(message)"
        )
    }

    func testLoadImportBundleTranslatesMalformedAndMissingFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-import-errors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        // 1. Corrupted JSON
        let badJSONURL = tempDir.appendingPathComponent("corrupted.keyloo")
        try Data("{not valid json".utf8).write(to: badJSONURL)
        XCTAssertThrowsError(try store.loadImportBundle(from: badJSONURL)) { error in
            guard case MacroStoreError.invalidBundleFormat = error else {
                XCTFail("Expected invalidBundleFormat, got \(error)")
                return
            }
            let message = error.localizedDescription
            XCTAssertTrue(message.localizedCaseInsensitiveContains("export"))
            XCTAssertFalse(message.contains("NSCocoaErrorDomain"))
        }

        // 2. Valid JSON missing required keys
        let missingKeysURL = tempDir.appendingPathComponent("missing-keys.keyloo")
        try Data("{\"hello\":\"world\"}".utf8).write(to: missingKeysURL)
        XCTAssertThrowsError(try store.loadImportBundle(from: missingKeysURL)) { error in
            guard case MacroStoreError.invalidBundleFormat = error else {
                XCTFail("Expected invalidBundleFormat, got \(error)")
                return
            }
            let message = error.localizedDescription
            XCTAssertTrue(message.localizedCaseInsensitiveContains("export"))
        }

        // 3. Missing file
        let nonexistentURL = tempDir.appendingPathComponent("does-not-exist.keyloo")
        XCTAssertThrowsError(try store.loadImportBundle(from: nonexistentURL)) { error in
            guard case MacroStoreError.unreadableBundleFile = error else {
                XCTFail("Expected unreadableBundleFile, got \(error)")
                return
            }
            let message = error.localizedDescription
            XCTAssertTrue(message.localizedCaseInsensitiveContains("try again"))
        }
    }

    // MARK: - Requirement 5: Skip-Filtered Keysmith Unsupported Warnings

    func testSkippingKeysmithMacroHidesItsUnsupportedWarnings() throws {
        let json = """
            {
              "macros": [
                {
                  "name": "Macro A",
                  "actions": [
                    { "type": "typedText", "text": "a" },
                    { "type": "browserClick", "selector": "#a" }
                  ]
                },
                {
                  "name": "Macro B",
                  "actions": [
                    { "type": "typedText", "text": "b" },
                    { "type": "customPluginStep", "id": "b" }
                  ]
                }
              ]
            }
            """
        let decoded = try KeysmithImportAdapter.decode(data: Data(json.utf8))
        XCTAssertEqual(decoded.unsupportedActionWarnings.count, 2)
        XCTAssertEqual(decoded.unsupportedActionWarnings[0].sourceMacroIndex, 0)
        XCTAssertEqual(decoded.unsupportedActionWarnings[1].sourceMacroIndex, 1)

        let existingA = Macro(
            name: "Macro A",
            actions: [MacroAction(kind: .typedText(text: "existing"))]
        )

        // When Macro A (index 0) is skipped, only Macro B's warning remains
        let skippedPlan = MacroImporter.prepareImport(
            bundle: decoded.bundle,
            existingMacros: [existingA],
            installedBundleIDs: [],
            mode: .importAsCopies,
            sourceFormat: .keysmith,
            duplicateResolutions: [0: .skip],
            unsupportedActionWarnings: decoded.unsupportedActionWarnings
        )
        XCTAssertEqual(skippedPlan.unsupportedActionWarnings.count, 1)
        XCTAssertEqual(skippedPlan.unsupportedActionWarnings.first?.macroName, "Macro B")

        // When Macro A is un-skipped, both warnings appear again
        let activePlan = MacroImporter.prepareImport(
            bundle: decoded.bundle,
            existingMacros: [existingA],
            installedBundleIDs: [],
            mode: .importAsCopies,
            sourceFormat: .keysmith,
            duplicateResolutions: [0: .keepBoth],
            unsupportedActionWarnings: decoded.unsupportedActionWarnings
        )
        XCTAssertEqual(activePlan.unsupportedActionWarnings.count, 2)
    }

    // MARK: - Requirement 6: Bulk Duplicate Resolution

    func testBulkDuplicateResolutionUpdatesAllDuplicates() {
        let existing = (0..<5).map { idx in
            Macro(
                name: "Dup \(idx)",
                actions: [MacroAction(kind: .typedText(text: "old-\(idx)"))]
            )
        }
        let incomingDuplicates = existing.map { macro in
            Macro(
                id: macro.id,
                name: macro.name,
                actions: [MacroAction(kind: .typedText(text: "new"))]
            )
        }
        let incomingFresh = Macro(name: "Fresh Macro", actions: [MacroAction(kind: .typedText(text: "fresh"))])
        let bundle = MacroExportBundle(macros: incomingDuplicates + [incomingFresh])

        let skipAll = Dictionary(uniqueKeysWithValues: (0..<5).map { ($0, MacroDuplicateResolution.skip) })
        let skipPlan = MacroImporter.prepareImport(
            bundle: bundle,
            existingMacros: existing,
            installedBundleIDs: [],
            duplicateResolutions: skipAll
        )
        XCTAssertEqual(skipPlan.duplicateCount, 5)
        XCTAssertEqual(skipPlan.skipCount, 5)
        XCTAssertEqual(skipPlan.activeImportCount, 1)

        let replaceAll = Dictionary(
            uniqueKeysWithValues: (0..<5).map { ($0, MacroDuplicateResolution.replaceExisting) }
        )
        let replacePlan = MacroImporter.prepareImport(
            bundle: bundle,
            existingMacros: existing,
            installedBundleIDs: [],
            duplicateResolutions: replaceAll
        )
        XCTAssertEqual(replacePlan.replaceCount, 5)
        XCTAssertEqual(replacePlan.activeImportCount, 6)

        let keepAll = Dictionary(uniqueKeysWithValues: (0..<5).map { ($0, MacroDuplicateResolution.keepBoth) })
        let keepPlan = MacroImporter.prepareImport(
            bundle: bundle,
            existingMacros: existing,
            installedBundleIDs: [],
            duplicateResolutions: keepAll
        )
        XCTAssertEqual(keepPlan.skipCount, 0)
        XCTAssertEqual(keepPlan.replaceCount, 0)
        XCTAssertEqual(keepPlan.activeImportCount, 6)
    }

    // MARK: - Requirements 3 & 7: Loading State, Cancel, and Natural Toasts

    @MainActor
    func testImportLoadingStateCancellationAndSingularPluralToasts() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-import-loading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

        let suiteName = "app.keyloo.import.loading.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))

        let slowGate = DispatchSemaphore(value: 0)
        let index = LaunchServicesAppIndex(
            browserURLsProvider: { [] },
            appInfoLoader: { _ in nil },
            appURLResolver: { _ in
                _ = slowGate.wait(timeout: .now() + 2.0)
                return nil
            },
            directoryModDatesProvider: { [] },
            nowProvider: { 1000.0 }
        )
        let runningAppsStore = RunningAppsStore(
            runningAppsProvider: { [] },
            installedAppsProvider: { [] },
            notificationCenter: NotificationCenter()
        )

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            urlTriggerSecretStore: StubURLTriggerSecretStore(),
            launchServicesIndex: index,
            runningAppsStore: runningAppsStore
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            slowGate.signal()
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let slowMacro = Macro(
            name: "Slow Import",
            actions: [
                MacroAction(
                    kind: .activateApp(
                        app: AppReference(bundleID: "com.example.SlowApp", name: "SlowApp"),
                        windowTitle: nil
                    )
                )
            ]
        )
        let slowBundleURL = tempDir.appendingPathComponent("slow-backup.keyloo")
        try persistence.exportBundle(MacroExportBundle(macros: [slowMacro]), to: slowBundleURL)

        // Start async import: loading state should become active immediately
        appState.importBundle(from: slowBundleURL)
        XCTAssertTrue(appState.isPreparingImport)
        XCTAssertEqual(appState.preparingImportSourceName, "slow-backup.keyloo")
        XCTAssertNil(appState.pendingImportPlan)

        // Cancel during loading: clears loading state and leaves pendingImportPlan nil
        appState.cancelPendingImport()
        slowGate.signal()
        XCTAssertFalse(appState.isPreparingImport)
        XCTAssertNil(appState.preparingImportSourceName)
        XCTAssertNil(appState.pendingImportPlan)

        // Give the cancelled worker a moment to wind down and verify plan stays nil
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(appState.pendingImportPlan)

        // Singular import toast
        let singlePlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [Macro(name: "One")]),
            existingMacros: [],
            installedBundleIDs: []
        )
        appState.pendingImportPlan = singlePlan
        appState.confirmPendingImport()
        XCTAssertEqual(appState.statusMessage, "Imported 1 macro")

        // Plural import toast
        let multiPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [Macro(name: "Two"), Macro(name: "Three")]),
            existingMacros: appState.macros,
            installedBundleIDs: []
        )
        appState.pendingImportPlan = multiPlan
        appState.confirmPendingImport()
        XCTAssertEqual(appState.statusMessage, "Imported 2 macros")

        // Singular skipped toast
        let singleSkipPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [Macro(id: appState.macros[0].id, name: "Dup")]),
            existingMacros: appState.macros,
            installedBundleIDs: [],
            duplicateResolutions: [0: .skip]
        )
        appState.pendingImportPlan = singleSkipPlan
        appState.confirmPendingImport()
        XCTAssertEqual(appState.statusMessage, "Skipped 1 macro")
    }
}
