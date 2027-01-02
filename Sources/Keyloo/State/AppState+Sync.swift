import AppKit
import Combine
import Foundation
import KeylooCore

internal struct SyncRuntimeState {
    var coordinator: SyncedMacroStoreCoordinator?
    var syncTask: Task<Void, Never>?
    var isApplyingRemoteSync: Bool = false
}

@MainActor
extension AppState {
    // MARK: - Folder Sync & Rolling Backups

    /// Active library file URL: the synced file when folder sync is configured, or the local Application Support file.
    public var activeLibraryFileURL: URL {
        syncStore.activeSyncFileURL ?? persistence.fileURL
    }

    internal func initializeSyncAndBackups() {
        Publishers.CombineLatest3(
            runner.$isRunning,
            recorder.$isRecording,
            recorder.$isPickingElement
        )
        .sink { [weak self] isRunning, isRecording, isPickingElement in
            guard !isRunning && !isRecording && !isPickingElement else { return }
            Task { @MainActor [weak self] in
                self?.flushDeferredRemoteSyncIfReady()
            }
        }
        .store(in: &cancellables)

        refreshRollingBackups()
        configureSyncFromPreferences()
    }

    internal func handleImmediatePersistenceCompleted() {
        refreshRollingBackups()
        scheduleCoordinatedSyncIfActive()
    }

    public func refreshRollingBackups() {
        syncStore.rollingBackups = persistence.listRollingBackups()
    }

    public func revealActiveStoreInFinder() {
        let targetURL = activeLibraryFileURL
        if FileManager.default.fileExists(atPath: targetURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([targetURL])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([targetURL.deletingLastPathComponent()])
        }
    }

    public func revealRollingBackupsInFinder() {
        let dir = persistence.rollingBackupDirectoryURL
        if FileManager.default.fileExists(atPath: dir.path) {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([persistence.fileURL.deletingLastPathComponent()])
        }
    }

    public func revealCorruptedSyncStateBackupInFinder() {
        guard let backupURL = syncStore.corruptedSyncStateBackupURL else { return }
        if FileManager.default.fileExists(atPath: backupURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([backupURL])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([backupURL.deletingLastPathComponent()])
        }
    }

    public func restoreRollingBackup(from snapshotURL: URL) {
        importBundle(from: snapshotURL, defaultMode: .restoreBackup)
    }

