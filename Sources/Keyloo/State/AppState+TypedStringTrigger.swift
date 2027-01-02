import AppKit
import Foundation
import KeylooCore
import KeylooEngine

@MainActor
extension AppState {
    public func typedStringConflicts(for macro: Macro) -> [TypedStringTriggerConflict] {
        guard let trigger = macro.typedStringTrigger else {
            return []
        }
        return TypedStringTriggerValidator.validate(
            trigger,
            forMacroID: macro.id,
            against: libraryStore.macros
        )
    }

    internal func setupTypedStringTriggerObservers() {
        eventMonitor.typedStringKeyObserver = { [weak self] keystroke, characters, timestamp in
            self?.shortcutRecognizer.handleTypedKey(keystroke, characters: characters, now: timestamp)
        }

        eventMonitor.primaryMouseDownObserver = { [weak self] in
            self?.shortcutRecognizer.clearTypedStringBuffer()
        }

        eventMonitor.onSecureInputKeyDown = { [weak self] in
            self?.shortcutRecognizer.clearTypedStringBuffer()
        }

        shortcutRecognizer.onTypedStringMacroTriggered = { [weak self] macro, trigger in
            Task { @MainActor [weak self] in
                guard let self = self,
                    let currentMacro = self.macros.first(where: { $0.id == macro.id })
                else {
                    return
                }
                await self.runTypedStringMacro(currentMacro, trigger: trigger)
            }
        }
    }

    public func runTypedStringMacro(_ macro: Macro, trigger: TypedStringTrigger) async {
        if trigger.autoDelete && trigger.deletionCount > 0 {
            isDeletingTypedStringTrigger = true
            defer {
                isDeletingTypedStringTrigger = false
            }
            if let handler = typedStringAutoDeleteHandler {
                await handler(trigger.deletionCount)
            } else if permissions.isAccessibilityTrusted {
                LiveMacroActionExecutor.postBackspaces(count: trigger.deletionCount)
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        runMacro(macro)
    }

    // MARK: - Conflict Palette

    public func showConflictPalette(
        for tiedMacros: [Macro],
        keystroke: Keystroke? = nil,
        typedStringTrigger: TypedStringTrigger? = nil
    ) {
        guard tiedMacros.count >= 2 else {
            if let single = tiedMacros.first {
                runMacro(single)
            }
            return
        }
        if isQuickLauncherVisible {
            hideQuickLauncher(restorePreviousApp: false)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let frontRef = front.map { AXElementInspector.appReference(from: $0) }
        let context = QuickLauncherContext.resolve(
            frontmostApp: frontRef,
            selfBundleID: Bundle.main.bundleIdentifier,
            cachedWebsiteHost: nil
        )
        conflictPaletteStore.activeAppWhenOpened = context.activeApp
        conflictPaletteStore.triggeredKeystroke =
            typedStringTrigger == nil ? (keystroke ?? tiedMacros.first?.keyboardShortcut) : nil
        conflictPaletteStore.triggeredTypedString = typedStringTrigger
        conflictPaletteStore.entries = ConflictPaletteAllocator.assignTriggerKeys(to: tiedMacros)
        isConflictPaletteVisible = true
        onShowConflictPalette?()
    }

    public func hideConflictPalette(restorePreviousApp: Bool = false) {
        let previousApp = conflictPaletteStore.activeAppWhenOpened
        isConflictPaletteVisible = false
        conflictPaletteStore.entries = []
        conflictPaletteStore.triggeredKeystroke = nil
        conflictPaletteStore.triggeredTypedString = nil
        conflictPaletteStore.activeAppWhenOpened = nil
        onHideConflictPalette?()
        if restorePreviousApp {
            reactivateApp(previousApp)
        }
    }

    public func runMacroFromConflictPalette(_ macro: Macro) {
        let previousApp = conflictPaletteStore.activeAppWhenOpened
        let typedTrigger = conflictPaletteStore.triggeredTypedString
        hideConflictPalette(restorePreviousApp: false)
        if reactivateApp(previousApp) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                if typedTrigger != nil, let macroTrigger = macro.typedStringTrigger {
                    await self.runTypedStringMacro(macro, trigger: macroTrigger)
                } else {
                    self.runMacro(macro)
                }
            }
        } else if typedTrigger != nil, let macroTrigger = macro.typedStringTrigger {
            Task { @MainActor in
                await self.runTypedStringMacro(macro, trigger: macroTrigger)
            }
        } else {
            runMacro(macro)
        }
    }
}
