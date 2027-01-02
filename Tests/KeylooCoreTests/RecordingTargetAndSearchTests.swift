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
    private func makeAppState(macros: [Macro], isAccessibilityTrusted: Bool = true) async throws -> AppState {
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
        await appState.waitForInitialLoad()
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        return appState
    }

    func testStartAndStopRecordingTracksNewMacroTarget() async throws {
        let appState = try await makeAppState(macros: [Macro(name: "Existing")])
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

    func testStartAndStopRecordingTracksAppendTarget() async throws {
        let first = Macro(name: "First")
        let second = Macro(name: "Second")
        let appState = try await makeAppState(macros: [first, second])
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

    func testToggleQuickRecordStartsNewMacroAndStopsCleanly() async throws {
        let appState = try await makeAppState(macros: [Macro(name: "Existing")])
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
}
