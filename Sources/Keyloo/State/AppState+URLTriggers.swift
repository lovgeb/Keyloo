import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    func migrateLegacyURLTriggerSecretIfNeeded(_ trimmedSecret: String) {
        let secretStore = self.urlTriggerSecretStore
        let startGeneration = self.urlTriggerSecretGeneration

        legacySecretMigrationTask?.cancel()
        legacySecretMigrationTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    let existingSecret = try secretStore.loadSecret()
                    if let existingSecret, !existingSecret.isEmpty {
                        return .success(existingSecret)
                    }
                    try secretStore.saveSecret(trimmedSecret)
                    return .success(trimmedSecret)
                } catch {
                    return .failure(error)
                }
            }

            let outcome = await worker.value
            guard let self, !Task.isCancelled else { return }
            self.legacySecretMigrationTask = nil

            switch outcome {
            case .success(let effectiveSecret):
                if self.urlTriggerSecretGeneration == startGeneration {
                    self.cachedURLTriggerSecret = effectiveSecret
                }
                self.savePreferences(self.preferences)
            case .failure(let error):
                self.showToast(
                    "Failed to migrate URL trigger secret to Keychain: \(error.localizedDescription)"
                )
            }
        }
    }

    @discardableResult
    public func regenerateURLTriggerSecret() async -> Bool {
        urlTriggerSecretGeneration &+= 1
        let targetGeneration = urlTriggerSecretGeneration
        inFlightEnsureSecretTask?.cancel()
        inFlightEnsureSecretTask = nil
        inFlightLoadSecretTask?.cancel()
        inFlightLoadSecretTask = nil

        let newSecret = MacroURLParser.generateSecretToken()
        let secretStore = self.urlTriggerSecretStore

        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
            do {
                try secretStore.saveSecret(newSecret)
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value

        switch outcome {
        case .success:
            if urlTriggerSecretGeneration == targetGeneration {
                cachedURLTriggerSecret = newSecret
            }
            showToast("Regenerated URL trigger secret; existing links must be re-copied")
            return true
        case .failure(let error):
            showToast("Failed to save URL trigger secret to Keychain: \(error.localizedDescription)")
            return false
        }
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

        let startGeneration = urlTriggerSecretGeneration
        let secretStore = self.urlTriggerSecretStore

        let task = Task<String?, Never> { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    if let existing = try secretStore.loadSecret(), !existing.isEmpty {
                        return .success(existing)
                    }
                    let generated = MacroURLParser.generateSecretToken()
                    try secretStore.saveSecret(generated)
                    return .success(generated)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self else { return nil }
            self.inFlightEnsureSecretTask = nil
            guard !Task.isCancelled else { return self.cachedURLTriggerSecret }

            switch outcome {
            case .success(let secret):
                if self.urlTriggerSecretGeneration == startGeneration {
                    self.cachedURLTriggerSecret = secret
                    return secret
                }
                return self.cachedURLTriggerSecret ?? secret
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

        let startGeneration = urlTriggerSecretGeneration
        let secretStore = self.urlTriggerSecretStore

        let task = Task<Result<String?, Error>, Never> { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<String?, Error> in
                do {
                    let stored = try secretStore.loadSecret()
                    return .success(stored)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self else { return outcome }
            self.inFlightLoadSecretTask = nil

            if case .success(let stored) = outcome,
                let stored,
                !stored.isEmpty,
                self.urlTriggerSecretGeneration == startGeneration
            {
                self.cachedURLTriggerSecret = stored
            }
            return outcome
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
