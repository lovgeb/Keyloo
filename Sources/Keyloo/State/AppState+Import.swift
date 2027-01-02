import AppKit
import Foundation
import KeylooCore
import UniformTypeIdentifiers

@MainActor
extension AppState {
    public var isPreparingImport: Bool {
        get { libraryStore.isPreparingImport }
        set { libraryStore.isPreparingImport = newValue }
    }

    public var preparingImportSourceName: String? {
        get { libraryStore.preparingImportSourceName }
        set { libraryStore.preparingImportSourceName = newValue }
    }

    public func promptImportBundle() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var allowedTypes: [UTType] = []
        if let keylooType = UTType(filenameExtension: "keyloo") {
            allowedTypes.append(keylooType)
        }
        if let keysmithType = UTType(filenameExtension: "keysmith") {
            allowedTypes.append(keysmithType)
        }
        allowedTypes.append(.json)
        panel.allowedContentTypes = allowedTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importBundle(from: url)
    }

    public func importBundle(from url: URL) {
        importTask?.cancel()
        let requestID = UUID()
        activeImportRequestID = requestID

        let persistence = self.persistence
        let existingMacros = self.macros
        let globalActions = self.globalActionDefinitions
        let sourceName = url.lastPathComponent
        let launchServicesIndex = self.launchServicesIndex
        let cachedInstalledNormalized = Set(
            self.runningAppsStore.allInstalledApps.map { $0.bundleID.lowercased() }
        )

        isPreparingImport = true
        preparingImportSourceName = sourceName
        onShowMainWindow?()

        importTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                () -> Result<(MacroImportPlan, PendingImportContext), Error>? in
                do {
                    let loaded = try persistence.loadImportBundle(from: url)
                    guard !Task.isCancelled else { return nil }

                    let runningIDs = Set(
                        NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                    )
                    var referencedIDs = Set<String>()
                    for macro in loaded.bundle.macros {
                        referencedIDs.formUnion(macro.referencedAppBundleIDs)
                    }

                    var installedIDs = runningIDs
                    for bundleID in referencedIDs.subtracting(runningIDs) {
                        guard !Task.isCancelled else { return nil }
                        if cachedInstalledNormalized.contains(bundleID.lowercased()) {
                            installedIDs.insert(bundleID)
                            continue
                        }
                        if launchServicesIndex.applicationURL(forBundleIdentifier: bundleID) != nil {
                            installedIDs.insert(bundleID)
                        }
                    }
                    guard !Task.isCancelled else { return nil }

                    let allowedBrowsers = launchServicesIndex.registeredWebBrowserBundleIDs()
                    guard !Task.isCancelled else { return nil }

                    let plan = MacroImporter.prepareImport(
                        bundle: loaded.bundle,
                        existingMacros: existingMacros,
                        installedBundleIDs: installedIDs,
                        globalActions: globalActions,
                        allowedBrowserBundleIDs: allowedBrowsers,
                        mode: .importAsCopies,
                        sourceFormat: loaded.sourceFormat,
                        duplicateResolutions: [:],
                        restoreURLTriggerFlags: false,
                        unsupportedActionWarnings: loaded.unsupportedActionWarnings
                    )
                    guard !Task.isCancelled else { return nil }
                    let context = PendingImportContext(
                        loadedBundle: loaded,
                        installedBundleIDs: installedIDs,
                        allowedBrowserBundleIDs: allowedBrowsers,
                        sourceName: sourceName
                    )
                    return .success((plan, context))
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

            guard let self, self.activeImportRequestID == requestID else { return }
            self.activeImportRequestID = nil
            self.importTask = nil
            self.isPreparingImport = false
            self.preparingImportSourceName = nil

            guard !Task.isCancelled, let outcome else { return }
            switch outcome {
            case .success((let plan, let context)):
                self.pendingImportContext = context
                self.pendingImportPlan = plan
                self.pendingImportSourceName = sourceName
                self.onShowMainWindow?()
            case .failure(let error):
                self.showAlert(title: "Import Failed", message: error.localizedDescription)
            }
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
            if skippedCount == 0 {
                showToast("No macros imported")
            } else if skippedCount == 1 {
                showToast("Skipped 1 macro")
            } else {
                showToast("Skipped all \(skippedCount) macros")
            }
        } else if replacedCount > 0 || skippedCount > 0 {
            let addedCount = max(0, activeCount - replacedCount)
            var parts: [String] = []
            if addedCount > 0 { parts.append("imported \(addedCount)") }
            if replacedCount > 0 { parts.append("replaced \(replacedCount)") }
            if skippedCount > 0 { parts.append("skipped \(skippedCount)") }
            let summary = parts.joined(separator: ", ")
            showToast(summary.prefix(1).uppercased() + summary.dropFirst())
        } else {
            let noun = activeCount == 1 ? "macro" : "macros"
            showToast("Imported \(activeCount) \(noun)")
        }
    }

    public func cancelPendingImport() {
        importTask?.cancel()
        importTask = nil
        activeImportRequestID = nil
        isPreparingImport = false
        preparingImportSourceName = nil
        pendingImportPlan = nil
        pendingImportSourceName = nil
        pendingImportContext = nil
        showToast("Import cancelled")
    }
}
