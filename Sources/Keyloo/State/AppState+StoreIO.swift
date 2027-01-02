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
        let persistenceWriter = self.persistenceWriter
        let shouldFlushPendingWrites = hasCompletedInitialMacroLoad && !isPersistenceBlocked

        macroLoadTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> MacroStoreLoadResult? in
                guard !Task.isCancelled else { return nil }
                if shouldFlushPendingWrites {
                    _ = persistenceWriter.flush()
                    guard !Task.isCancelled else { return nil }
                }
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

        var mergedMacros = result.macros
        var hasStartupCreatedMacros = false
        if wasInitialLoad && !pendingStartupCreatedMacros.isEmpty {
            let startupCreated = pendingStartupCreatedMacros
            pendingStartupCreatedMacros.removeAll()
            let loadedIDs = Set(result.macros.map(\.id))
            let missingCreated = startupCreated.filter { !loadedIDs.contains($0.id) }
            if !missingCreated.isEmpty {
                mergedMacros = missingCreated + result.macros
                hasStartupCreatedMacros = true
            }
        }

        macros = mergedMacros
        libraryStore.incrementShortcutRevision()
        if let currentSelectedID = selectedMacroID,
            macros.contains(where: { $0.id == currentSelectedID })
        {
            selectedMacroID = currentSelectedID
        } else {
            selectedMacroID = macros.first?.id
        }
        if result.hadCorruption {
            persistenceWriter.cancelPendingSave()
            libraryStore.isPersistenceBlocked = true
            storeCorruptionBackupURL = result.quarantineBackupURL
            storeSkippedEntryCount = result.skippedEntryCount
        } else {
            clearStoreCorruptionState()
            if hasStartupCreatedMacros {
                persistMacros(syncMacroHotkeys: false)
            }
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

    public func updatePendingImportOptions(
        mode: MacroImportMode,
        duplicateResolutions: [Int: MacroDuplicateResolution],
        restoreURLTriggerFlags: Bool
    ) {
        guard let context = pendingImportContext else { return }
        let effectiveMode: MacroImportMode = (context.loadedBundle.sourceFormat == .keyloo) ? mode : .importAsCopies
        let effectiveRestoreURL =
            (effectiveMode == .restoreBackup && context.loadedBundle.sourceFormat == .keyloo)
            ? restoreURLTriggerFlags
            : false
        let updatedPlan = MacroImporter.prepareImport(
            bundle: context.loadedBundle.bundle,
            existingMacros: macros,
            installedBundleIDs: context.installedBundleIDs,
            globalActions: globalActionDefinitions,
            allowedBrowserBundleIDs: context.allowedBrowserBundleIDs,
            mode: effectiveMode,
            sourceFormat: context.loadedBundle.sourceFormat,
            duplicateResolutions: duplicateResolutions,
            restoreURLTriggerFlags: effectiveRestoreURL,
            unsupportedActionWarnings: context.loadedBundle.unsupportedActionWarnings
        )
        pendingImportPlan = updatedPlan
    }

    public func confirmPendingImport(keepSafeHotkeys: Bool = true) {
        guard hasCompletedInitialMacroLoad else {
            showToast("Macro library is still loading; please try again")
            return
        }
        guard let plan = pendingImportPlan else { return }
        pendingImportPlan = nil
        pendingImportSourceName = nil
        pendingImportContext = nil

        let previous = macros
        let next = MacroImporter.applyImportPlan(plan, to: previous, keepSafeHotkeys: keepSafeHotkeys)
        let activeCount = plan.activeImportCount
        let replacedCount = plan.replaceCount
        let skippedCount = plan.skipCount

        if next != previous {
            let shortcutsChanged =
                plan.importedMacros.contains { $0.keyboardShortcut != nil }
                || replacedCount > 0
            undoRedo.recordUnchecked(previousState: previous)
            macros = next
            if shortcutsChanged {
                libraryStore.incrementShortcutRevision()
            }
            persistMacros(syncMacroHotkeys: shortcutsChanged)
        }

        if let firstActiveID = plan.items.first(where: { $0.resolution != .skip })?.macro.id
            ?? plan.importedMacros.first?.id
        {
            selectedMacroID = firstActiveID
        }

        if activeCount == 0 {
            showToast("Skipped all \(skippedCount) macro(s)")
        } else if replacedCount > 0 || skippedCount > 0 {
            let addedCount = max(0, activeCount - replacedCount)
            var parts: [String] = []
            if addedCount > 0 { parts.append("imported \(addedCount)") }
            if replacedCount > 0 { parts.append("replaced \(replacedCount)") }
            if skippedCount > 0 { parts.append("skipped \(skippedCount)") }
            let summary = parts.joined(separator: ", ")
            showToast(summary.prefix(1).uppercased() + summary.dropFirst())
        } else {
            showToast("Imported \(activeCount) macro(s)")
        }
    }

    public func cancelPendingImport() {
        importTask?.cancel()
        pendingImportPlan = nil
        pendingImportSourceName = nil
        pendingImportContext = nil
        showToast("Import cancelled")
    }
}
