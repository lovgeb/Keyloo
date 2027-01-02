import AppKit
import Foundation
import KeylooCore
import UniformTypeIdentifiers

@MainActor
extension AppState {
    func loadMacros(showSuccessToast: Bool = false) {
        macroLoadTask?.cancel()
        macroLoadGeneration &+= 1
        let loadGeneration = macroLoadGeneration
        let loadHandler = self.macroLoadHandler

        macroLoadTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> MacroStoreLoadResult? in
                guard !Task.isCancelled else { return nil }
                return loadHandler()
            }

            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self,
                !Task.isCancelled,
                self.macroLoadGeneration == loadGeneration,
                let result
            else {
                return
            }
            self.macroLoadTask = nil
            self.applyMacroLoadResult(result, showSuccessToast: showSuccessToast)
        }
    }

    private func applyMacroLoadResult(_ result: MacroStoreLoadResult, showSuccessToast: Bool) {
        let wasInitialLoad = !hasCompletedInitialMacroLoad
        hasCompletedInitialMacroLoad = true
        macros = result.macros
        libraryStore.incrementShortcutRevision()
        selectedMacroID = macros.first?.id
        if result.hadCorruption {
            persistenceWriter.cancelPendingSave()
            libraryStore.isPersistenceBlocked = true
            storeCorruptionBackupURL = result.quarantineBackupURL
            storeSkippedEntryCount = result.skippedEntryCount
        } else {
            clearStoreCorruptionState()
        }
        syncMacroHotkeys()
        onStatusIconStateChanged?()
        if showSuccessToast && !isPersistenceBlocked {
            showToast("Reloaded macro library successfully")
        }
        if wasInitialLoad && !pendingIncomingURLs.isEmpty {
            let queuedURLs = pendingIncomingURLs
            pendingIncomingURLs.removeAll()
            for url in queuedURLs {
                handleIncomingURL(url)
            }
        }
    }

    public func retryLoadMacros() {
        loadMacros(showSuccessToast: true)
    }

    public func exportMacros(_ list: [Macro], suggestedName: String) {
        let targetURL: URL?
        if let provider = exportDestinationURLProvider {
            targetURL = provider(suggestedName)
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(suggestedName).keyloo"
            if let utType = UTType(filenameExtension: "keyloo") {
                panel.allowedContentTypes = [utType]
            }
            targetURL = panel.runModal() == .OK ? panel.url : nil
        }
        guard let url = targetURL else { return }
        exportMacros(list, to: url)
    }

    @discardableResult
    public func exportMacros(_ list: [Macro], to url: URL) -> Task<Void, Never> {
        exportTask?.cancel()
        exportGeneration &+= 1
        let currentGeneration = exportGeneration
        let exportHandler = self.bundleExportHandler
        let bundle = MacroExportBundle(macros: list)
        let exportedCount = list.count

        let task = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> Result<Void, Error>? in
                guard !Task.isCancelled else { return nil }
                do {
                    try exportHandler(bundle, url)
                    guard !Task.isCancelled else { return nil }
                    return .success(())
                } catch {
                    guard !Task.isCancelled else { return nil }
                    return .failure(error)
                }
            }

            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self,
                !Task.isCancelled,
                self.exportGeneration == currentGeneration,
                let outcome
            else {
                return
            }
            self.exportTask = nil
            switch outcome {
            case .success:
                self.showToast("Exported \(exportedCount) macro(s)")
            case .failure(let error):
                self.showAlert(title: "Export Failed", message: error.localizedDescription)
            }
        }
        exportTask = task
        return task
    }

    /// Awaits completion of any in-flight startup or reload macro store task and legacy secret migration.
    public func waitForInitialLoad() async {
        if let loadTask = macroLoadTask {
            await loadTask.value
        }
        if let migrationTask = legacySecretMigrationTask {
            await migrationTask.value
        }
    }

    /// Awaits completion of any in-flight background macro export task.
    public func waitForPendingExport() async {
        if let task = exportTask {
            await task.value
        }
    }
}
