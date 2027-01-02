import AppKit
import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class ResetSafetyAndBackupControlsTests: XCTestCase {
    private func makeTestStoreDirectory() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-reset-backup-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: tempDir)
        }
        return tempDir
    }

    private func makeAppState(
        storeURL: URL,
        pasteboard: NSPasteboard = .withUniqueName()
    ) -> AppState {
        let persistence = MacroStorePersistence(fileURL: storeURL)
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            pasteboard: pasteboard
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
        }
        return appState
    }

    func testResetDefaultsConfirmationMessageIncludesMacroCountUndoAndOverwriteDetails() {
        let singular = AppState.resetDefaultsConfirmationMessage(
            activeMacroCount: 1,
            hasQuarantineBackup: false
        )
        XCTAssertTrue(singular.contains("1 active macro"))
        XCTAssertTrue(singular.contains("undo history"))
        XCTAssertTrue(singular.contains("macros.json"))
        XCTAssertFalse(singular.contains("quarantined backup"))

        let pluralWithBackup = AppState.resetDefaultsConfirmationMessage(
            activeMacroCount: 4,
            hasQuarantineBackup: true
        )
        XCTAssertTrue(pluralWithBackup.contains("4 active macros"))
        XCTAssertTrue(pluralWithBackup.contains("undo history"))
        XCTAssertTrue(pluralWithBackup.contains("macros.json"))
        XCTAssertTrue(pluralWithBackup.contains("quarantined backup"))
    }

    func testResetStoreToStarterDefaultsPreservesQuarantineBackupToastAction() throws {
        let tempDir = try makeTestStoreDirectory()
        let storeURL = tempDir.appendingPathComponent("macros.json")
        try Data("{ invalid json".utf8).write(to: storeURL)

        let appState = makeAppState(storeURL: storeURL)
        XCTAssertTrue(appState.isPersistenceBlocked)
        let quarantineURL = try XCTUnwrap(appState.storeCorruptionBackupURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantineURL.path))

        let customMacro = Macro(name: "Custom Macro Before Reset")
        appState.undoRedo.recordUnchecked(previousState: appState.macros)
        appState.macros = [customMacro]
        XCTAssertTrue(appState.canUndo)

        var revealedURLs: [[URL]] = []
        appState.onRevealFilesInFinder = { urls in
            revealedURLs.append(urls)
        }

        appState.resetStoreToStarterDefaults()

        XCTAssertFalse(appState.isPersistenceBlocked)
        XCTAssertNil(appState.storeCorruptionBackupURL)
        XCTAssertFalse(appState.canUndo)
        XCTAssertEqual(appState.macros.map(\.name), StarterMacros.defaults().map(\.name))
        XCTAssertEqual(appState.feedbackStore.statusMessage, "Reset macro library to starter defaults")
        XCTAssertEqual(appState.feedbackStore.statusActionTitle, "Reveal Backup")

        let toastAction = try XCTUnwrap(appState.feedbackStore.statusAction)
        toastAction()
        XCTAssertEqual(revealedURLs, [[quarantineURL]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantineURL.path))

        let reloaded = try appState.persistence.load()
        XCTAssertEqual(reloaded.map(\.name), StarterMacros.defaults().map(\.name))
    }

    func testResetStoreToStarterDefaultsWithoutQuarantineBackupOmitsRevealAction() throws {
        let tempDir = try makeTestStoreDirectory()
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([Macro(name: "Existing Macro")])

        let appState = makeAppState(storeURL: storeURL)
        XCTAssertFalse(appState.isPersistenceBlocked)
        XCTAssertNil(appState.storeCorruptionBackupURL)

        appState.resetStoreToStarterDefaults()

        XCTAssertEqual(appState.feedbackStore.statusMessage, "Reset macro library to starter defaults")
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
        XCTAssertNil(appState.feedbackStore.statusAction)
    }

    func testRevealMacroStoreAndRollingBackupInFinder() throws {
        let tempDir = try makeTestStoreDirectory()
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([Macro(name: "First Save")])

        let appState = makeAppState(storeURL: storeURL)
        var revealedURLs: [[URL]] = []
        appState.onRevealFilesInFinder = { urls in
            revealedURLs.append(urls)
        }

        // Before a second save, macros.backup.json does not exist yet
        let initialStatus = appState.rollingBackupStatus()
        XCTAssertEqual(initialStatus.url, persistence.rollingBackupURL)
        XCTAssertFalse(initialStatus.exists)
        XCTAssertNil(initialStatus.lastModified)

        appState.revealRollingBackupInFinder()
        XCTAssertTrue(revealedURLs.isEmpty)
        XCTAssertEqual(appState.feedbackStore.statusMessage, "No rolling backup file exists yet")

        // Reveal macros.json selects the store file directly
        appState.revealMacroStoreInFinder()
        XCTAssertEqual(revealedURLs, [[storeURL]])

        // Second save creates macros.backup.json with 0600 permissions
        try persistence.save([Macro(name: "Second Save")])
        let updatedStatus = appState.rollingBackupStatus()
        XCTAssertTrue(updatedStatus.exists)
        XCTAssertNotNil(updatedStatus.lastModified)

        let backupAttrs = try FileManager.default.attributesOfItem(atPath: persistence.rollingBackupURL.path)
        let backupMode = (backupAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(backupMode, 0o600)

        appState.revealRollingBackupInFinder()
        XCTAssertEqual(revealedURLs, [[storeURL], [persistence.rollingBackupURL]])
    }

    func testCopyMacroStorePathWritesStorePathToPasteboard() throws {
        let tempDir = try makeTestStoreDirectory()
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let pasteboard = NSPasteboard.withUniqueName()
        let appState = makeAppState(storeURL: storeURL, pasteboard: pasteboard)

        XCTAssertTrue(appState.copyMacroStorePath())
        XCTAssertEqual(pasteboard.string(forType: .string), storeURL.path)
        XCTAssertEqual(appState.feedbackStore.statusMessage, "Copied macro library path")
    }
}
