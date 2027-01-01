import AppKit
import KeylooCore
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    public let appState = AppState()

    private var statusItem: NSStatusItem?
    private var continueCyborgMenuItem: NSMenuItem?
    private var mainWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var hudPanel: FloatingHUDPanel?
    private var quickLauncherPanel: QuickLauncherPanel?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        wireCallbacks()
        setupMainMenu()
        syncStatusBarItem()
        showMainWindow()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return !appState.preferences.showMenuBarIcon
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
        if sender === mainWindow && appState.preferences.hideMainWindowOnClose && appState.preferences.showMenuBarIcon {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    private func wireCallbacks() {
        appState.onShowMainWindow = { [weak self] in self?.showMainWindow() }
        appState.onShowPreferences = { [weak self] in self?.showPreferencesWindow() }
        appState.onShowQuickLauncher = { [weak self] in self?.showQuickLauncherPanel() }
        appState.onHideQuickLauncher = { [weak self] in self?.quickLauncherPanel?.hidePanel() }
        appState.onShowHUD = { [weak self] in self?.showHUDPanel() }
        appState.onHideHUD = { [weak self] in self?.hudPanel?.hidePanel() }
        appState.onStatusIconStateChanged = { [weak self] in
            self?.syncStatusBarItem()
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
            window.setFrameAutosaveName(KeylooLayoutBounds.preferencesAutosaveName)
            window.isReleasedWhenClosed = false
            preferencesWindow = window
        }
        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showHUDPanel() {
        if hudPanel == nil {
            hudPanel = FloatingHUDPanel(appState: appState)
        }
        hudPanel?.showPanel()
    }

    private func showQuickLauncherPanel() {
        if quickLauncherPanel == nil {
            quickLauncherPanel = QuickLauncherPanel(appState: appState)
        }
        quickLauncherPanel?.positionAndFocus()
    }

    // MARK: - Main Application Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Keyloo", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        let launcherItem = NSMenuItem(title: "Quick Launcher…", action: #selector(menuQuickLauncher), keyEquivalent: "k")
        launcherItem.target = self
        macroMenu.addItem(launcherItem)
        let recItem = NSMenuItem(title: "Record / Stop Recording", action: #selector(menuToggleRecord), keyEquivalent: "r")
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
        let moveUpItem = NSMenuItem(
            title: "Move Up",
            action: #selector(menuMoveUp),
            keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        )
        moveUpItem.keyEquivalentModifierMask = [.option, .command]
        moveUpItem.target = self
        macroMenu.addItem(moveUpItem)
        let moveDownItem = NSMenuItem(
            title: "Move Down",
            action: #selector(menuMoveDown),
            keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!)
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
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menu Bar Status Item

    private func syncStatusBarItem() {
        updateContinueCyborgMenuItem()
        if appState.preferences.showMenuBarIcon {
            if statusItem == nil {
                statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            }
            updateStatusIcon()
            rebuildStatusMenu()
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
    }

    private func updateContinueCyborgMenuItem() {
        guard let item = continueCyborgMenuItem else { return }
        let equiv = menuKeyEquivalent(for: appState.preferences.cyborgContinueHotkey)
        item.keyEquivalent = equiv.key
        item.keyEquivalentModifierMask = equiv.modifiers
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
        case #selector(menuContinueCyborgWait):
            return appState.runner.isWaitingForCyborg
        case #selector(menuAbortMacro):
            return appState.runner.isRunning || appState.runner.isWaitingForCyborg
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

    private func rebuildStatusMenu() {
        guard let item = statusItem else { return }
        let menu = NSMenu()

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
            let abortItem = NSMenuItem(title: "Abort Running Macro", action: #selector(menuAbortMacro), keyEquivalent: ".")
            abortItem.keyEquivalentModifierMask = [.command]
            abortItem.target = self
            menu.addItem(abortItem)
        }

        let runLast = NSMenuItem(title: "Run Last Recorded Macro", action: #selector(menuRunLast), keyEquivalent: "")
        runLast.target = self
        runLast.isEnabled = appState.lastRecordedMacroID != nil
        menu.addItem(runLast)

        let repeatLast = NSMenuItem(title: "Repeat Last Recorded Macro…", action: #selector(menuRepeatLast), keyEquivalent: "")
        repeatLast.target = self
        repeatLast.isEnabled = appState.lastRecordedMacroID != nil
        menu.addItem(repeatLast)

        let runSubmenuItem = NSMenuItem(title: "Run Macro", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        if appState.macros.isEmpty {
            let empty = NSMenuItem(title: "No macros yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for macro in appState.macros {
                let mItem = NSMenuItem(title: macro.name, action: #selector(menuRunSpecificMacro(_:)), keyEquivalent: "")
                mItem.target = self
                mItem.representedObject = macro.id
                submenu.addItem(mItem)
            }
        }
        runSubmenuItem.submenu = submenu
        menu.addItem(runSubmenuItem)

        menu.addItem(.separator())

        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let quitItem = NSMenuItem(title: "Quit Keyloo", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
    }

    @objc private func menuOpenEditor() { showMainWindow() }
    @objc private func menuQuickLauncher() { appState.showQuickLauncher() }
    @objc private func menuToggleRecord() { appState.toggleQuickRecord() }
    @objc private func menuContinueCyborgWait() { appState.runner.resumeCyborgWait() }
    @objc private func menuAbortMacro() { appState.runner.abort() }
    @objc private func menuRunLast() { appState.runLastRecordedMacro() }
    @objc private func menuRepeatLast() { appState.promptRepeatLastRecordedMacro() }
    @objc private func menuOpenPreferences() { showPreferencesWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
    @objc private func menuUndo() { appState.undo() }
    @objc private func menuRedo() { appState.redo() }
    @objc private func menuNewMacro() { appState.createMacro() }
    @objc private func menuMoveUp() { appState.moveSelectedItem(offset: -1) }
    @objc private func menuMoveDown() { appState.moveSelectedItem(offset: 1) }
    @objc private func menuExportAll() { appState.exportMacros(appState.macros, suggestedName: "Keyloo-Macros") }
    @objc private func menuImport() { appState.promptImportBundle() }

    @objc private func menuRunSpecificMacro(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let macro = appState.macros.first(where: { $0.id == id }) else { return }
        appState.runMacro(macro)
    }
}
