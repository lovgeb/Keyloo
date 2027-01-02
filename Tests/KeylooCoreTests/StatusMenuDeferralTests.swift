import AppKit
import Foundation
import KeylooCore
import KeylooEngine
import XCTest

@testable import Keyloo

private final class DelayedNoOpExecutor: MacroActionExecutor, @unchecked Sendable {
    let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64 = 30_000_000) {
        self.delayNanoseconds = delayNanoseconds
    }

    func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
    }
}

@MainActor
final class StatusMenuDeferralTests: XCTestCase {
    private func makeAppState(
        macros: [Macro],
        runner: MacroRunner? = nil
    ) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-status-menu-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let suiteName = "app.keyloo.status-menu-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            runner: runner
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        return appState
    }

    private func makeMacroLibrary(count: Int) -> [Macro] {
        var result: [Macro] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            result.append(
                Macro(
                    name: "Macro \(index)",
                    actions: [
                        MacroAction(kind: .typedText(text: "Initial text \(index)"))
                    ]
                )
            )
        }
        return result
    }

    private func pumpMainRunLoop(iterations: Int = 5) async {
        for _ in 0..<iterations {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testFiftyEditsOnHundredMacroLibraryTriggerZeroStatusCallbacksAndMenuRebuilds() async throws {
        let appState = try makeAppState(macros: makeMacroLibrary(count: 100))
        let delegate = AppDelegate(appState: appState)
        let statusMenu = NSMenu()
        statusMenu.delegate = delegate
        delegate.statusMenu = statusMenu

        // Allow initial CombineLatest4 subscription emission to settle before counting.
        await pumpMainRunLoop()

        var statusCallbackCount = 0
        appState.onStatusIconStateChanged = {
            statusCallbackCount += 1
        }

        for editIndex in 0..<50 {
            var macro = appState.macros[editIndex % appState.macros.count]
            macro.name = "Macro \(editIndex) Edited"
            appState.updateMacro(macro)
        }
        appState.persistMacros(syncMacroHotkeys: false)
        appState.persistMacrosImmediately(syncMacroHotkeys: false)
        appState.retryLoadMacros()

        await pumpMainRunLoop()

        XCTAssertEqual(statusCallbackCount, 0)
        XCTAssertTrue(statusMenu.items.isEmpty)
        XCTAssertNil(delegate.runMacrosSubmenu)
    }

    func testStatusCallbackFiresForRecordingRunningAndRelevantPreferenceTransitions() async throws {
        let runner = MacroRunner(executor: DelayedNoOpExecutor(delayNanoseconds: 30_000_000))
        let cyborgMacro = Macro(
            name: "Cyborg Macro",
            actions: [
                MacroAction(kind: .cyborgWait(prompt: "Pause", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "Done"))
            ]
        )
        let appState = try makeAppState(macros: [cyborgMacro], runner: runner)

        // Allow initial CombineLatest4 emission to settle before attaching callback counter.
        await pumpMainRunLoop()

        var statusCallbackCount = 0
        appState.onStatusIconStateChanged = {
            statusCallbackCount += 1
        }

        // 1. Recording start and stop each fire once.
        appState.recorder.startRecording()
        for _ in 0..<40 where statusCallbackCount < 1 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(statusCallbackCount, 1)

        _ = appState.recorder.stopRecording()
        for _ in 0..<40 where statusCallbackCount < 2 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(statusCallbackCount, 2)

        // 2. Running start and completion fire, while Cyborg Wait transitions do not add extra calls.
        let runTask = Task { @MainActor in
            _ = await runner.run(macro: cyborgMacro, allMacros: [cyborgMacro])
        }
        for _ in 0..<60 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        await pumpMainRunLoop()
        XCTAssertEqual(statusCallbackCount, 3)

        runner.resumeCyborgWait()
        await runTask.value
        for _ in 0..<40 where statusCallbackCount < 4 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await pumpMainRunLoop()
        XCTAssertEqual(statusCallbackCount, 4)

        // 3. Unrelated preference changes do not fire status icon callbacks.
        appState.preferences.enableMouseWiggleAbort.toggle()
        appState.preferences.insertWaitThresholdEnabled.toggle()
        appState.preferences.confirmURLTriggers.toggle()
        appState.preferences.quickLauncherHotkey = Keystroke(key: .k, modifiers: [.option, .command])
        XCTAssertEqual(statusCallbackCount, 4)

        // 4. Toggling showMenuBarIcon off (even with hideMainWindowOnClose guardrail) and back on fires once each.
        appState.preferences.showMenuBarIcon = false
        XCTAssertEqual(statusCallbackCount, 5)
        XCTAssertFalse(appState.preferences.hideMainWindowOnClose)

        appState.preferences.showMenuBarIcon = true
        XCTAssertEqual(statusCallbackCount, 6)

        // 5. Changing cyborgContinueHotkey fires once; setting the same value does not re-fire.
        let newContinueHotkey = Keystroke(key: .space, modifiers: [.control, .option])
        appState.preferences.cyborgContinueHotkey = newContinueHotkey
        XCTAssertEqual(statusCallbackCount, 7)

        appState.preferences.cyborgContinueHotkey = newContinueHotkey
        XCTAssertEqual(statusCallbackCount, 7)
    }

    func testMenuNeedsUpdatePopulatesStatusMenuLazilyAndDefersRunMacrosSubmenu() throws {
        let macros = makeMacroLibrary(count: 100)
        let appState = try makeAppState(macros: macros)
        let delegate = AppDelegate(appState: appState)
        let statusMenu = NSMenu()
        statusMenu.delegate = delegate
        delegate.statusMenu = statusMenu

        // Status menu starts empty until opened.
        XCTAssertTrue(statusMenu.items.isEmpty)
        XCTAssertNil(delegate.runMacrosSubmenu)

        // Opening the status menu populates top-level items while leaving Run Macro submenu empty.
        delegate.menuNeedsUpdate(statusMenu)
        XCTAssertFalse(statusMenu.items.isEmpty)

        let runSubmenu = try XCTUnwrap(delegate.runMacrosSubmenu)
        XCTAssertTrue(runSubmenu.delegate === delegate)
        XCTAssertTrue(runSubmenu.items.isEmpty)

        // Opening Run Macro submenu populates one item per macro lazily.
        delegate.menuNeedsUpdate(runSubmenu)
        XCTAssertEqual(runSubmenu.items.count, 100)
        XCTAssertEqual(runSubmenu.items.first?.title, "Macro 0")
        XCTAssertEqual(runSubmenu.items.first?.representedObject as? UUID, macros[0].id)

        // Empty macro library shows disabled "No macros yet" item when submenu opens.
        appState.macros = []
        delegate.menuNeedsUpdate(runSubmenu)
        XCTAssertEqual(runSubmenu.items.count, 1)
        XCTAssertEqual(runSubmenu.items[0].title, "No macros yet")
        XCTAssertFalse(runSubmenu.items[0].isEnabled)
    }

    func testUpdateStatusIconCachesRenderedStateAndResetsWhenCleared() throws {
        let appState = try makeAppState(macros: [])
        let delegate = AppDelegate(appState: appState)
        let button = NSButton()

        // First render populates the idle icon and caches the state.
        XCTAssertTrue(delegate.updateStatusIcon(on: button))
        let idleImage = try XCTUnwrap(button.image)
        XCTAssertTrue(idleImage.isTemplate)
        XCTAssertNil(button.contentTintColor)
        XCTAssertEqual(delegate.lastRenderedStatusIconState, .idle)

        // Repeated idle update skips NSImage allocation and preserves the existing image instance.
        XCTAssertFalse(delegate.updateStatusIcon(on: button))
        XCTAssertTrue(button.image === idleImage)

        // Transitioning to recording updates image, template flag, and red tint.
        appState.recorder.startRecording()
        defer { _ = appState.recorder.stopRecording() }
        XCTAssertTrue(delegate.updateStatusIcon(on: button))
        let recordingImage = try XCTUnwrap(button.image)
        XCTAssertFalse(recordingImage.isTemplate)
        XCTAssertEqual(button.contentTintColor, .systemRed)
        XCTAssertEqual(delegate.lastRenderedStatusIconState, .recording)

        // Repeated recording update is skipped.
        XCTAssertFalse(delegate.updateStatusIcon(on: button))
        XCTAssertTrue(button.image === recordingImage)

        // Clearing cached state (as on statusItem removal) forces a fresh render on the next button.
        delegate.lastRenderedStatusIconState = nil
        let recreatedButton = NSButton()
        XCTAssertTrue(delegate.updateStatusIcon(on: recreatedButton))
        XCTAssertNotNil(recreatedButton.image)
        XCTAssertEqual(delegate.lastRenderedStatusIconState, .recording)
    }
}
