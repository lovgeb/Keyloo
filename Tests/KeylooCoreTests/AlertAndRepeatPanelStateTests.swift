import Combine
import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class AlertAndRepeatPanelStateTests: XCTestCase {
    private func makeAppState(macros: [Macro] = []) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-alert-repeat-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0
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

    func testShowAlertDeliversPresentationWithoutEmittingFeedbackStoreChange() throws {
        let appState = try makeAppState()

        var feedbackChangeCount = 0
        let cancellable = appState.feedbackStore.objectWillChange.sink {
            feedbackChangeCount += 1
        }
        defer { cancellable.cancel() }

        var presentedAlerts: [AlertPresentation] = []
        appState.onPresentAlert = { presentation in
            presentedAlerts.append(presentation)
        }

        var primaryInvoked = false
        var secondaryInvoked = false
        appState.showAlert(
            title: "Permission Required",
            message: "Enable Accessibility access to continue.",
            primaryAction: AlertRecoveryAction(title: "Open Settings") {
                primaryInvoked = true
            },
            secondaryAction: AlertRecoveryAction(title: "Grant Access") {
                secondaryInvoked = true
            }
        )

        XCTAssertEqual(feedbackChangeCount, 0)
        XCTAssertEqual(presentedAlerts.count, 1)

        let presentation = try XCTUnwrap(presentedAlerts.first)
        XCTAssertEqual(presentation.title, "Permission Required")
        XCTAssertEqual(presentation.message, "Enable Accessibility access to continue.")
        XCTAssertEqual(presentation.primaryAction?.title, "Open Settings")
        XCTAssertEqual(presentation.secondaryAction?.title, "Grant Access")

        presentation.primaryAction?.handler()
        presentation.secondaryAction?.handler()
        XCTAssertTrue(primaryInvoked)
        XCTAssertTrue(secondaryInvoked)
        XCTAssertEqual(feedbackChangeCount, 0)
    }

    func testPromptAndHideRepeatPanelTogglesVisibilityAndInvokesCallbacks() throws {
        let macro = Macro(name: "Daily Standup")
        let appState = try makeAppState(macros: [macro])

        var selectionChangeCount = 0
        let cancellable = appState.selectionStore.objectWillChange.sink {
            selectionChangeCount += 1
        }
        defer { cancellable.cancel() }

        var shownMacroIDs: [UUID] = []
        var hideCallCount = 0
        appState.onShowRepeatPanel = { target in
            shownMacroIDs.append(target.id)
        }
        appState.onHideRepeatPanel = {
            hideCallCount += 1
        }

        XCTAssertFalse(appState.isRepeatSheetVisible)
        XCTAssertFalse(appState.selectionStore.isRepeatSheetVisible)

        let targetApp = AppReference(bundleID: "com.example.TestApp", name: "TestApp")
        appState.promptRepeatMacro(macro, targetApp: targetApp)

        XCTAssertTrue(appState.isRepeatSheetVisible)
        XCTAssertTrue(appState.selectionStore.isRepeatSheetVisible)
        XCTAssertEqual(shownMacroIDs, [macro.id])
        XCTAssertEqual(hideCallCount, 0)
        XCTAssertEqual(selectionChangeCount, 0)

        appState.hideRepeatPanel(restorePreviousApp: false)

        XCTAssertFalse(appState.isRepeatSheetVisible)
        XCTAssertFalse(appState.selectionStore.isRepeatSheetVisible)
        XCTAssertEqual(hideCallCount, 1)
        XCTAssertEqual(selectionChangeCount, 0)
    }
}
