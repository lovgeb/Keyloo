import AppKit
import Foundation
import KeylooCore

@MainActor
extension AppState {
    // MARK: - URL Triggers & Secret Token

    @discardableResult
    public func setEnableURLTriggers(_ enabled: Bool) -> Bool {
        if !enabled {
            preferencesStore.urlTriggerKeychainError = nil
            if preferences.enableURLTriggers {
                preferences.enableURLTriggers = false
            }
            return true
        }

        guard ensureURLTriggerSecret() != nil else {
            if preferences.enableURLTriggers {
                preferences.enableURLTriggers = false
            }
            return false
        }

        isApplyingURLTriggerPreference = true
        defer { isApplyingURLTriggerPreference = false }
        if !preferences.enableURLTriggers {
            preferences.enableURLTriggers = true
        }
        return true
    }

    @discardableResult
    public func retryURLTriggerKeychainAccess() -> Bool {
        if !preferences.enableURLTriggers {
            return setEnableURLTriggers(true)
        }
        return ensureURLTriggerSecret() != nil
    }

    @discardableResult
    public func regenerateURLTriggerSecret() -> Bool {
        let newSecret = MacroURLParser.generateSecretToken()
        do {
            try urlTriggerSecretStore.saveSecret(newSecret)
            preferencesStore.urlTriggerKeychainError = nil
            showToast("Regenerated URL trigger token; existing links must be re-copied")
            return true
        } catch {
            let guidance = URLTriggerSecretStoreError.userFacingMessage(for: error)
            preferencesStore.urlTriggerKeychainError = guidance
            showToast("Could not save URL trigger token to Keychain. \(guidance)")
            return false
        }
    }

    @discardableResult
    func ensureURLTriggerSecret() -> String? {
        do {
            if let existing = try urlTriggerSecretStore.loadSecret(),
                !existing.isEmpty
            {
                preferencesStore.urlTriggerKeychainError = nil
                return existing
            }
            let generated = MacroURLParser.generateSecretToken()
            try urlTriggerSecretStore.saveSecret(generated)
            preferencesStore.urlTriggerKeychainError = nil
            return generated
        } catch {
            let guidance = URLTriggerSecretStoreError.userFacingMessage(for: error)
            preferencesStore.urlTriggerKeychainError = guidance
            showToast("Could not access URL trigger token in Keychain. \(guidance)")
            return nil
        }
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
            showToast(
                "Blocked keyloo:// URL — enable URL triggers in Settings first",
                actionTitle: "Open Settings"
            ) { [weak self] in
                self?.dismissToast()
                self?.onShowPreferences?()
            }
            return
        }

        guard let command = MacroURLParser.parse(url) else {
            showToast("Rejected invalid or unauthorized keyloo:// URL")
            return
        }

        let storedSecret: String?
        do {
            storedSecret = try urlTriggerSecretStore.loadSecret()
            preferencesStore.urlTriggerKeychainError = nil
        } catch {
            let guidance = URLTriggerSecretStoreError.userFacingMessage(for: error)
            preferencesStore.urlTriggerKeychainError = guidance
            showToast("Could not read URL trigger token from Keychain. \(guidance)")
            return
        }

        guard let storedSecret,
            !storedSecret.isEmpty,
            MacroURLParser.constantTimeEquals(command.token, storedSecret)
        else {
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
    public func copyRunURL(for macro: Macro) -> Bool {
        guard preferences.enableURLTriggers else {
            showToast(
                "URL triggers are off. Enable them in Settings to copy a run URL.",
                actionTitle: "Open Settings"
            ) { [weak self] in
                self?.dismissToast()
                self?.onShowPreferences?()
            }
            return false
        }
        guard let secret = ensureURLTriggerSecret() else {
            return false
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
        let didEnableMacroURLTrigger = !macro.allowURLTrigger
        if didEnableMacroURLTrigger {
            mutateMacro(id: macro.id) { current in
                current.allowURLTrigger = true
            }
        }
        if didEnableMacroURLTrigger {
            showToast("Enabled URL trigger for \"\(macro.name)\" and copied run URL")
        } else {
            showToast("Copied run URL for \"\(macro.name)\"")
        }
        return true
    }

    @discardableResult
    public func copyRunURLFromLauncher(_ macro: Macro) -> (success: Bool, message: String) {
        guard preferences.enableURLTriggers else {
            let message = "Enable URL triggers in Settings → General first"
            AccessibilityAnnouncer.shared.announce(message, priority: .medium)
            return (false, message)
        }
        let didEnableMacroURLTrigger = !macro.allowURLTrigger
        guard copyRunURL(for: macro) else {
            return (false, statusMessage ?? "Failed to copy run URL")
        }
        if didEnableMacroURLTrigger {
            return (true, "Enabled URL trigger for \"\(macro.name)\" and copied run URL")
        }
        return (true, "Copied run URL for \"\(macro.name)\"")
    }
}
