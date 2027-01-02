import Foundation
import KeylooCore
import KeylooEngine

@MainActor
extension AppState {
    public func runMacroAwaitingResult(
        macro: Macro,
        repeatCount: Int? = nil
    ) async -> MacroRunLog {
        let clampedRepeat = repeatCount.map(MacroLimits.clampRepeatCount)
        wiggleDetector.reset()
        return await runner.run(
            macro: macro,
            repeatCount: clampedRepeat,
            allMacros: libraryStore.macros
        )
    }

    public func promptEnableURLTriggersAndCopy(for macro: Macro) {
        var runUnattended = !preferences.confirmURLTriggers
        let toggleOption = AlertToggleOption(
            title: "Run URL triggers without confirmation prompts",
            defaultChecked: runUnattended
        ) { isChecked in
            runUnattended = isChecked
        }

        showAlert(
            title: "Enable URL Triggers?",
            message:
                "External keyloo:// URL triggers are currently off. Enabling them lets launchers or scripts "
                + "run \"\(macro.name)\" using a private Keychain token.",
            primaryAction: AlertRecoveryAction(title: "Enable & Copy URL") { [weak self] in
                guard let self else { return }
                let taskID = UUID()
                let task = Task { @MainActor [weak self] in
                    guard let self else { return }
                    defer { self.pendingURLTriggerTasks.removeValue(forKey: taskID) }
                    _ = await self.enableURLTriggersAndCopyRunURL(
                        for: macro,
                        confirmBeforeRun: !runUnattended
                    )
                }
                self.pendingURLTriggerTasks[taskID] = task
            },
            toggleOption: toggleOption
        )
    }

    @discardableResult
    public func enableURLTriggersAndCopyRunURL(
        for macro: Macro,
        confirmBeforeRun: Bool
    ) async -> Bool {
        guard await setEnableURLTriggers(true) else {
            return false
        }
        preferences.confirmURLTriggers = confirmBeforeRun
        return await copyRunURL(for: macro)
    }
}
