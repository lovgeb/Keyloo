import Foundation
import KeylooCore
import KeylooEngine

extension AppState {
    func launchMacro(
        _ macro: Macro,
        repeatCount: Int? = nil,
        executionScope: MacroExecutionScope = .full
    ) {
        if isQuickLauncherVisible {
            hideQuickLauncher()
        }
        if isConflictPaletteVisible {
            hideConflictPalette()
        }
        cancelPendingErrorHUDDismiss()
        wiggleDetector.reset()
        runner.launchInBackground(
            macro: macro,
            repeatCount: repeatCount,
            allMacros: macros,
            executionScope: executionScope
        )
    }

    public func runSingleStep(actionID: UUID, in macroID: UUID) {
        guard let macro = macros.first(where: { $0.id == macroID }) else {
            showToast("That macro no longer exists")
            return
        }
        guard macro.actions.contains(where: { $0.id == actionID }) else {
            runMacro(macro)
            return
        }
        launchMacro(macro, repeatCount: 1, executionScope: .singleStep(actionID: actionID))
    }

    public func runMacroFromStep(actionID: UUID, in macroID: UUID) {
        guard let macro = macros.first(where: { $0.id == macroID }) else {
            showToast("That macro no longer exists")
            return
        }
        guard macro.actions.contains(where: { $0.id == actionID }) else {
            runMacro(macro)
            return
        }
        launchMacro(macro, repeatCount: 1, executionScope: .fromStep(actionID: actionID))
    }

    public func retryFailedMacro(_ failure: MacroRunFailure) {
        guard let macro = macros.first(where: { $0.id == failure.macroID }) else {
            dismissRunFailure()
            showToast("That macro no longer exists")
            return
        }
        cancelPendingErrorHUDDismiss()
        runMacro(macro)
    }

    public func retryFailedStep(_ failure: MacroRunFailure) {
        guard let macro = macros.first(where: { $0.id == failure.macroID }) else {
            dismissRunFailure()
            showToast("That macro no longer exists")
            return
        }
        cancelPendingErrorHUDDismiss()
        if let failedActionID = failure.failedActionID,
            macro.actions.contains(where: { $0.id == failedActionID })
        {
            launchMacro(macro, repeatCount: 1, executionScope: .fromStep(actionID: failedActionID))
        } else {
            runMacro(macro)
        }
    }
}
