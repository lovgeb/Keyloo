import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    // MARK: - Folder Sync & Rolling Backups

    /// Active library file URL: the synced file when folder sync is configured, or the local Application Support file.
    public var activeLibraryFileURL: URL {
        syncStore.activeSyncFileURL ?? persistence.fileURL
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
        guard let coordinator = syncCoordinator else {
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
        guard !isPersistenceBlocked,
            !preferences.isSyncPaused,
            let coordinator = syncCoordinator
        else {
            return
        }
        syncStore.status = .syncing
        coordinator.scheduleSync(localMacros: macros)
    }

    internal func flushPendingSync() {
        guard let coordinator = syncCoordinator else { return }
        if !isPersistenceBlocked && !preferences.isSyncPaused {
            _ = coordinator.flush()
        }
        stopSyncCoordinator()
    }

    internal func stopSyncCoordinator() {
        syncTask?.cancel()
        syncTask = nil
        syncCoordinator?.stopObserving()
        syncCoordinator = nil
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
        guard let coordinator = syncCoordinator, !preferences.isSyncPaused, !isPersistenceBlocked else {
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
        coordinator.setOnSyncCompleted { [weak self] result in
            Task { @MainActor [weak self] in
                self?.handleCoordinatedSyncResult(result, isRemoteTriggered: false)
            }
        }

        syncCoordinator = coordinator
        syncStore.activeSyncFileURL = coordinator.syncFileURL
        syncStore.lastErrorMessage = nil
        coordinator.startObserving()

        if performInitialSync && !isPersistenceBlocked {
            runCoordinatedSyncTask(using: coordinator, isRemoteTriggered: false)
        } else {
            syncStore.status = .idle
        }
    }

    private func handleRemoteSyncChangeNotification() {
        guard !preferences.isSyncPaused, !isPersistenceBlocked, let coordinator = syncCoordinator else {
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
        syncTask?.cancel()
        syncStore.status = .syncing
        let snapshot = macros

        syncTask = Task { [weak self] in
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
            self.handleCoordinatedSyncResult(outcome, isRemoteTriggered: isRemoteTriggered)
        }
    }

    private func handleCoordinatedSyncResult(
        _ result: Result<MacroSyncMergeResult, Error>,
        isRemoteTriggered: Bool
    ) {
        switch result {
        case .success(let merged):
            syncStore.lastSyncedAt = Date()
            syncStore.lastErrorMessage = nil
            syncStore.status = preferences.isSyncPaused ? .paused : .idle

            if merged.didChangeLocalMacros {
                if recorder.isRecording || runner.isRunning || recorder.isPickingElement {
                    syncStore.hasPendingDeferredReload = true
                    return
                }
                applyMergedSyncResult(merged, isRemoteTriggered: isRemoteTriggered)
            } else if !merged.conflictCopies.isEmpty {
                showToast("Synced with \(merged.conflictCopies.count) conflict copy(s) preserved")
            }

        case .failure(let error):
            let message = error.localizedDescription
            syncStore.lastErrorMessage = message
            syncStore.status = .error(message)
            if !isRemoteTriggered {
                showToast("Sync failed: \(message)")
            }
        }
    }

    private func applyMergedSyncResult(_ result: MacroSyncMergeResult, isRemoteTriggered: Bool) {
        isApplyingRemoteSync = true
        defer { isApplyingRemoteSync = false }

        macros = result.mergedMacros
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

        if !result.conflictCopies.isEmpty {
            showToast("Synced macro library (\(result.conflictCopies.count) conflict copy(s) preserved)")
        } else if isRemoteTriggered {
            showToast("Updated macro library from sync folder")
        }
    }
}
