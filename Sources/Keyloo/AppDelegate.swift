import AppKit
import KeylooCore
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation
{
    public let appState = AppState()

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var runMacrosSubmenu: NSMenu?
    private var continueCyborgMenuItem: NSMenuItem?
    private var focusHUDMenuItem: NSMenuItem?
    private var mainWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var hudPanel: FloatingHUDPanel?
    private var quickLauncherPanel: QuickLauncherPanel?
    private var conflictPalettePanel: ConflictPalettePanel?
    private var repeatMacroPanel: RepeatMacroPanel?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        wireCallbacks()
        setupMainMenu()
        appState.refreshLoginItemStatus()
        syncStatusBarItem()
        if !appState.preferences.showMenuBarIcon {
            showMainWindow()
        } else {
            syncActivationPolicy()
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return BackgroundModePolicy.shouldTerminateAfterLastWindowClosed(
            showMenuBarIcon: appState.preferences.showMenuBarIcon
        )
    }

    public func applicationWillTerminate(_ notification: Notification) {
        appState.flushPendingPersistence()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            appState.handleIncomingURL(url)
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            if BackgroundModePolicy.shouldHideMainWindowOnClose(
                hideMainWindowOnClose: appState.preferences.hideMainWindowOnClose,
                showMenuBarIcon: appState.preferences.showMenuBarIcon
            ) {
                sender.orderOut(nil)
                syncActivationPolicy(excluding: sender)
                appState.updateHUDVisibility()
                return false
            }
            return true
        }
        if sender === preferencesWindow {
            sender.orderOut(nil)
            syncActivationPolicy(excluding: sender)
            return false
        }
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.syncActivationPolicy()
            self?.appState.updateHUDVisibility()
        }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainWindow {
            appState.updateHUDVisibility()
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === mainWindow {
            appState.updateHUDVisibility()
        }
    }

    private func wireCallbacks() {
        appState.onShowMainWindow = { [weak self] in self?.showMainWindow() }
        appState.onShowPreferences = { [weak self] in self?.showPreferencesWindow() }
        appState.onShowQuickLauncher = { [weak self] in self?.showQuickLauncherPanel() }
        appState.onHideQuickLauncher = { [weak self] in self?.quickLauncherPanel?.hidePanel() }
        appState.onShowConflictPalette = { [weak self] in self?.showConflictPalettePanel() }
        appState.onHideConflictPalette = { [weak self] in self?.conflictPalettePanel?.hidePanel() }
        appState.onShowRepeatPanel = { [weak self] macro in self?.showRepeatMacroPanel(for: macro) }
        appState.onHideRepeatPanel = { [weak self] in self?.repeatMacroPanel?.hidePanel() }
        appState.onShowHUD = { [weak self] in self?.showHUDPanel() }
        appState.onHideHUD = { [weak self] in self?.hudPanel?.hidePanel() }
        appState.onFocusHUD = { [weak self] in self?.focusHUDIfActionable() }
        appState.onPresentAlert = { [weak self] presentation in
            self?.presentAlert(presentation)
        }
        appState.onStatusIconStateChanged = { [weak self] in
            self?.syncStatusBarItem()
        }
        appState.isMainWindowKey = { [weak self] in
            self?.mainWindow?.isVisible == true && self?.mainWindow?.isKeyWindow == true
        }
    }

    // MARK: - Activation Policy

    private func hasVisibleStandardWindow(excluding closingWindow: NSWindow? = nil) -> Bool {
        let standardWindows = [mainWindow, preferencesWindow].compactMap { $0 }
        return standardWindows.contains { $0 !== closingWindow && $0.isVisible }
    }

    private func ensureRegularActivationPolicy() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func syncActivationPolicy(excluding closingWindow: NSWindow? = nil) {
        let mode = BackgroundModePolicy.activationMode(
            hasVisibleStandardWindow: hasVisibleStandardWindow(excluding: closingWindow),
            showMenuBarIcon: appState.preferences.showMenuBarIcon
        )
        let targetPolicy: NSApplication.ActivationPolicy = (mode == .regular) ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
    }

    // MARK: - Windows & Panels

    public func showMainWindow() {
        if mainWindow == nil {
            let rootView = MainWindowView(appState: appState)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Keyloo"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = false
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 860, height: 560)
            window.setContentSize(NSSize(width: 1080, height: 680))
            window.setFrameAutosaveName("KeylooMainWindowFrame")
            window.center()
            window.delegate = self
            window.isReleasedWhenClosed = false
            mainWindow = window
        }
        ensureRegularActivationPolicy()
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func showPreferencesWindow() {
        if preferencesWindow == nil {
            let prefsView = PreferencesView(appState: appState)
            let hosting = NSHostingController(rootView: prefsView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Keyloo Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.minSize = KeylooLayoutBounds.preferencesMinSize
            window.setContentSize(KeylooLayoutBounds.preferencesIdealSize)
            window.center()
            window.delegate = self
            window.setFrameAutosaveName(KeylooLayoutBounds.preferencesAutosaveName)
            window.isReleasedWhenClosed = false
            preferencesWindow = window
        }
        appState.refreshLoginItemStatus()
        ensureRegularActivationPolicy()
        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showHUDPanel() {
        if hudPanel == nil {
            hudPanel = FloatingHUDPanel(appState: appState)
        }
        hudPanel?.showPanel()
    }

    public func focusHUDIfActionable() {
        guard appState.hasActionableHUDNotice else { return }
        if hudPanel == nil {
            hudPanel = FloatingHUDPanel(appState: appState)
        }
        _ = hudPanel?.focusHUDIfActionable()
    }

    private func showQuickLauncherPanel() {
        if quickLauncherPanel == nil {
            quickLauncherPanel = QuickLauncherPanel(appState: appState)
        }
        quickLauncherPanel?.positionAndFocus()
    }

    private func showConflictPalettePanel() {
        if conflictPalettePanel == nil {
            conflictPalettePanel = ConflictPalettePanel(appState: appState)
        }
        conflictPalettePanel?.positionAndFocus()
    }

    private func showRepeatMacroPanel(for macro: Macro) {
        if repeatMacroPanel == nil {
            repeatMacroPanel = RepeatMacroPanel(appState: appState)
        }
        repeatMacroPanel?.positionAndFocus(for: macro)
    }

    private func presentAlert(_ presentation: AlertPresentation) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = presentation.title
        alert.informativeText = presentation.message

        var responseHandlers: [NSApplication.ModalResponse: @MainActor () -> Void] = [:]
        let responses: [NSApplication.ModalResponse] = [
            .alertFirstButtonReturn,
            .alertSecondButtonReturn,
            .alertThirdButtonReturn
        ]
        var buttonIndex = 0

        if let primary = presentation.primaryAction {
            alert.addButton(withTitle: primary.title)
            responseHandlers[responses[buttonIndex]] = primary.handler
            buttonIndex += 1
        }
        if let secondary = presentation.secondaryAction {
            alert.addButton(withTitle: secondary.title)
            responseHandlers[responses[buttonIndex]] = secondary.handler
            buttonIndex += 1
        }

        if buttonIndex == 0 {
            alert.addButton(withTitle: "OK")
        } else {
            let cancelButton = alert.addButton(withTitle: "Cancel")
            cancelButton.keyEquivalent = "\u{1b}"
        }

        let handleResponse: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            responseHandlers[response]?()
        }

        let hostWindow: NSWindow?
        if let prefs = preferencesWindow, prefs.isVisible && prefs.isKeyWindow {
            hostWindow = prefs
        } else if let main = mainWindow, main.isVisible {
            hostWindow = main
        } else if let prefs = preferencesWindow, prefs.isVisible {
            hostWindow = prefs
        } else {
            hostWindow = nil
        }

        if let hostWindow = hostWindow {
            alert.beginSheetModal(for: hostWindow) { response in
                Task { @MainActor in
                    handleResponse(response)
                }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            handleResponse(response)
            syncActivationPolicy()
        }
    }

    // MARK: - Main Application Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About Keyloo", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenPreferences), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Keyloo", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+C/V/X/A inside text fields + Cmd+Z/Shift+Cmd+Z)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        let undoItem = NSMenuItem(title: "Undo", action: #selector(menuUndo), keyEquivalent: "z")
        undoItem.target = self
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: "Redo", action: #selector(menuRedo), keyEquivalent: "Z")
        redoItem.target = self
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Macros menu
        let macroMenuItem = NSMenuItem()
        let macroMenu = NSMenu(title: "Macros")
        let newItem = NSMenuItem(title: "New Macro", action: #selector(menuNewMacro), keyEquivalent: "n")
        newItem.target = self
        macroMenu.addItem(newItem)
        let launcherItem = NSMenuItem(
            title: "Quick Launcher…", action: #selector(menuQuickLauncher), keyEquivalent: "k")
        launcherItem.target = self
        macroMenu.addItem(launcherItem)
        let recItem = NSMenuItem(
            title: "Record / Stop Recording", action: #selector(menuToggleRecord), keyEquivalent: "r")
        recItem.keyEquivalentModifierMask = [.command, .shift]
        recItem.target = self
        macroMenu.addItem(recItem)
        let cyborgKey = menuKeyEquivalent(for: appState.preferences.cyborgContinueHotkey)
        let continueCyborgItem = NSMenuItem(
            title: "Continue Cyborg Wait",
            action: #selector(menuContinueCyborgWait),
            keyEquivalent: cyborgKey.key
        )
        continueCyborgItem.keyEquivalentModifierMask = cyborgKey.modifiers
        continueCyborgItem.target = self
        macroMenu.addItem(continueCyborgItem)
        self.continueCyborgMenuItem = continueCyborgItem
        let abortItem = NSMenuItem(title: "Abort Running Macro", action: #selector(menuAbortMacro), keyEquivalent: ".")
        abortItem.keyEquivalentModifierMask = [.command]
        abortItem.target = self
        macroMenu.addItem(abortItem)
        macroMenu.addItem(.separator())
        let focusHUDKey = appState.preferences.focusHUDHotkey.map { menuKeyEquivalent(for: $0) }
        let focusHUDItem = NSMenuItem(
            title: "Focus Active HUD Notice",
            action: #selector(menuFocusHUDNotice),
            keyEquivalent: focusHUDKey?.key ?? ""
        )
        focusHUDItem.keyEquivalentModifierMask = focusHUDKey?.modifiers ?? []
        focusHUDItem.target = self
        macroMenu.addItem(focusHUDItem)
        self.focusHUDMenuItem = focusHUDItem
        let hudPrimaryItem = NSMenuItem(
            title: "Retry / Open Settings",
            action: #selector(menuHUDPrimaryRecovery),
            keyEquivalent: ""
        )
        hudPrimaryItem.target = self
        macroMenu.addItem(hudPrimaryItem)
        let hudOpenMacroItem = NSMenuItem(
            title: "Open Failed Macro",
            action: #selector(menuOpenFailedMacro),
            keyEquivalent: ""
        )
        hudOpenMacroItem.target = self
        macroMenu.addItem(hudOpenMacroItem)
        let hudPinItem = NSMenuItem(
            title: "Keep HUD Notice Open",
            action: #selector(menuTogglePinHUDNotice),
            keyEquivalent: ""
        )
        hudPinItem.target = self
        macroMenu.addItem(hudPinItem)
        let hudDismissItem = NSMenuItem(
            title: "Dismiss HUD Notice",
            action: #selector(menuDismissHUDNotice),
            keyEquivalent: ""
        )
        hudDismissItem.target = self
        macroMenu.addItem(hudDismissItem)
        macroMenu.addItem(.separator())
        let moveUpItem = NSMenuItem(
            title: "Move Up",
            action: #selector(menuMoveUp),
            keyEquivalent: UnicodeScalar(NSUpArrowFunctionKey).map(String.init) ?? ""
        )
        moveUpItem.keyEquivalentModifierMask = [.option, .command]
        moveUpItem.target = self
        macroMenu.addItem(moveUpItem)
        let moveDownItem = NSMenuItem(
            title: "Move Down",
            action: #selector(menuMoveDown),
            keyEquivalent: UnicodeScalar(NSDownArrowFunctionKey).map(String.init) ?? ""
        )
        moveDownItem.keyEquivalentModifierMask = [.option, .command]
        moveDownItem.target = self
        macroMenu.addItem(moveDownItem)
        macroMenu.addItem(.separator())
        let exportItem = NSMenuItem(title: "Export All Macros…", action: #selector(menuExportAll), keyEquivalent: "e")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        macroMenu.addItem(exportItem)
        let importItem = NSMenuItem(title: "Import Macros…", action: #selector(menuImport), keyEquivalent: "i")
        importItem.keyEquivalentModifierMask = [.command, .shift]
        importItem.target = self
        macroMenu.addItem(importItem)
        macroMenuItem.submenu = macroMenu
        mainMenu.addItem(macroMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Bar Status Item

    private func syncStatusBarItem() {
        updateContinueCyborgMenuItem()
        updateFocusHUDMenuItem()
        if appState.preferences.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
                statusItem = item
                statusMenu = menu
            }
            updateStatusIcon()
            rebuildStatusMenu()
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
            statusMenu = nil
            runMacrosSubmenu = nil
        }
        syncActivationPolicy()
    }

    private func updateContinueCyborgMenuItem() {
        guard let item = continueCyborgMenuItem else { return }
        let equiv = menuKeyEquivalent(for: appState.preferences.cyborgContinueHotkey)
        item.keyEquivalent = equiv.key
        item.keyEquivalentModifierMask = equiv.modifiers
    }

    private func updateFocusHUDMenuItem() {
        guard let item = focusHUDMenuItem else { return }
        if let hotkey = appState.preferences.focusHUDHotkey {
            let equiv = menuKeyEquivalent(for: hotkey)
            item.keyEquivalent = equiv.key
            item.keyEquivalentModifierMask = equiv.modifiers
        } else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
        }
    }

    private func menuKeyEquivalent(for keystroke: Keystroke) -> (key: String, modifiers: NSEvent.ModifierFlags) {
        var mask: NSEvent.ModifierFlags = []
        if keystroke.modifiers.contains(.control) { mask.insert(.control) }
        if keystroke.modifiers.contains(.option) { mask.insert(.option) }
        if keystroke.modifiers.contains(.shift) { mask.insert(.shift) }
        if keystroke.modifiers.contains(.command) { mask.insert(.command) }

        let key: String
        switch keystroke.key {
        case .return, .keypadEnter:
            key = "\r"
        case .tab:
            key = "\t"
        case .escape:
            key = "\u{1b}"
        case .delete:
            key = "\u{08}"
        case .space:
            key = " "
        default:
            key = keystroke.key.character(withShift: false)?.lowercased() ?? ""
        }
        return (key, mask)
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuUndo):
            return (activeTextUndoManager()?.canUndo ?? false) || appState.canUndo
        case #selector(menuRedo):
            return (activeTextUndoManager()?.canRedo ?? false) || appState.canRedo
        case #selector(menuContinueCyborgWait):
            return appState.runner.isWaitingForCyborg
        case #selector(menuAbortMacro):
            return appState.runner.isRunning || appState.runner.isWaitingForCyborg
        case #selector(menuFocusHUDNotice):
            return appState.hasActionableHUDNotice
        case #selector(menuHUDPrimaryRecovery):
            menuItem.title = appState.hudPrimaryRecoveryTitle
            return appState.canTriggerHUDPrimaryRecovery
        case #selector(menuOpenFailedMacro):
            return appState.canInspectActiveHUDFailure
        case #selector(menuTogglePinHUDNotice):
            menuItem.state = appState.isActionableHUDPinned ? .on : .off
            return appState.hasActionableHUDNotice
        case #selector(menuDismissHUDNotice):
            return appState.hasActionableHUDNotice
        case #selector(menuRunLast), #selector(menuRepeatLast):
            return appState.lastRecordedMacroID != nil
        case #selector(menuMoveUp):
            return appState.canMoveSelectedItem(offset: -1)
        case #selector(menuMoveDown):
            return appState.canMoveSelectedItem(offset: 1)
        default:
            return true
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbolName: String
        let description: String
        if appState.recorder.isRecording {
            symbolName = "record.circle.fill"
            description = "Keyloo (Recording)"
        } else if appState.runner.isRunning {
            symbolName = "play.circle.fill"
            description = "Keyloo (Running Macro)"
        } else {
            symbolName = "command.square.fill"
            description = "Keyloo"
        }
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)
        img?.isTemplate = !appState.recorder.isRecording
        button.image = img
        button.contentTintColor = appState.recorder.isRecording ? .systemRed : nil
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu {
            populateStatusMenu(menu)
        } else if menu === runMacrosSubmenu {
            populateRunMacrosSubmenu(menu)
        }
    }

    private func rebuildStatusMenu() {
        guard let menu = statusMenu else { return }
        populateStatusMenu(menu)
    }

    private func populateStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let openItem = NSMenuItem(title: "Open Keyloo Editor", action: #selector(menuOpenEditor), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let launcherItem = NSMenuItem(title: "Quick Launcher…", action: #selector(menuQuickLauncher), keyEquivalent: "")
        launcherItem.target = self
        menu.addItem(launcherItem)

        menu.addItem(.separator())

        let recTitle = appState.recorder.isRecording ? "Stop Recording" : "Record New Macro"
        let recItem = NSMenuItem(title: recTitle, action: #selector(menuToggleRecord), keyEquivalent: "")
        recItem.target = self
        menu.addItem(recItem)

        if appState.runner.isWaitingForCyborg {
            let cyborgKey = menuKeyEquivalent(for: appState.preferences.cyborgContinueHotkey)
            let continueItem = NSMenuItem(
                title: "Continue Cyborg Wait",
                action: #selector(menuContinueCyborgWait),
                keyEquivalent: cyborgKey.key
            )
            continueItem.keyEquivalentModifierMask = cyborgKey.modifiers
            continueItem.target = self
            menu.addItem(continueItem)
        }

        if appState.runner.isRunning || appState.runner.isWaitingForCyborg {
            let abortItem = NSMenuItem(
                title: "Abort Running Macro", action: #selector(menuAbortMacro), keyEquivalent: ".")
            abortItem.keyEquivalentModifierMask = [.command]
            abortItem.target = self
            menu.addItem(abortItem)
        }

        if appState.hasActionableHUDNotice {
            menu.addItem(.separator())
            let focusHUDKey = appState.preferences.focusHUDHotkey.map { menuKeyEquivalent(for: $0) }
            let focusItem = NSMenuItem(
                title: "Focus Active HUD Notice",
                action: #selector(menuFocusHUDNotice),
                keyEquivalent: focusHUDKey?.key ?? ""
            )
            focusItem.keyEquivalentModifierMask = focusHUDKey?.modifiers ?? []
            focusItem.target = self
            menu.addItem(focusItem)

            if appState.canTriggerHUDPrimaryRecovery {
                let primaryItem = NSMenuItem(
                    title: appState.hudPrimaryRecoveryTitle,
                    action: #selector(menuHUDPrimaryRecovery),
                    keyEquivalent: ""
                )
                primaryItem.target = self
                menu.addItem(primaryItem)
            }

            if appState.canInspectActiveHUDFailure {
                let openMacroItem = NSMenuItem(
                    title: "Open Failed Macro",
                    action: #selector(menuOpenFailedMacro),
                    keyEquivalent: ""
                )
                openMacroItem.target = self
                menu.addItem(openMacroItem)
            }

            let pinItem = NSMenuItem(
                title: "Keep HUD Notice Open",
                action: #selector(menuTogglePinHUDNotice),
                keyEquivalent: ""
            )
            pinItem.state = appState.isActionableHUDPinned ? .on : .off
            pinItem.target = self
            menu.addItem(pinItem)

            let dismissItem = NSMenuItem(
                title: "Dismiss HUD Notice",
                action: #selector(menuDismissHUDNotice),
                keyEquivalent: ""
            )
            dismissItem.target = self
            menu.addItem(dismissItem)
            menu.addItem(.separator())
        }

        let runLast = NSMenuItem(title: "Run Last Recorded Macro", action: #selector(menuRunLast), keyEquivalent: "")
        runLast.target = self
        runLast.isEnabled = appState.lastRecordedMacroID != nil
        menu.addItem(runLast)

        let repeatLast = NSMenuItem(
            title: "Repeat Last Recorded Macro…", action: #selector(menuRepeatLast), keyEquivalent: "")
        repeatLast.target = self
        repeatLast.isEnabled = appState.lastRecordedMacroID != nil
        menu.addItem(repeatLast)

        let runSubmenuItem = NSMenuItem(title: "Run Macro", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Run Macro")
        submenu.delegate = self
        populateRunMacrosSubmenu(submenu)
        runMacrosSubmenu = submenu
        runSubmenuItem.submenu = submenu
        menu.addItem(runSubmenuItem)

        menu.addItem(.separator())

        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let quitItem = NSMenuItem(title: "Quit Keyloo", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func populateRunMacrosSubmenu(_ submenu: NSMenu) {
        submenu.removeAllItems()
        if appState.macros.isEmpty {
            let empty = NSMenuItem(title: "No macros yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for macro in appState.macros {
                let mItem = NSMenuItem(
                    title: macro.name, action: #selector(menuRunSpecificMacro(_:)), keyEquivalent: "")
                mItem.target = self
                mItem.representedObject = macro.id
                submenu.addItem(mItem)
            }
        }
    }

    @objc private func menuOpenEditor() { showMainWindow() }
    @objc private func menuQuickLauncher() { appState.showQuickLauncher() }
    @objc private func menuToggleRecord() { appState.toggleQuickRecord() }
    @objc private func menuContinueCyborgWait() { appState.runner.resumeCyborgWait() }
    @objc private func menuAbortMacro() { appState.runner.abort() }
    @objc private func menuFocusHUDNotice() { appState.focusHUDIfActionable() }
    @objc private func menuHUDPrimaryRecovery() { appState.triggerHUDPrimaryRecovery() }
    @objc private func menuOpenFailedMacro() { appState.inspectActiveHUDFailure() }
    @objc private func menuTogglePinHUDNotice() { appState.toggleActionableHUDPinned() }
    @objc private func menuDismissHUDNotice() { appState.dismissActiveActionableHUD(restorePreviousApp: true) }
    @objc private func menuRunLast() { appState.runLastRecordedMacro() }
    @objc private func menuRepeatLast() { appState.promptRepeatLastRecordedMacro() }
    @objc private func menuOpenPreferences() { showPreferencesWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
    private func activeTextUndoManager(
        firstResponder: NSResponder? = NSApp.keyWindow?.firstResponder
    ) -> UndoManager? {
        guard let textView = firstResponder as? NSTextView,
            textView.isEditable,
            textView.allowsUndo
        else {
            return nil
        }
        return textView.undoManager
    }

    public func performUndo(firstResponder: NSResponder?) {
        if let textUndoManager = activeTextUndoManager(firstResponder: firstResponder),
            textUndoManager.canUndo
        {
            textUndoManager.undo()
            return
        }
        appState.undo()
    }

    public func performRedo(firstResponder: NSResponder?) {
        if let textUndoManager = activeTextUndoManager(firstResponder: firstResponder),
            textUndoManager.canRedo
        {
            textUndoManager.redo()
            return
        }
        appState.redo()
    }

    @objc private func menuUndo() {
        performUndo(firstResponder: NSApp.keyWindow?.firstResponder)
    }

    @objc private func menuRedo() {
        performRedo(firstResponder: NSApp.keyWindow?.firstResponder)
    }
    @objc private func menuNewMacro() { appState.createMacro() }
    @objc private func menuMoveUp() { appState.moveSelectedItem(offset: -1) }
    @objc private func menuMoveDown() { appState.moveSelectedItem(offset: 1) }
    @objc private func menuExportAll() { appState.exportMacros(appState.macros, suggestedName: "Keyloo-Macros") }
    @objc private func menuImport() { appState.promptImportBundle() }

    @objc private func menuRunSpecificMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
            let macro = appState.macros.first(where: { $0.id == id })
        else {
            appState.showToast("That macro no longer exists")
            return
        }
        appState.runMacro(macro)
    }
}
