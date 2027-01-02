import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import SwiftUI
import XCTest

@MainActor
final class HotkeyCaptureCoordinatorTests: XCTestCase {
    private final class MonitorTracker {
        private var nextID = 0
        var activeMasks: [Int: NSEvent.EventTypeMask] = [:]
        var installCount = 0
        var removeCount = 0

        func install(mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
            nextID += 1
            let token = nextID
            activeMasks[token] = mask
            installCount += 1
            return token
        }

        func remove(_ monitor: Any) {
            if let token = monitor as? Int {
                activeMasks.removeValue(forKey: token)
            }
            removeCount += 1
        }

        var activeKeyDownMonitorCount: Int {
            activeMasks.values.filter { $0.contains(.keyDown) }.count
        }
    }

    private func makeIsolatedAppState(
        coordinator: HotkeyCaptureCoordinator? = nil,
        suiteName: String = "keyloo-capture-tests-\(UUID().uuidString)"
    ) throws -> (appState: AppState, userDefaults: UserDefaults) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-capture-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

        let resolvedCoordinator = coordinator ?? HotkeyCaptureCoordinator()
        let userDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        userDefaults.removePersistentDomain(forName: suiteName)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            hotkeyCaptureCoordinator: resolvedCoordinator
        )
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        return (appState, userDefaults)
    }

    func testHotkeyCaptureActionModesForEscapeDeleteAndTab() {
        // Clearable shortcut mode: Escape cancels, Delete clears, Tab and Shift+Tab cancel and pass through
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.escape.virtualKeyCode,
                modifiers: [],
                mode: .clearableShortcut
            ),
            .cancel
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.delete.virtualKeyCode,
                modifiers: [],
                mode: .clearableShortcut
            ),
            .clear
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [],
                mode: .clearableShortcut
            ),
            .cancelAndPassThrough
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [.shift],
                mode: .clearableShortcut
            ),
            .cancelAndPassThrough
        )

        // Required keystroke mode: Escape, Delete, Tab, and Shift+Tab record as valid keystrokes
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.escape.virtualKeyCode,
                modifiers: [],
                mode: .requiredKeystroke
            ),
            .record(Keystroke(key: .escape, modifiers: []))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.delete.virtualKeyCode,
                modifiers: [],
                mode: .requiredKeystroke
            ),
            .record(Keystroke(key: .delete, modifiers: []))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [],
                mode: .requiredKeystroke
            ),
            .record(Keystroke(key: .tab, modifiers: []))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [.shift],
                mode: .requiredKeystroke
            ),
            .record(Keystroke(key: .tab, modifiers: [.shift]))
        )
    }

    func testCoordinatorRecordsTabAndShiftTabInRequiredKeystrokeMode() {
        let tracker = MonitorTracker()
        let center = NotificationCenter()
        var announcements: [String] = []
        let coordinator = HotkeyCaptureCoordinator(
            installLocalMonitor: { mask, handler in tracker.install(mask: mask, handler: handler) },
            removeLocalMonitor: { monitor in tracker.remove(monitor) },
            notificationCenter: center,
            announceHandler: { announcements.append($0) }
        )

        let recorderID = UUID()
        var recorded: Keystroke?

        coordinator.startCapture(
            for: recorderID,
            mode: .requiredKeystroke,
            onRecord: { recorded = $0 }
        )
        XCTAssertEqual(
            announcements.last,
            "Recording keystroke. Press any key, or click outside to cancel."
        )

        XCTAssertTrue(coordinator.handleKeyDown(keyCode: KeyCode.tab.virtualKeyCode, modifiers: []))
        XCTAssertEqual(recorded, Keystroke(key: .tab, modifiers: []))
        XCTAssertFalse(coordinator.isCapturing)

        recorded = nil
        coordinator.startCapture(
            for: recorderID,
            mode: .requiredKeystroke,
            onRecord: { recorded = $0 }
        )
        XCTAssertTrue(coordinator.handleKeyDown(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.shift]))
        XCTAssertEqual(recorded, Keystroke(key: .tab, modifiers: [.shift]))
        XCTAssertFalse(coordinator.isCapturing)
    }

    func testCoordinatorSingleActiveRecorderHandoffAndSingleKeyDownMonitor() {
        let tracker = MonitorTracker()
        let center = NotificationCenter()
        var announcements: [String] = []
        let coordinator = HotkeyCaptureCoordinator(
            installLocalMonitor: { mask, handler in tracker.install(mask: mask, handler: handler) },
            removeLocalMonitor: { monitor in tracker.remove(monitor) },
            notificationCenter: center,
            announceHandler: { announcements.append($0) }
        )

        let recorderA = UUID()
        let recorderB = UUID()
        var recorderAStates: [Bool] = []
        var recorderBStates: [Bool] = []
        var recordedForB: Keystroke?

        coordinator.startCapture(
            for: recorderA,
            mode: .clearableShortcut,
            onRecord: { _ in XCTFail("Recorder A should not receive keystrokes after handoff") },
            onRecordingStateChanged: { recorderAStates.append($0) }
        )
        XCTAssertEqual(coordinator.activeRecorderID, recorderA)
        XCTAssertEqual(tracker.activeKeyDownMonitorCount, 1)
        XCTAssertEqual(recorderAStates, [true])

        // Activating recorder B cleanly ends recorder A while keeping a single .keyDown monitor
        coordinator.startCapture(
            for: recorderB,
            mode: .requiredKeystroke,
            onRecord: { recordedForB = $0 },
            onRecordingStateChanged: { recorderBStates.append($0) }
        )
        XCTAssertEqual(coordinator.activeRecorderID, recorderB)
        XCTAssertFalse(coordinator.isCapturing(recorderA))
        XCTAssertTrue(coordinator.isCapturing(recorderB))
        XCTAssertEqual(tracker.activeKeyDownMonitorCount, 1)
        XCTAssertEqual(recorderAStates, [true, false])
        XCTAssertEqual(recorderBStates, [true])

        // Stopping inactive recorder A must not cancel active recorder B
        coordinator.stopCapture(for: recorderA, announceCancellation: true)
        XCTAssertEqual(coordinator.activeRecorderID, recorderB)
        XCTAssertEqual(tracker.activeKeyDownMonitorCount, 1)

        // Pressing Escape in requiredKeystroke mode records Escape for recorder B and cleans up monitors
        let consumed = coordinator.handleKeyDown(keyCode: KeyCode.escape.virtualKeyCode, modifiers: [])
        XCTAssertTrue(consumed)
        XCTAssertEqual(recordedForB, Keystroke(key: .escape, modifiers: []))
        XCTAssertNil(coordinator.activeRecorderID)
        XCTAssertEqual(tracker.activeKeyDownMonitorCount, 0)
        XCTAssertTrue(tracker.activeMasks.isEmpty)
        XCTAssertEqual(recorderBStates, [true, false])
        XCTAssertFalse(announcements.isEmpty)
    }

    func testCoordinatorDismissesOnClickOutsideWindowResignKeyAndAppResignActive() {
        let tracker = MonitorTracker()
        let center = NotificationCenter()
        let coordinator = HotkeyCaptureCoordinator(
            installLocalMonitor: { mask, handler in tracker.install(mask: mask, handler: handler) },
            removeLocalMonitor: { monitor in tracker.remove(monitor) },
            notificationCenter: center,
            announceHandler: { _ in }
        )

        let recorderID = UUID()

        // 1. Click inside active recorder does not cancel; click outside cancels and removes monitors
        coordinator.startCapture(for: recorderID, mode: .clearableShortcut, onRecord: { _ in })
        coordinator.handleMouseDown(isInsideActiveRecorder: true)
        XCTAssertTrue(coordinator.isCapturing(recorderID))
        coordinator.handleMouseDown(isInsideActiveRecorder: false)
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertTrue(tracker.activeMasks.isEmpty)

        // 2. Window resigning key focus cancels capture
        coordinator.startCapture(for: recorderID, mode: .clearableShortcut, onRecord: { _ in })
        XCTAssertTrue(coordinator.isCapturing)
        center.post(name: NSWindow.didResignKeyNotification, object: nil)
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertTrue(tracker.activeMasks.isEmpty)

        // 3. Application resigning active cancels capture
        coordinator.startCapture(for: recorderID, mode: .clearableShortcut, onRecord: { _ in })
        XCTAssertTrue(coordinator.isCapturing)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertTrue(tracker.activeMasks.isEmpty)
    }

    func testCoordinatorDrivesAppStateSuppressionAcrossHandoff() throws {
        let tracker = MonitorTracker()
        let center = NotificationCenter()
        let coordinator = HotkeyCaptureCoordinator(
            installLocalMonitor: { mask, handler in tracker.install(mask: mask, handler: handler) },
            removeLocalMonitor: { monitor in tracker.remove(monitor) },
            notificationCenter: center,
            announceHandler: { _ in }
        )
        let (appState, _) = try makeIsolatedAppState(coordinator: coordinator)

        let first = UUID()
        let second = UUID()
        XCTAssertFalse(appState.isRecordingHotkey)
        XCTAssertFalse(appState.shortcutRecognizer.suppressMacroTriggers)

        coordinator.startCapture(for: first, mode: .clearableShortcut, onRecord: { _ in })
        XCTAssertTrue(appState.isRecordingHotkey)
        XCTAssertTrue(appState.shortcutRecognizer.suppressMacroTriggers)

        // Switching directly to a second recorder keeps macro triggers suppressed
        coordinator.startCapture(for: second, mode: .requiredKeystroke, onRecord: { _ in })
        XCTAssertTrue(appState.isRecordingHotkey)
        XCTAssertTrue(appState.shortcutRecognizer.suppressMacroTriggers)

        // Stopping the first recorder (e.g., onDisappear) leaves suppression intact for the second
        coordinator.stopCapture(for: first, announceCancellation: false)
        XCTAssertTrue(appState.isRecordingHotkey)
        XCTAssertTrue(appState.shortcutRecognizer.suppressMacroTriggers)

        // Stopping the second recorder restores normal macro trigger handling
        coordinator.stopCapture(for: second, announceCancellation: false)
        XCTAssertFalse(appState.isRecordingHotkey)
        XCTAssertFalse(appState.shortcutRecognizer.suppressMacroTriggers)
    }

    func testPreferencesOptionalGlobalHotkeysBackwardCompatibleCodableAndNilPersistence() throws {
        // 1. Legacy JSON with missing hotkey keys preserves defaults
        let legacyJSON = Data("{\"launchAtLogin\":true}".utf8)
        let decodedLegacy = try JSONDecoder().decode(KeylooPreferences.self, from: legacyJSON)
        XCTAssertTrue(decodedLegacy.launchAtLogin)
        XCTAssertEqual(decodedLegacy.quickLauncherHotkey, KeylooPreferences.defaultQuickLauncherHotkey)
        XCTAssertEqual(decodedLegacy.quickRecordHotkey, KeylooPreferences.defaultQuickRecordHotkey)
        XCTAssertEqual(decodedLegacy.runLastRecordedHotkey, KeylooPreferences.defaultRunLastRecordedHotkey)
        XCTAssertEqual(decodedLegacy.repeatLastRecordedHotkey, KeylooPreferences.defaultRepeatLastRecordedHotkey)
        XCTAssertEqual(decodedLegacy.cyborgContinueHotkey, KeylooPreferences.defaultCyborgContinueHotkey)

        // 2. Clearing all four global hotkeys to nil persists across JSON encode/decode round-trip
        var cleared = KeylooPreferences()
        cleared.quickLauncherHotkey = nil
        cleared.quickRecordHotkey = nil
        cleared.runLastRecordedHotkey = nil
        cleared.repeatLastRecordedHotkey = nil

        let encodedCleared = try JSONEncoder().encode(cleared)
        let decodedCleared = try JSONDecoder().decode(KeylooPreferences.self, from: encodedCleared)
        XCTAssertNil(decodedCleared.quickLauncherHotkey)
        XCTAssertNil(decodedCleared.quickRecordHotkey)
        XCTAssertNil(decodedCleared.runLastRecordedHotkey)
        XCTAssertNil(decodedCleared.repeatLastRecordedHotkey)
        XCTAssertEqual(decodedCleared.cyborgContinueHotkey, KeylooPreferences.defaultCyborgContinueHotkey)
    }

    func testAppStateSkipsNilGlobalHotkeysInSyncAndDefinitions() throws {
        let suiteName = "keyloo-global-nil-tests-\(UUID().uuidString)"
        let (appState, _) = try makeIsolatedAppState(suiteName: suiteName)

        let defaultLauncher = KeylooPreferences.defaultQuickLauncherHotkey
        XCTAssertTrue(appState.shortcutRecognizer.globalActions.contains { $0.id == "quick-launcher" })
        XCTAssertTrue(appState.globalActionDefinitions.contains { $0.name == "Quick Launcher" })

        // Clearing Quick Launcher hotkey unregisters it and removes it from globalActionDefinitions
        appState.preferences.quickLauncherHotkey = nil
        XCTAssertFalse(appState.shortcutRecognizer.globalActions.contains { $0.id == "quick-launcher" })
        XCTAssertFalse(appState.globalActionDefinitions.contains { $0.name == "Quick Launcher" })
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(defaultLauncher))

        // Clearing remaining three optional global hotkeys leaves zero global actions registered
        appState.preferences.quickRecordHotkey = nil
        appState.preferences.runLastRecordedHotkey = nil
        appState.preferences.repeatLastRecordedHotkey = nil
        XCTAssertTrue(appState.shortcutRecognizer.globalActions.isEmpty)
        XCTAssertEqual(appState.globalActionDefinitions.map(\.name), ["Continue Cyborg Wait"])
    }

    func testHotkeyRecorderViewTypedInitializersAndModes() {
        let optionalBinding: Binding<Keystroke?> = .constant(Keystroke(key: .k, modifiers: [.command]))
        let clearable = HotkeyRecorderView(keystroke: optionalBinding)
        XCTAssertEqual(clearable.mode, .clearableShortcut)
        XCTAssertTrue(clearable.allowsClear)

        let requiredBinding: Binding<Keystroke> = .constant(Keystroke(key: .escape, modifiers: []))
        let required = HotkeyRecorderView(requiredKeystroke: requiredBinding)
        XCTAssertEqual(required.mode, .requiredKeystroke)
        XCTAssertFalse(required.allowsClear)
    }
}