    public func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Sync Folder"
        panel.message = "Select a folder (for example in iCloud Drive or Dropbox) to sync your Keyloo macros."
        panel.prompt = "Use Folder"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if let existingPath = preferences.syncFolderPath, !existingPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: existingPath, isDirectory: true)
        }
        guard panel.runModal() == .OK, let folderURL = panel.url else { return }
        configureSyncFolder(folderURL)
    }

    @discardableResult
    public func configureSyncFolder(_ folderURL: URL) -> Bool {
        do {
            try SyncedMacroStoreCoordinator.validateSyncFolder(folderURL)
        } catch {
            let message = error.localizedDescription
            syncStore.status = .error(message)
            syncStore.lastErrorMessage = message
            showAlert(title: "Cannot Use Sync Folder", message: message)
            return false
        }

        preferences.syncFolderPath = folderURL.path
        preferences.isSyncPaused = false
        startSyncCoordinator(for: folderURL, performInitialSync: true)
        return true
    }

    public func toggleSyncPaused() {
        guard let folderPath = preferences.syncFolderPath, !folderPath.isEmpty else {
            return
        }
        let nextPaused = !preferences.isSyncPaused
        preferences.isSyncPaused = nextPaused
        if nextPaused {
            stopSyncCoordinator()
            syncStore.status = .paused
            syncStore.hasPendingDeferredReload = false
            showToast("Folder sync paused")
        } else {
            let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
            startSyncCoordinator(for: folderURL, performInitialSync: true)
            showToast("Folder sync resumed")
        }
    }

    public func disableSync() {
        stopSyncCoordinator()
        preferences.syncFolderPath = nil
        preferences.isSyncPaused = false
        syncStore.status = .disabled
        syncStore.activeSyncFileURL = nil
        syncStore.lastErrorMessage = nil
        syncStore.corruptedSyncStateBackupURL = nil
        syncStore.hasPendingDeferredReload = false
        if !isPersistenceBlocked {
            persistMacrosImmediately(syncMacroHotkeys: false)
        }
        showToast("Switched back to local storage")
    }

    public func syncNow() {
        guard !isPersistenceBlocked else {
            showToast("Resolve local store recovery before syncing")
            return
        }
        guard let coordinator = syncRuntime.coordinator else {
            if let folderPath = preferences.syncFolderPath, !folderPath.isEmpty, !preferences.isSyncPaused {
                let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
                startSyncCoordinator(for: folderURL, performInitialSync: true)
            }
            return
        }
        runCoordinatedSyncTask(using: coordinator, isRemoteTriggered: false)
    }

    internal func configureSyncFromPreferences() {
        guard let folderPath = preferences.syncFolderPath, !folderPath.isEmpty else {
            stopSyncCoordinator()
            syncStore.status = .disabled
            syncStore.activeSyncFileURL = nil
            return
        }
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        syncStore.activeSyncFileURL = folderURL.appendingPathComponent(SyncedMacroStoreCoordinator.syncFileName)
        if preferences.isSyncPaused {
            stopSyncCoordinator()
            syncStore.status = .paused
            return
        }
        startSyncCoordinator(for: folderURL, performInitialSync: !isPersistenceBlocked)
    }

    internal func scheduleCoordinatedSyncIfActive() {
        guard !syncRuntime.isApplyingRemoteSync,
            !isPersistenceBlocked,
            !preferences.isSyncPaused,
            let coordinator = syncRuntime.coordinator
        else {
            return
        }
        syncStore.status = .syncing
        coordinator.scheduleSync(localMacros: macros, revision: libraryStore.mutationRevision)
    }

    internal func flushPendingSync() {
        guard let coordinator = syncRuntime.coordinator else { return }
        if !isPersistenceBlocked && !preferences.isSyncPaused {
            _ = coordinator.flush()
        }
        stopSyncCoordinator()
    }

    internal func stopSyncCoordinator() {
        syncRuntime.syncTask?.cancel()
        syncRuntime.syncTask = nil
        syncRuntime.coordinator?.stopObserving()
        syncRuntime.coordinator = nil
    }

    internal func flushDeferredRemoteSyncIfReady() {
        guard syncStore.hasPendingDeferredReload,
            !recorder.isRecording,
            !runner.isRunning,
            !recorder.isPickingElement
        else {
            return
        }
        syncStore.hasPendingDeferredReload = false
        guard let coordinator = syncRuntime.coordinator, !preferences.isSyncPaused, !isPersistenceBlocked else {
            return
        }
        runCoordinatedSyncTask(using: coordinator, isRemoteTriggered: true)
    }

    private func startSyncCoordinator(for folderURL: URL, performInitialSync: Bool) {
        stopSyncCoordinator()

        let stateURL = MacroSyncStateStore.defaultStateURL(for: persistence.fileURL)
        let stateStore = MacroSyncStateStore(fileURL: stateURL)
        let coordinator = SyncedMacroStoreCoordinator(
            syncFolderURL: folderURL,
            stateStore: stateStore
        )

        coordinator.setOnRemoteChange { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleRemoteSyncChangeNotification()
            }
        }
        coordinator.setOnSyncCompleted { [weak self] result, snapshot, revision in
            Task { @MainActor [weak self] in
                self?.handleCoordinatedSyncResult(
                    result,
                    snapshot: snapshot,
                    isRemoteTriggered: false,
                    expectedMutationRevision: revision
                )
            }
        }

        syncRuntime.coordinator = coordinator
        syncStore.activeSyncFileURL = coordinator.syncFileURL
        syncStore.lastErrorMessage = nil
        syncStore.corruptedSyncStateBackupURL = nil
        coordinator.startObserving()

        if performInitialSync && !isPersistenceBlocked {
            runCoordinatedSyncTask(using: coordinator, isRemoteTriggered: false)
        } else {
            syncStore.status = .idle
        }
    }

    private func handleRemoteSyncChangeNotification() {
        guard !preferences.isSyncPaused, !isPersistenceBlocked, let coordinator = syncRuntime.coordinator else {
            return
        }
        if recorder.isRecording || runner.isRunning || recorder.isPickingElement {
            syncStore.hasPendingDeferredReload = true
            return
        }
        runCoordinatedSyncTask(using: coordinator, isRemoteTriggered: true)
    }

    private func runCoordinatedSyncTask(
        using coordinator: SyncedMacroStoreCoordinator,
        isRemoteTriggered: Bool
    ) {
        syncRuntime.syncTask?.cancel()
        syncStore.status = .syncing
        let snapshot = macros
        let startRevision = libraryStore.mutationRevision

        syncRuntime.syncTask = Task { [weak self] in
            let outcome: Result<MacroSyncMergeResult, Error> = await Task.detached(priority: .utility) {
                do {
                    let merged =
                        isRemoteTriggered
                        ? try coordinator.pullAndMerge(localMacros: snapshot)
                        : try coordinator.syncNow(localMacros: snapshot)
                    return .success(merged)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, !Task.isCancelled else { return }
            self.handleCoordinatedSyncResult(
                outcome,
                snapshot: snapshot,
                isRemoteTriggered: isRemoteTriggered,
                expectedMutationRevision: startRevision
            )
        }
    }

    private func handleCoordinatedSyncResult(
        _ result: Result<MacroSyncMergeResult, Error>,
        snapshot: [Macro],
        isRemoteTriggered: Bool,
        expectedMutationRevision: UInt64
    ) {
        switch result {
        case .success(let merged):
            syncStore.lastSyncedAt = Date()
            syncStore.lastErrorMessage = nil
            syncStore.corruptedSyncStateBackupURL = nil
            syncStore.status = preferences.isSyncPaused ? .paused : .idle

            if libraryStore.mutationRevision != expectedMutationRevision {
                let reconciled = MacroSyncMerger.reconcileInFlightLocalEdits(
                    snapshot: snapshot,
                    currentLocalMacros: macros,
                    mergedMacros: merged.mergedMacros
                )
                if reconciled != macros {
                    if recorder.isRecording || runner.isRunning || recorder.isPickingElement {
                        syncStore.hasPendingDeferredReload = true
                        return
                    }
                    applyMergedSyncMacros(
                        reconciled,
                        conflictCopies: merged.conflictCopies,
                        isRemoteTriggered: isRemoteTriggered
                    )
                }
                scheduleCoordinatedSyncIfActive()
                return
            }

            if merged.didChangeLocalMacros {
                if recorder.isRecording || runner.isRunning || recorder.isPickingElement {
                    syncStore.hasPendingDeferredReload = true
                    return
                }
                applyMergedSyncMacros(
                    merged.mergedMacros,
                    conflictCopies: merged.conflictCopies,
                    isRemoteTriggered: isRemoteTriggered
                )
            } else if !merged.conflictCopies.isEmpty {
                showToast("Synced with \(merged.conflictCopies.count) conflict copy(s) preserved")
            }

        case .failure(let error):
            let message = error.localizedDescription
            syncStore.lastErrorMessage = message
            syncStore.status = .error(message)
            if case MacroSyncError.corruptedLocalSyncState(_, let backupURL) = error {
                syncStore.corruptedSyncStateBackupURL = backupURL
                showToast("Sync failed: \(message)")
            } else if !isRemoteTriggered {
                showToast("Sync failed: \(message)")
            }
        }
    }

    private func applyMergedSyncMacros(
        _ mergedMacros: [Macro],
        conflictCopies: [Macro],
        isRemoteTriggered: Bool
    ) {
        syncRuntime.isApplyingRemoteSync = true
        defer { syncRuntime.isApplyingRemoteSync = false }

        macros = mergedMacros
        libraryStore.incrementShortcutRevision()
        if let selectedID = selectedMacroID,
            !macros.contains(where: { $0.id == selectedID })
        {
            selectedMacroID = macros.first?.id
        } else if selectedMacroID == nil {
            selectedMacroID = macros.first?.id
        }

        syncMacroHotkeys()
        onStatusIconStateChanged?()

        if !isPersistenceBlocked {
            persistenceWriter.scheduleSave(macros)
        }

        if !conflictCopies.isEmpty {
            showToast("Synced macro library (\(conflictCopies.count) conflict copy(s) preserved)")
        } else if isRemoteTriggered {
            showToast("Updated macro library from sync folder")
        }
    }
}
