import CoreGraphics
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class UntrustedEventTapBackend: EventTapBackend {
    func isAccessibilityTrusted() -> Bool {
        false
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        nil
    }
}

private final class AccessibilityMissingExecutor: MacroActionExecutor, @unchecked Sendable {
    func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        throw MacroRunnerError.accessibilityPermissionMissing
    }
}

@MainActor
final class AccessibilityPermissionPromptTests: XCTestCase {
    private struct TestHarness {
        let appState: AppState
        let permissions: PermissionsManager
        let runner: MacroRunner
        let getRefreshCount: () -> Int
        let getPromptCount: () -> Int
        let getOpenSettingsCount: () -> Int
    }

    private func makeUntrustedHarness(
        macros: [Macro] = [],
        executor: MacroActionExecutor? = nil
    ) throws -> TestHarness {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-permission-prompt-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        try persistence.save(macros)

        var refreshCount = 0
        var promptCount = 0
        var openSettingsCount = 0
        let permissions = PermissionsManager(
            trustProvider: {
                refreshCount += 1
                return false
            },
            promptTrustProvider: {
                promptCount += 1
                return false
            },
            openAccessibilitySettingsHandler: {
                openSettingsCount += 1
            },
            notificationCenter: NotificationCenter()
        )
        let runner = executor.map { MacroRunner(executor: $0) } ?? MacroRunner()
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            runner: runner,
            permissions: permissions,
            eventMonitor: SystemEventMonitor(backend: UntrustedEventTapBackend())
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        return TestHarness(
            appState: appState,
            permissions: permissions,
            runner: runner,
            getRefreshCount: { refreshCount },
            getPromptCount: { promptCount },
            getOpenSettingsCount: { openSettingsCount }
        )
    }

    func testStartRecordingWhenUntrustedShowsOnlyAlert() throws {
        let macro = Macro(name: "Record Target")
        let harness = try makeUntrustedHarness(macros: [macro])
        defer { harness.permissions.stopMonitoring() }

        var presentedAlerts: [AlertPresentation] = []
        harness.appState.onPresentAlert = { presentedAlerts.append($0) }

        harness.appState.startRecording(into: macro.id)

        XCTAssertFalse(harness.appState.recorder.isRecording)
        XCTAssertEqual(harness.getPromptCount(), 0)
        XCTAssertEqual(harness.getOpenSettingsCount(), 0)
        XCTAssertEqual(presentedAlerts.count, 1)

        let alert = try XCTUnwrap(presentedAlerts.first)
        XCTAssertEqual(alert.title, "Accessibility Permission Required")
        XCTAssertEqual(alert.primaryAction?.title, "Grant Access")
        XCTAssertEqual(alert.secondaryAction?.title, "Open Settings")

        // First Grant Access click triggers the macOS prompt.
        alert.primaryAction?.handler()
        XCTAssertEqual(harness.getPromptCount(), 1)
        XCTAssertEqual(harness.getOpenSettingsCount(), 0)

        // Repeat Grant Access click while still untrusted falls back to opening System Settings.
        alert.primaryAction?.handler()
        XCTAssertEqual(harness.getPromptCount(), 1)
        XCTAssertEqual(harness.getOpenSettingsCount(), 1)

        // Open Settings secondary action opens System Settings directly.
        alert.secondaryAction?.handler()
        XCTAssertEqual(harness.getOpenSettingsCount(), 2)
    }

    func testRepickClickElementWhenUntrustedShowsOnlyAlert() throws {
        let clickAction = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        let macro = Macro(name: "Click Target", actions: [clickAction])
        let harness = try makeUntrustedHarness(macros: [macro])
        defer { harness.permissions.stopMonitoring() }

        var presentedAlerts: [AlertPresentation] = []
        harness.appState.onPresentAlert = { presentedAlerts.append($0) }

        harness.appState.repickClickElement(actionID: clickAction.id, in: macro.id)

        XCTAssertFalse(harness.appState.recorder.isPickingElement)
        XCTAssertEqual(harness.getPromptCount(), 0)
        XCTAssertEqual(harness.getOpenSettingsCount(), 0)
        XCTAssertEqual(presentedAlerts.count, 1)

        let alert = try XCTUnwrap(presentedAlerts.first)
        XCTAssertEqual(alert.title, "Accessibility Permission Required")
        XCTAssertEqual(alert.primaryAction?.title, "Grant Access")
        XCTAssertEqual(alert.secondaryAction?.title, "Open Settings")

        alert.primaryAction?.handler()
        XCTAssertEqual(harness.getPromptCount(), 1)
        XCTAssertEqual(harness.getOpenSettingsCount(), 0)

        alert.secondaryAction?.handler()
        XCTAssertEqual(harness.getOpenSettingsCount(), 1)
    }

    func testAccessibilityRunFailureShowsOnlyHUDWithoutAlert() async throws {
        let macro = Macro(
            name: "Type Greeting",
            actions: [MacroAction(kind: .typedText(text: "Hello"))]
        )
        let harness = try makeUntrustedHarness(
            macros: [macro],
            executor: AccessibilityMissingExecutor()
        )
        defer { harness.permissions.stopMonitoring() }

        var showMainWindowCount = 0
        var showHUDCount = 0
        var presentedAlerts: [AlertPresentation] = []
        harness.appState.onShowMainWindow = { showMainWindowCount += 1 }
        harness.appState.onShowHUD = { showHUDCount += 1 }
        harness.appState.onPresentAlert = { presentedAlerts.append($0) }

        let refreshesBeforeRun = harness.getRefreshCount()
        let log = await harness.runner.run(macro: macro, allMacros: harness.appState.macros)

        // Allow RunLoop.main publisher sink for runner.$lastFailure to update HUD visibility.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertFalse(log.succeeded)
        XCTAssertEqual(log.errorKind, .accessibilityPermissionMissing)
        XCTAssertEqual(harness.runner.lastFailure?.errorKind, .accessibilityPermissionMissing)
        XCTAssertGreaterThan(harness.getRefreshCount(), refreshesBeforeRun)
        XCTAssertGreaterThanOrEqual(showHUDCount, 1)
        XCTAssertEqual(showMainWindowCount, 0)
        XCTAssertTrue(presentedAlerts.isEmpty)
        XCTAssertEqual(harness.getPromptCount(), 0)
        XCTAssertEqual(harness.getOpenSettingsCount(), 0)
    }
}
