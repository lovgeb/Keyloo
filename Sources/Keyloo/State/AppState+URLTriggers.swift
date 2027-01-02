import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    func migrateLegacyURLTriggerSecretIfNeeded(_ trimmedSecret: String) {
        let coordinator = self.urlTriggerSecretCoordinator
        let startGeneration = coordinator.currentGeneration

        legacySecretMigrationTask?.cancel()
        legacySecretMigrationTask = Task { @MainActor [weak self] in
            let outcome = await coordinator.migrateLegacySecret(
                trimmedSecret,
                expectedGeneration: startGeneration
            )
            guard let self else { return }
            if coordinator.currentGeneration == startGeneration {
                self.legacySecretMigrationTask = nil
            }
            guard !Task.isCancelled, coordinator.currentGeneration == startGeneration else {
                return
            }

            switch outcome {
            case .success(let effectiveSecret):
                self.cachedURLTriggerSecret = effectiveSecret
                self.savePreferences(self.preferences)
            case .superseded:
                return
            case .failure(let error):
                self.showToast(
                    "Failed to migrate URL trigger secret to Keychain: \(error.localizedDescription)"
                )
            }
        }
    }

    @discardableResult
    public func regenerateURLTriggerSecret() async -> Bool {
        let coordinator = self.urlTriggerSecretCoordinator
        let targetGeneration = coordinator.advanceGeneration()
        cachedURLTriggerSecret = nil

        let previousMigration = legacySecretMigrationTask
        legacySecretMigrationTask?.cancel()
        legacySecretMigrationTask = nil

        let previousPrefsEnsure = preferencesEnsureSecretTask
        preferencesEnsureSecretTask?.cancel()
        preferencesEnsureSecretTask = nil

        let previousEnsure = inFlightEnsureSecretTask
        inFlightEnsureSecretTask?.cancel()
        inFlightEnsureSecretTask = nil

        let previousLoad = inFlightLoadSecretTask
        inFlightLoadSecretTask?.cancel()
        inFlightLoadSecretTask = nil

        let previousRegenerate = inFlightRegenerateSecretTask
        inFlightRegenerateSecretTask?.cancel()
        inFlightRegenerateSecretTask = nil

        let hadPendingMigration = previousMigration != nil
        let newSecret = MacroURLParser.generateSecretToken()

        let task = Task<Bool, Never> { @MainActor [weak self] in
            if let previousMigration {
                await previousMigration.value
            }
            if let previousPrefsEnsure {
                await previousPrefsEnsure.value
            }
            if let previousEnsure {
                _ = await previousEnsure.value
            }
            if let previousLoad {
                _ = await previousLoad.value
            }
            if let previousRegenerate {
                _ = await previousRegenerate.value
            }

            guard let self else { return false }
            guard !Task.isCancelled, coordinator.currentGeneration == targetGeneration else {
                return false
            }

            let outcome = await coordinator.saveRegeneratedSecret(
                newSecret,
                expectedGeneration: targetGeneration
            )

            if coordinator.currentGeneration == targetGeneration {
                self.inFlightRegenerateSecretTask = nil
            }

            guard !Task.isCancelled, coordinator.currentGeneration == targetGeneration else {
                return false
            }

            switch outcome {
            case .success(let savedSecret):
                self.cachedURLTriggerSecret = savedSecret
                if hadPendingMigration {
                    self.savePreferences(self.preferences)
                }
                self.showToast("Regenerated URL trigger secret; existing links must be re-copied")
                return true
            case .superseded:
                return false
            case .failure(let error):
                self.showToast("Failed to save URL trigger secret to Keychain: \(error.localizedDescription)")
                return false
            }
        }
        inFlightRegenerateSecretTask = task
        return await task.value
    }

    @discardableResult
    func ensureURLTriggerSecret() async -> String? {
        if let migrationTask = legacySecretMigrationTask {
            await migrationTask.value
        }

        if let cached = cachedURLTriggerSecret, !cached.isEmpty {
            return cached
        }

        if let inFlight = inFlightEnsureSecretTask {
            return await inFlight.value
        }

        let coordinator = self.urlTriggerSecretCoordinator
        let startGeneration = coordinator.currentGeneration

        let task = Task<String?, Never> { @MainActor [weak self] in
            let outcome = await coordinator.ensureSecret(expectedGeneration: startGeneration)

            guard let self else { return nil }
            if coordinator.currentGeneration == startGeneration {
                self.inFlightEnsureSecretTask = nil
            }
            guard !Task.isCancelled, coordinator.currentGeneration == startGeneration else {
                return nil
            }

            switch outcome {
            case .success(let secret):
                self.cachedURLTriggerSecret = secret
                return secret
            case .superseded:
                return nil
            case .failure(let error):
                self.showToast("Failed to access URL trigger secret in Keychain: \(error.localizedDescription)")
                return nil
            }
        }
        inFlightEnsureSecretTask = task
        return await task.value
    }

    private func loadURLTriggerSecretOffMainThread() async -> Result<String?, Error> {
        if let migrationTask = legacySecretMigrationTask {
            await migrationTask.value
        }

        if let cached = cachedURLTriggerSecret, !cached.isEmpty {
            return .success(cached)
        }

        if let inFlight = inFlightLoadSecretTask {
            return await inFlight.value
        }

        let coordinator = self.urlTriggerSecretCoordinator
        let startGeneration = coordinator.currentGeneration

        let task = Task<Result<String?, Error>, Never> { @MainActor [weak self] in
            let outcome = await coordinator.loadSecret(expectedGeneration: startGeneration)

            guard let self else { return .success(nil) }
            if coordinator.currentGeneration == startGeneration {
                self.inFlightLoadSecretTask = nil
            }
            guard !Task.isCancelled, coordinator.currentGeneration == startGeneration else {
                return .success(nil)
            }

            switch outcome {
            case .success(let stored):
                if let stored, !stored.isEmpty {
                    self.cachedURLTriggerSecret = stored
                }
                return .success(stored)
            case .superseded:
                return .success(nil)
            case .failure(let error):
                return .failure(error)
            }
        }
        inFlightLoadSecretTask = task
        return await task.value
    }

    public func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "keyloo" || ext == "keysmith" || ext == "json" {
                importBundle(from: url)
                return
            }
        }

        guard preferences.enableURLTriggers else {
            showToast("Blocked keyloo:// URL — enable URL triggers in Settings first")
            return
        }

        guard let command = MacroURLParser.parse(url) else {
            showToast("Rejected invalid or unauthorized keyloo:// URL")
            return
        }

        guard hasCompletedInitialMacroLoad else {
            pendingIncomingURLs.append(url)
            return
        }

        if let cachedSecret = cachedURLTriggerSecret, !cachedSecret.isEmpty {
            completeIncomingURLCommand(command, storedSecret: cachedSecret)
            return
        }

        let taskID = UUID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingURLTriggerTasks.removeValue(forKey: taskID) }

            let outcome = await self.loadURLTriggerSecretOffMainThread()
            switch outcome {
            case .failure(let error):
                self.showToast("Failed to read URL trigger secret from Keychain: \(error.localizedDescription)")
            case .success(let storedSecret):
                guard let storedSecret, !storedSecret.isEmpty else {
                    self.showToast("Rejected keyloo:// URL with invalid token")
                    return
                }
                self.completeIncomingURLCommand(command, storedSecret: storedSecret)
            }
        }
        pendingURLTriggerTasks[taskID] = task
    }

    private func completeIncomingURLCommand(_ command: MacroURLCommand, storedSecret: String) {
        guard MacroURLParser.constantTimeEquals(command.token, storedSecret) else {
            showToast("Rejected keyloo:// URL with invalid token")
            return
        }

        guard let macro = macros.first(where: { $0.id == command.macroID }) else {
            showToast("Macro not found for URL")
            return
        }

        guard macro.allowURLTrigger else {
            showToast("URL triggers are disabled for \"\(macro.name)\"")
            return
        }

        if preferences.confirmURLTriggers {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Run \"\(macro.name)\" from external URL?"
            let previewSteps = macro.actions.prefix(4).map { "• \($0.summary)" }.joined(separator: "\n")
            let extraCount = max(0, macro.actions.count - 4)
            let suffix = extraCount > 0 ? "\n…and \(extraCount) more step(s)" : ""
            alert.informativeText =
                "Repeat count: \(command.repeatCount)\nSteps (\(macro.actions.count)):\n\(previewSteps)\(suffix)"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Run Macro")
            let response = alert.runModal()
            guard response == .alertSecondButtonReturn else {
                showToast("Cancelled URL trigger for \"\(macro.name)\"")
                return
            }
        }

        runMacro(macro, repeatCount: command.repeatCount)
    }

    @discardableResult
    public func copyRunURL(for macro: Macro) async -> Bool {
        guard preferences.enableURLTriggers else {
            showToast("Enable URL triggers in Settings → General before copying a run URL")
            return false
        }
        guard let secret = await ensureURLTriggerSecret() else {
            return false
        }
        if !macro.allowURLTrigger {
            mutateMacro(id: macro.id) { current in
                current.allowURLTrigger = true
            }
        }
        let url = MacroURLParser.makeRunURL(for: macro, token: secret)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .string)
        item.setData(Data(), forType: Self.concealedPasteboardType)
        item.setData(Data(), forType: Self.transientPasteboardType)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            showToast("Failed to copy run URL to clipboard")
            return false
        }
        showToast("Copied authorized run URL for \"\(macro.name)\"")
        return true
    }

    @discardableResult
    public func copyRunURLFromLauncher(_ macro: Macro) async -> (success: Bool, message: String) {
        guard preferences.enableURLTriggers else {
            let message = "Enable URL triggers in Settings → General first"
            AccessibilityAnnouncer.shared.announce(message, priority: .medium)
            return (false, message)
        }
        guard await copyRunURL(for: macro) else {
            return (false, statusMessage ?? "Failed to copy run URL")
        }
        return (true, "Copied run URL for \"\(macro.name)\"")
    }

    /// Awaits completion of any in-flight URL trigger secret or cache-miss incoming URL tasks.
    public func waitForPendingURLTriggers() async {
        if let migrationTask = legacySecretMigrationTask {
            await migrationTask.value
        }
        if let prefsTask = preferencesEnsureSecretTask {
            await prefsTask.value
        }
        if let regenerateTask = inFlightRegenerateSecretTask {
            _ = await regenerateTask.value
        }
        if let ensureTask = inFlightEnsureSecretTask {
            _ = await ensureTask.value
        }
        if let loadTask = inFlightLoadSecretTask {
            _ = await loadTask.value
        }
        while !pendingURLTriggerTasks.isEmpty {
            let tasks = Array(pendingURLTriggerTasks.values)
            for task in tasks {
                await task.value
            }
        }
    }
}
