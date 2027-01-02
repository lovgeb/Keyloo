import CoreGraphics
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class StubEventTapHandle: EventTapHandle {
    func setEnabled(_ enabled: Bool) {}
    func invalidate() {}
}

private final class StubEventTapBackend: EventTapBackend {
    let trusted: Bool

    init(trusted: Bool) {
        self.trusted = trusted
    }

    func isAccessibilityTrusted() -> Bool {
        trusted
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        trusted ? StubEventTapHandle() : nil
    }
}

@MainActor
final class RecordingTargetAndSearchTests: XCTestCase {
    private func makeAppState(macros: [Macro], isAccessibilityTrusted: Bool = true) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-recording-target-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let permissions = PermissionsManager(
            trustProvider: { isAccessibilityTrusted },
            promptTrustProvider: { isAccessibilityTrusted },
            notificationCenter: NotificationCenter()
        )
        let eventMonitor = SystemEventMonitor(backend: StubEventTapBackend(trusted: isAccessibilityTrusted))
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            permissions: permissions,
            eventMonitor: eventMonitor
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        return appState
    }

    func testStartAndStopRecordingTracksNewMacroTarget() throws {
        let appState = try makeAppState(macros: [Macro(name: "Existing")])
        defer { appState.stopRecording() }
        XCTAssertNil(appState.activeRecordingTarget)
        XCTAssertNil(appState.recordingStore.activeTarget)

        appState.startRecording(into: nil)
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .newMacro)
        XCTAssertEqual(appState.recordingStore.activeTarget, .newMacro)

        // Starting another target while already recording must not overwrite the active target.
        let existingID = try XCTUnwrap(appState.macros.first?.id)
        appState.startRecording(into: existingID)
        XCTAssertEqual(appState.activeRecordingTarget, .newMacro)

        appState.stopRecording()
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)
        XCTAssertNil(appState.recordingStore.activeTarget)
    }

    func testStartAndStopRecordingTracksAppendTarget() throws {
        let first = Macro(name: "First")
        let second = Macro(name: "Second")
        let appState = try makeAppState(macros: [first, second])
        defer { appState.stopRecording() }

        appState.startRecording(into: first.id)
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .appendToMacro(first.id))
        XCTAssertEqual(appState.recordingStore.activeTarget, .appendToMacro(first.id))

        // Starting recording for a different target while active must be ignored.
        appState.startRecording(into: second.id)
        XCTAssertEqual(appState.activeRecordingTarget, .appendToMacro(first.id))

        appState.stopRecording()
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)
        XCTAssertNil(appState.recordingStore.activeTarget)
    }

    func testToggleQuickRecordStartsNewMacroAndStopsCleanly() throws {
        let appState = try makeAppState(macros: [Macro(name: "Existing")])
        defer { appState.stopRecording() }

        appState.toggleQuickRecord()
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .newMacro)

        appState.toggleQuickRecord()
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)
    }

    func testSearchStoreEmptyAndUnmatchedFilteringAndClear() {
        let searchStore = MacroSearchStore()
        let standup = Macro(name: "Morning Standup")
        let deploy = Macro(name: "Deploy Release")

        XCTAssertTrue(searchStore.filteredMacros(from: []).isEmpty)

        searchStore.searchQuery = "invoice"
        XCTAssertTrue(searchStore.filteredMacros(from: [standup, deploy]).isEmpty)

        searchStore.searchQuery = ""
        XCTAssertEqual(searchStore.filteredMacros(from: [standup, deploy]).map(\.id), [standup.id, deploy.id])
    }

    func testDiscardRecordingStopsRecorderWithoutModifyingLibraryOrUndoStack() throws {
        let existing = Macro(name: "Existing", actions: [MacroAction(kind: .typedText(text: "Keep"))])
        let appState = try makeAppState(macros: [existing])
        defer { appState.discardRecording() }

        appState.startRecording(into: existing.id)
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .appendToMacro(existing.id))

        appState.discardRecording()
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)
        XCTAssertNil(appState.recordingStore.activeTarget)
        XCTAssertEqual(appState.macros, [existing])
        XCTAssertFalse(appState.canUndo)
        XCTAssertFalse(appState.canRedo)
        XCTAssertEqual(appState.statusMessage, "Recording discarded")
    }

    func testDoubleEscapeDuringRecordingDiscardsWithoutSaving() async throws {
        let existing = Macro(name: "Existing")
        let appState = try makeAppState(macros: [existing])
        defer { appState.discardRecording() }

        appState.startRecording(into: nil)
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertEqual(appState.activeRecordingTarget, .newMacro)

        let escape = Keystroke(key: .escape)
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 10.0))
        XCTAssertTrue(appState.shortcutRecognizer.handleKeystroke(escape, now: 10.1))

        for _ in 0..<50 where appState.recorder.isRecording {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.activeRecordingTarget)
        XCTAssertEqual(appState.macros, [existing])
        XCTAssertFalse(appState.canUndo)
        XCTAssertEqual(appState.statusMessage, "Recording discarded")
    }

    func testRecordingTargetLabelFormatsNewAndAppendTargets() {
        let named = Macro(name: "Deploy Release")
        let blank = Macro(name: "   ")

        XCTAssertEqual(
            FloatingHUDPanel.recordingTargetLabel(for: .newMacro, macros: [named]),
            "New Macro"
        )
        XCTAssertEqual(
            FloatingHUDPanel.recordingTargetLabel(for: nil, macros: [named]),
            "New Macro"
        )
        XCTAssertEqual(
            FloatingHUDPanel.recordingTargetLabel(for: .appendToMacro(named.id), macros: [named]),
            "Appending to Deploy Release"
        )
        XCTAssertEqual(
            FloatingHUDPanel.recordingTargetLabel(for: .appendToMacro(blank.id), macros: [blank]),
            "Appending to Untitled Macro"
        )
        XCTAssertEqual(
            FloatingHUDPanel.recordingTargetLabel(for: .appendToMacro(UUID()), macros: [named]),
            "New Macro"
        )
    }

    func testElementPickingShowsHUDWhenMainWindowIsKeyAndCancelsCleanly() throws {
        let clickAction = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .uiElement,
                elementTarget: AXElementTarget(role: "AXButton", title: "Submit"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        let macro = Macro(name: "Submit Form", actions: [clickAction])
        let appState = try makeAppState(macros: [macro])
        defer { appState.cancelElementPicking() }

        var showHUDCount = 0
        var statusIconUpdates = 0
        appState.isMainWindowKey = { true }
        appState.onShowHUD = { showHUDCount += 1 }
        appState.onStatusIconStateChanged = { statusIconUpdates += 1 }

        appState.repickClickElement(actionID: clickAction.id, in: macro.id)
        XCTAssertTrue(appState.recorder.isPickingElement)
        XCTAssertGreaterThan(showHUDCount, 0)
        XCTAssertGreaterThan(statusIconUpdates, 0)

        appState.cancelElementPicking()
        XCTAssertFalse(appState.recorder.isPickingElement)
        XCTAssertEqual(appState.macros, [macro])
        XCTAssertFalse(appState.canUndo)
        XCTAssertEqual(appState.statusMessage, "Element picking cancelled")
    }

    func testCanRepickFailedActionAndRepickFailedElementFlow() throws {
        let clickAction = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .uiElement,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        let textAction = MacroAction(kind: .typedText(text: "Hello"))
        let macro = Macro(name: "Save Flow", actions: [clickAction, textAction])
        let appState = try makeAppState(macros: [macro])
        defer { appState.cancelElementPicking() }

        let eligibleFailure = MacroRunFailure(
            macroID: macro.id,
            macroName: macro.name,
            failedActionID: clickAction.id,
            failedStepIndex: 1,
            totalSteps: 2,
            failedActionSummary: clickAction.summary,
            errorKind: .elementNotFound,
            message: "Could not find UI element Save"
        )
        let permissionFailure = MacroRunFailure(
            macroID: macro.id,
            macroName: macro.name,
            failedActionID: clickAction.id,
            failedStepIndex: 1,
            totalSteps: 2,
            failedActionSummary: clickAction.summary,
            errorKind: .accessibilityPermissionMissing,
            message: "Accessibility permission required"
        )
        let nonClickFailure = MacroRunFailure(
            macroID: macro.id,
            macroName: macro.name,
            failedActionID: textAction.id,
            failedStepIndex: 2,
            totalSteps: 2,
            failedActionSummary: textAction.summary,
            errorKind: .elementNotFound,
            message: "Element not found"
        )
        let otherErrorFailure = MacroRunFailure(
            macroID: macro.id,
            macroName: macro.name,
            failedActionID: clickAction.id,
            failedStepIndex: 1,
            totalSteps: 2,
            failedActionSummary: clickAction.summary,
            errorKind: .appNotFound,
            message: "App not found"
        )

        XCTAssertTrue(appState.canRepickFailedAction(for: eligibleFailure))
        XCTAssertFalse(appState.canRepickFailedAction(for: permissionFailure))
        XCTAssertFalse(appState.canRepickFailedAction(for: nonClickFailure))
        XCTAssertFalse(appState.canRepickFailedAction(for: otherErrorFailure))

        var showHUDCount = 0
        appState.isMainWindowKey = { true }
        appState.onShowHUD = { showHUDCount += 1 }

        appState.repickFailedElement(eligibleFailure)
        XCTAssertEqual(appState.selectedMacroID, macro.id)
        XCTAssertEqual(appState.selectionStore.highlightedActionID, clickAction.id)
        XCTAssertTrue(appState.recorder.isPickingElement)
        XCTAssertGreaterThan(showHUDCount, 0)
    }
}
