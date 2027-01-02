import Foundation
import Keyloo
import KeylooCore
import XCTest

final class SyncedMacroStoreAndRollingBackupTests: XCTestCase {
    private func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Rolling Backups

    func testRollingBackupsRotatePruneAndRestoreViaImportBundle() throws {
        let rootDir = try makeTempDir(prefix: "keyloo-rolling-backups")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let storeURL = rootDir.appendingPathComponent("macros.json")
        let backupDir = rootDir.appendingPathComponent("backups", isDirectory: true)
        let store = MacroStorePersistence(
            fileURL: storeURL,
            rollingBackupDirectoryURL: backupDir,
            maxRollingBackups: 3
        )

        let macroID = UUID()
        for version in 1...6 {
            let macro = Macro(
                id: macroID,
                name: "Version \(version)",
                actions: [MacroAction(kind: .typedText(text: "payload-\(version)"))],
                allowURLTrigger: true
            )
            try store.save([macro])
        }

        // 6 saves produce 5 rotations, pruned down to the latest 3 snapshots (Versions 5, 4, 3).
        let snapshots = store.listRollingBackups()
        XCTAssertEqual(snapshots.count, 3)

        let restoredNames: [String] = try snapshots.map { snapshot in
            let loaded = try MacroStorePersistence(fileURL: snapshot.url).load()
            return try XCTUnwrap(loaded.first?.name)
        }
        XCTAssertEqual(restoredNames, ["Version 5", "Version 4", "Version 3"])

        // Restoring an older snapshot through loadImportBundle + MacroImporter preserves UUID
        // and keeps allowURLTrigger disabled by default.
        let oldestSnapshot = try XCTUnwrap(snapshots.last)
        let loadedBundle = try store.loadImportBundle(from: oldestSnapshot.url)
        XCTAssertEqual(loadedBundle.sourceFormat, .keyloo)
        XCTAssertEqual(loadedBundle.bundle.macros.count, 1)
        XCTAssertEqual(loadedBundle.bundle.macros[0].id, macroID)
        XCTAssertEqual(loadedBundle.bundle.macros[0].name, "Version 3")

        let currentMacros = try store.load()
        let plan = MacroImporter.prepareImport(
            bundle: loadedBundle.bundle,
            existingMacros: currentMacros,
            installedBundleIDs: [],
            mode: .restoreBackup,
            sourceFormat: loadedBundle.sourceFormat,
            restoreURLTriggerFlags: false
        )
        let applied = MacroImporter.applyImportPlan(plan, to: currentMacros, keepSafeHotkeys: true)
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0].id, macroID)
        XCTAssertEqual(applied[0].name, "Version 3")
        XCTAssertFalse(applied[0].allowURLTrigger)
    }

    // MARK: - Deterministic Merge, Conflict Preservation, and Tombstones

    func testConcurrentEditsToDifferentMacrosMergeCleanlyWithoutConflicts() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(10)
        let t2 = t0.addingTimeInterval(20)

        let macroA = Macro(
            id: UUID(),
            name: "Macro A",
            actions: [MacroAction(kind: .typedText(text: "initial A"))]
        )
        let macroB = Macro(
            id: UUID(),
            name: "Macro B",
            actions: [MacroAction(kind: .typedText(text: "initial B"))]
        )

        var stateMacA = MacroLocalSyncState(deviceID: "mac-a")
        MacroSyncMerger.reconcileLocalMacros([macroA, macroB], state: &stateMacA, now: t0)
        stateMacA.lastSyncedHashes[macroA.id] = MacroSyncMerger.syncContentHash(for: macroA)
        stateMacA.lastSyncedHashes[macroB.id] = MacroSyncMerger.syncContentHash(for: macroB)

        var stateMacB = MacroLocalSyncState(
            deviceID: "mac-b",
            macroMetadata: stateMacA.macroMetadata,
            lastSyncedHashes: stateMacA.lastSyncedHashes
        )

        // Mac A edits Macro A offline at t1.
        var editedMacroA = macroA
        editedMacroA.name = "Macro A (Edited on Mac A)"
        MacroSyncMerger.reconcileLocalMacros([editedMacroA, macroB], state: &stateMacA, now: t1)
        let envelopeFromMacA = MacroSyncMerger.makeEnvelope(
            from: [editedMacroA, macroB],
            state: stateMacA,
            now: t1
        )

        // Mac B edits Macro B offline at t2.
        var editedMacroB = macroB
        editedMacroB.name = "Macro B (Edited on Mac B)"
        let mergeOnMacB = MacroSyncMerger.merge(
            localMacros: [macroA, editedMacroB],
            localState: stateMacB,
            remoteEnvelope: envelopeFromMacA,
            now: t2
        )
        stateMacB = mergeOnMacB.updatedState

        XCTAssertTrue(mergeOnMacB.conflictCopies.isEmpty)
        XCTAssertTrue(mergeOnMacB.didChangeLocalMacros)
        XCTAssertTrue(mergeOnMacB.shouldWriteRemoteEnvelope)
        XCTAssertEqual(mergeOnMacB.mergedMacros.count, 2)
        XCTAssertEqual(
            mergeOnMacB.mergedMacros.first(where: { $0.id == macroA.id })?.name,
            "Macro A (Edited on Mac A)"
        )
        XCTAssertEqual(
            mergeOnMacB.mergedMacros.first(where: { $0.id == macroB.id })?.name,
            "Macro B (Edited on Mac B)"
        )

        // Mac A pulls Mac B's merged envelope and receives Macro B's edit cleanly.
        let mergeOnMacA = MacroSyncMerger.merge(
            localMacros: [editedMacroA, macroB],
            localState: stateMacA,
            remoteEnvelope: mergeOnMacB.mergedEnvelope,
            now: t2.addingTimeInterval(5)
        )
        XCTAssertTrue(mergeOnMacA.conflictCopies.isEmpty)
        XCTAssertEqual(mergeOnMacA.mergedMacros.count, 2)
        XCTAssertEqual(
            mergeOnMacA.mergedMacros.first(where: { $0.id == macroB.id })?.name,
            "Macro B (Edited on Mac B)"
        )
    }

    func testConcurrentEditsToSameMacroKeepNewerRevisionAndPreserveConflictCopy() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(15)
        let t2 = t0.addingTimeInterval(30)

        let sharedID = UUID()
        let baseMacro = Macro(
            id: sharedID,
            name: "Daily Standup",
            actions: [MacroAction(kind: .typedText(text: "base"))],
            keyboardShortcut: Keystroke(key: .s, modifiers: [.control, .option, .command])
        )

        var stateMacA = MacroLocalSyncState(deviceID: "mac-a")
        MacroSyncMerger.reconcileLocalMacros([baseMacro], state: &stateMacA, now: t0)
        stateMacA.lastSyncedHashes[sharedID] = MacroSyncMerger.syncContentHash(for: baseMacro)

        let stateMacB = MacroLocalSyncState(
            deviceID: "mac-b",
            macroMetadata: stateMacA.macroMetadata,
            lastSyncedHashes: stateMacA.lastSyncedHashes
        )

        // Mac A edits at t1 (older).
        var macAVersion = baseMacro
        macAVersion.actions = [MacroAction(kind: .typedText(text: "edit from Mac A"))]
        MacroSyncMerger.reconcileLocalMacros([macAVersion], state: &stateMacA, now: t1)
        let remoteEnvelope = MacroSyncMerger.makeEnvelope(from: [macAVersion], state: stateMacA, now: t1)

        // Mac B edits at t2 (newer).
        var macBVersion = baseMacro
        macBVersion.actions = [MacroAction(kind: .typedText(text: "edit from Mac B"))]
        let mergeResult = MacroSyncMerger.merge(
            localMacros: [macBVersion],
            localState: stateMacB,
            remoteEnvelope: remoteEnvelope,
            now: t2
        )

        XCTAssertEqual(mergeResult.conflictCopies.count, 1)
        XCTAssertEqual(mergeResult.mergedMacros.count, 2)

        let winner = mergeResult.mergedMacros.first(where: { $0.id == sharedID })
        XCTAssertEqual(winner?.actions.first?.kind, .typedText(text: "edit from Mac B"))

        let conflictCopy = mergeResult.conflictCopies[0]
        XCTAssertNotEqual(conflictCopy.id, sharedID)
        XCTAssertTrue(conflictCopy.name.contains("Daily Standup"))
        XCTAssertTrue(conflictCopy.name.contains("Conflict Copy"))
        XCTAssertEqual(conflictCopy.actions.first?.kind, .typedText(text: "edit from Mac A"))
        XCTAssertNil(conflictCopy.keyboardShortcut)
        XCTAssertFalse(conflictCopy.allowURLTrigger)
        XCTAssertTrue(conflictCopy.runLogs.isEmpty)
    }

    func testTombstonePropagatesDeletionAndNewerEditResurrects() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(10)
        let t2 = t0.addingTimeInterval(20)

        let deletedID = UUID()
        let resurrectedID = UUID()
        let macroToDelete = Macro(id: deletedID, name: "Remove Me")
        let macroToResurrect = Macro(id: resurrectedID, name: "Keep Me")

        var stateMacA = MacroLocalSyncState(deviceID: "mac-a")
        MacroSyncMerger.reconcileLocalMacros([macroToDelete, macroToResurrect], state: &stateMacA, now: t0)
        stateMacA.lastSyncedHashes[deletedID] = MacroSyncMerger.syncContentHash(for: macroToDelete)
        stateMacA.lastSyncedHashes[resurrectedID] = MacroSyncMerger.syncContentHash(for: macroToResurrect)

        let stateMacB = MacroLocalSyncState(
            deviceID: "mac-b",
            macroMetadata: stateMacA.macroMetadata,
            lastSyncedHashes: stateMacA.lastSyncedHashes
        )

        // Mac A deletes both macros at t1.
        MacroSyncMerger.reconcileLocalMacros([], state: &stateMacA, now: t1)
        XCTAssertEqual(stateMacA.tombstones.count, 2)
        let remoteEnvelope = MacroSyncMerger.makeEnvelope(from: [], state: stateMacA, now: t1)

        // Mac B did not touch `macroToDelete`, but edited `macroToResurrect` at t2 > t1.
        var editedKeepMe = macroToResurrect
        editedKeepMe.name = "Keep Me (Edited Later)"
        let mergeOnMacB = MacroSyncMerger.merge(
            localMacros: [macroToDelete, editedKeepMe],
            localState: stateMacB,
            remoteEnvelope: remoteEnvelope,
            now: t2
        )

        XCTAssertEqual(mergeOnMacB.mergedMacros.map(\.id), [resurrectedID])
        XCTAssertEqual(mergeOnMacB.mergedMacros.first?.name, "Keep Me (Edited Later)")
        XCTAssertNotNil(mergeOnMacB.updatedState.tombstones[deletedID])
        XCTAssertNil(mergeOnMacB.updatedState.tombstones[resurrectedID])
    }

    // MARK: - Device-Local Isolation, Sanitization, Coordinated I/O, and Corruption Isolation

    func testSyncExcludesRunLogsGatesURLTriggersAndSanitizesSensitivePayloads() throws {
        let syncFolder = try makeTempDir(prefix: "keyloo-sync-folder")
        let macALocal = try makeTempDir(prefix: "keyloo-mac-a")
        let macBLocal = try makeTempDir(prefix: "keyloo-mac-b")
        defer {
            try? FileManager.default.removeItem(at: syncFolder)
            try? FileManager.default.removeItem(at: macALocal)
            try? FileManager.default.removeItem(at: macBLocal)
        }

        let coordinatorA = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: macALocal.appendingPathComponent("sync-state.json")),
            debounceInterval: 0.05
        )
        let coordinatorB = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: macBLocal.appendingPathComponent("sync-state.json")),
            debounceInterval: 0.05
        )

        let sensitiveTarget = AXElementTarget(
            role: "AXTextField",
            title: "Password",
            valuePreview: "secret-ax-value-preview"
        )
        let macroOnMacA = Macro(
            id: UUID(),
            name: "URL Triggered Secret Macro",
            actions: [
                MacroAction(kind: .pasteText(text: "secret-clipboard-token", strategy: .currentClipboard)),
                MacroAction(
                    kind: .systemClick(
                        button: .left,
                        clickCount: 1,
                        modifiers: [],
                        strategy: .accessibilityElement,
                        elementTarget: sensitiveTarget,
                        windowRelative: nil,
                        screenPoint: nil,
                        originalWindowSize: nil
                    )
                )
            ],
            allowURLTrigger: true,
            runLogs: [
                MacroRunLog(durationSeconds: 0.5, succeeded: true, executedActionCount: 2)
            ]
        )

        _ = try coordinatorA.syncNow(localMacros: [macroOnMacA])

        // Raw synced file on disk must not contain clipboard text, AX valuePreview, runLogs, or allowURLTrigger: true.
        let rawSyncedText = try String(contentsOf: coordinatorA.syncFileURL, encoding: .utf8)
        XCTAssertFalse(rawSyncedText.contains("secret-clipboard-token"))
        XCTAssertFalse(rawSyncedText.contains("secret-ax-value-preview"))

        let remoteEnvelope = try XCTUnwrap(try coordinatorA.readRemoteEnvelope())
        XCTAssertEqual(remoteEnvelope.records.count, 1)
        XCTAssertFalse(remoteEnvelope.records[0].macro.allowURLTrigger)
        XCTAssertTrue(remoteEnvelope.records[0].macro.runLogs.isEmpty)

        // Mac B pulls the new macro: allowURLTrigger MUST be false and runLogs empty.
        let pullOnMacB = try coordinatorB.pullAndMerge(localMacros: [])
        XCTAssertEqual(pullOnMacB.mergedMacros.count, 1)
        XCTAssertEqual(pullOnMacB.mergedMacros[0].id, macroOnMacA.id)
        XCTAssertFalse(pullOnMacB.mergedMacros[0].allowURLTrigger)
        XCTAssertTrue(pullOnMacB.mergedMacros[0].runLogs.isEmpty)

        // If Mac B opts into allowURLTrigger locally and logs a run, subsequent remote edits preserve local state.
        var macBLocalMacro = pullOnMacB.mergedMacros[0]
        macBLocalMacro.allowURLTrigger = true
        macBLocalMacro.appendRunLog(MacroRunLog(durationSeconds: 1.2, succeeded: true, executedActionCount: 2))

        var updatedOnMacA = macroOnMacA
        updatedOnMacA.name = "Renamed on Mac A"
        _ = try coordinatorA.syncNow(
            localMacros: [updatedOnMacA],
            now: Date().addingTimeInterval(10)
        )

        let secondPullOnMacB = try coordinatorB.pullAndMerge(
            localMacros: [macBLocalMacro],
            now: Date().addingTimeInterval(20)
        )
        XCTAssertEqual(secondPullOnMacB.mergedMacros.count, 1)
        XCTAssertEqual(secondPullOnMacB.mergedMacros[0].name, "Renamed on Mac A")
        XCTAssertTrue(secondPullOnMacB.mergedMacros[0].allowURLTrigger)
        XCTAssertEqual(secondPullOnMacB.mergedMacros[0].runLogs.count, 1)
    }

    func testCoordinatedWriteNotifiesExternalFilePresenterAndIsolatesCorruptedRemoteFile() throws {
        let syncFolder = try makeTempDir(prefix: "keyloo-presenter")
        let macALocal = try makeTempDir(prefix: "keyloo-presenter-a")
        let macBLocal = try makeTempDir(prefix: "keyloo-presenter-b")
        defer {
            try? FileManager.default.removeItem(at: syncFolder)
            try? FileManager.default.removeItem(at: macALocal)
            try? FileManager.default.removeItem(at: macBLocal)
        }

        let coordinatorA = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: macALocal.appendingPathComponent("sync-state.json")),
            debounceInterval: 0.05
        )
        let coordinatorB = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: macBLocal.appendingPathComponent("sync-state.json")),
            debounceInterval: 0.05
        )

        let initialMacro = Macro(name: "Initial Sync")
        _ = try coordinatorA.syncNow(localMacros: [initialMacro])
        _ = try coordinatorB.pullAndMerge(localMacros: [])

        let remoteChangeExpectation = expectation(description: "NSFilePresenter observes external coordinated write")
        remoteChangeExpectation.assertForOverFulfill = false
        coordinatorB.setOnRemoteChange {
            remoteChangeExpectation.fulfill()
        }
        coordinatorB.startObserving()
        defer { coordinatorB.stopObserving() }

        let updatedMacro = Macro(id: initialMacro.id, name: "Updated via Coordinated Write")
        _ = try coordinatorA.syncNow(
            localMacros: [updatedMacro],
            now: Date().addingTimeInterval(5)
        )

        wait(for: [remoteChangeExpectation], timeout: 3.0)

        let mergedOnB = try coordinatorB.pullAndMerge(
            localMacros: [initialMacro],
            now: Date().addingTimeInterval(10)
        )
        XCTAssertEqual(mergedOnB.mergedMacros.first?.name, "Updated via Coordinated Write")

        // Malformed remote JSON must throw corruptedRemoteEnvelope and never overwrite the remote file.
        let brokenJSON = "{ corrupted sync envelope"
        try Data(brokenJSON.utf8).write(to: coordinatorB.syncFileURL, options: [.atomic])

        XCTAssertThrowsError(try coordinatorB.pullAndMerge(localMacros: mergedOnB.mergedMacros)) { error in
            guard case MacroSyncError.corruptedRemoteEnvelope = error else {
                XCTFail("Expected corruptedRemoteEnvelope, got \(error)")
                return
            }
        }
        XCTAssertEqual(try String(contentsOf: coordinatorB.syncFileURL, encoding: .utf8), brokenJSON)
    }

    // MARK: - In-Flight Local Edit Survival

    func testReconcileInFlightLocalEditsPreservesLocalMutationsAndRemoteAdditions() {
        let editedID = UUID()
        let deletedID = UUID()
        let untouchedID = UUID()
        let addedLocalID = UUID()
        let addedRemoteID = UUID()

        let snapEdited = Macro(id: editedID, name: "Original Edited")
        let snapDeleted = Macro(id: deletedID, name: "Deleted In Flight")
        let snapUntouched = Macro(id: untouchedID, name: "Untouched Original")

        var inFlightEdited = snapEdited
        inFlightEdited.name = "Edited While Sync In Flight"
        let inFlightAdded = Macro(id: addedLocalID, name: "Added While Sync In Flight")

        var remoteUpdatedUntouched = snapUntouched
        remoteUpdatedUntouched.name = "Updated From Remote"
        let remoteAdded = Macro(id: addedRemoteID, name: "Added From Remote")

        let reconciled = MacroSyncMerger.reconcileInFlightLocalEdits(
            snapshot: [snapEdited, snapDeleted, snapUntouched],
            currentLocalMacros: [inFlightEdited, snapUntouched, inFlightAdded],
            mergedMacros: [snapEdited, snapDeleted, remoteUpdatedUntouched, remoteAdded]
        )

        XCTAssertEqual(reconciled.map(\.id), [editedID, untouchedID, addedLocalID, addedRemoteID])
        XCTAssertEqual(reconciled.first(where: { $0.id == editedID })?.name, "Edited While Sync In Flight")
        XCTAssertEqual(reconciled.first(where: { $0.id == untouchedID })?.name, "Updated From Remote")
        XCTAssertEqual(reconciled.first(where: { $0.id == addedLocalID })?.name, "Added While Sync In Flight")
        XCTAssertEqual(reconciled.first(where: { $0.id == addedRemoteID })?.name, "Added From Remote")
        XCTAssertNil(reconciled.first(where: { $0.id == deletedID }))
    }

    @MainActor
    func testAppStateInFlightLocalEditSurvivesAsyncSyncCompletion() async throws {
        let rootDir = try makeTempDir(prefix: "keyloo-inflight-appstate")
        let syncFolder = try makeTempDir(prefix: "keyloo-inflight-sync")
        let remoteStateDir = try makeTempDir(prefix: "keyloo-inflight-remote")
        let suiteName = "com.keyloo.tests.sync.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: rootDir)
            try? FileManager.default.removeItem(at: syncFolder)
            try? FileManager.default.removeItem(at: remoteStateDir)
        }

        // Seed the remote sync folder with a macro from another Mac.
        let remoteMacro = Macro(name: "From Remote Mac")
        let remoteCoordinator = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: remoteStateDir.appendingPathComponent("sync-state.json")),
            debounceInterval: 0.05
        )
        _ = try remoteCoordinator.syncNow(localMacros: [remoteMacro])

        // Prepare local AppState with a local macro.
        let localMacro = Macro(name: "Local Original")
        let storeURL = rootDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([localMacro])

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults
        )
        defer {
            appState.disableSync()
            appState.persistenceWriter.cancelPendingSave()
        }

        let initialRevision = appState.libraryStore.mutationRevision
        XCTAssertTrue(appState.configureSyncFolder(syncFolder))

        // Immediately perform a local edit while the initial async sync task is in flight.
        appState.macros[0].name = "Local In-Flight Edit"
        XCTAssertGreaterThan(appState.libraryStore.mutationRevision, initialRevision)

        // Wait for both the initial sync and any follow-up sync pass to complete.
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if appState.syncStore.status == .idle,
                appState.macros.contains(where: { $0.id == remoteMacro.id })
            {
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        appState.flushPendingPersistence()

        XCTAssertEqual(
            appState.macros.first(where: { $0.id == localMacro.id })?.name,
            "Local In-Flight Edit"
        )
        XCTAssertTrue(appState.macros.contains(where: { $0.id == remoteMacro.id }))

        let finalEnvelope = try XCTUnwrap(try remoteCoordinator.readRemoteEnvelope())
        XCTAssertEqual(
            finalEnvelope.records.first(where: { $0.macro.id == localMacro.id })?.macro.name,
            "Local In-Flight Edit"
        )
    }

    // MARK: - Corrupted Sync State Quarantine & POSIX Security Hardening

    func testCorruptedSyncStateIsQuarantinedAndSurfacesActionableError() throws {
        let syncFolder = try makeTempDir(prefix: "keyloo-corrupt-state-sync")
        let localDir = try makeTempDir(prefix: "keyloo-corrupt-state-local")
        defer {
            try? FileManager.default.removeItem(at: syncFolder)
            try? FileManager.default.removeItem(at: localDir)
        }

        let stateURL = localDir.appendingPathComponent("sync-state.json")
        let stateStore = MacroSyncStateStore(fileURL: stateURL)
        let coordinator = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: stateStore,
            debounceInterval: 0.05
        )

        let macro = Macro(name: "Deleted Macro")
        _ = try coordinator.syncNow(localMacros: [macro])

        // Corrupt sync-state.json so tombstones/lastSyncedHashes cannot be decoded.
        let brokenState = "{ truncated-sync-state"
        try Data(brokenState.utf8).write(to: stateURL, options: [.atomic])

        var capturedBackupURL: URL?
        XCTAssertThrowsError(try coordinator.pullAndMerge(localMacros: [])) { error in
            guard case MacroSyncError.corruptedLocalSyncState(_, let backupURL) = error else {
                XCTFail("Expected corruptedLocalSyncState, got \(error)")
                return
            }
            capturedBackupURL = backupURL
        }

        let backupURL = try XCTUnwrap(capturedBackupURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertTrue(backupURL.lastPathComponent.hasPrefix("sync-state.corrupted-"))
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), brokenState)

        let backupAttrs = try FileManager.default.attributesOfItem(atPath: backupURL.path)
        let backupMode = (backupAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(backupMode.map { $0 & 0o777 }, 0o600)
    }

    func testSyncedEnvelopeUses0600PermissionsRejectsSymlinksAndHandlesFailedWrite() throws {
        let syncFolder = try makeTempDir(prefix: "keyloo-posix-sync")
        let localDir = try makeTempDir(prefix: "keyloo-posix-local")
        let externalDir = try makeTempDir(prefix: "keyloo-posix-external")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: syncFolder.path)
            try? FileManager.default.removeItem(at: syncFolder)
            try? FileManager.default.removeItem(at: localDir)
            try? FileManager.default.removeItem(at: externalDir)
        }

        let stateURL = localDir.appendingPathComponent("sync-state.json")
        let coordinator = SyncedMacroStoreCoordinator(
            syncFolderURL: syncFolder,
            stateStore: MacroSyncStateStore(fileURL: stateURL),
            debounceInterval: 0.05
        )

        let macro = Macro(name: "Hardened Sync Macro")
        _ = try coordinator.syncNow(localMacros: [macro])

        let syncAttrs = try FileManager.default.attributesOfItem(atPath: coordinator.syncFileURL.path)
        let syncMode = (syncAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(syncMode.map { $0 & 0o777 }, 0o600)

        let stateAttrs = try FileManager.default.attributesOfItem(atPath: stateURL.path)
        let stateMode = (stateAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(stateMode.map { $0 & 0o777 }, 0o600)

        // Symlinked sync folder must be rejected.
        let folderSymlink = externalDir.appendingPathComponent("symlinked-sync-folder")
        try FileManager.default.createSymbolicLink(at: folderSymlink, withDestinationURL: syncFolder)
        XCTAssertThrowsError(try SyncedMacroStoreCoordinator.validateSyncFolder(folderSymlink)) { error in
            guard case MacroSyncError.unsupportedSyncFileType = error else {
                XCTFail("Expected unsupportedSyncFileType for symlink folder, got \(error)")
                return
            }
        }

        // Symlinked sync file must be rejected on read and write.
        let externalTarget = externalDir.appendingPathComponent("target.json")
        try Data("{}".utf8).write(to: externalTarget, options: [.atomic])
        try FileManager.default.removeItem(at: coordinator.syncFileURL)
        try FileManager.default.createSymbolicLink(at: coordinator.syncFileURL, withDestinationURL: externalTarget)

        XCTAssertThrowsError(try coordinator.readRemoteEnvelope()) { error in
            guard case MacroSyncError.unsupportedSyncFileType = error else {
                XCTFail("Expected unsupportedSyncFileType on symlink read, got \(error)")
                return
            }
        }
        XCTAssertThrowsError(try coordinator.syncNow(localMacros: [macro])) { error in
            guard case MacroSyncError.unsupportedSyncFileType = error else {
                XCTFail("Expected unsupportedSyncFileType on symlink write, got \(error)")
                return
            }
        }
    }
}
