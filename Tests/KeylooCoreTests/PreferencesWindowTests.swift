import AppKit
import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class PreferencesWindowTests: XCTestCase {
    private func makeAppState() throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-preferences-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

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

    func testPreferencesTabDefinitionsMatchExpectedOrderAndSymbols() {
        XCTAssertEqual(
            PreferencesTab.allCases.map(\.title),
            ["General", "Hotkeys", "Permissions", "Import / Export"]
        )
        XCTAssertEqual(
            PreferencesTab.allCases.map(\.symbolName),
            ["gearshape", "command", "lock.shield", "arrow.up.arrow.down"]
        )
    }

    func testPreferencesTabControllerUsesToolbarStyleAndTitle() throws {
        _ = NSApplication.shared
        let appState = try makeAppState()
        let controller = PreferencesTabViewController(appState: appState)

        XCTAssertEqual(controller.tabStyle, .toolbar)
        XCTAssertEqual(controller.tabViewItems.count, PreferencesTab.allCases.count)
        XCTAssertEqual(
            controller.tabViewItems.map(\.label),
            ["General", "Hotkeys", "Permissions", "Import / Export"]
        )
        XCTAssertEqual(controller.activeTabTitle, "General")

        let window = NSWindow(contentViewController: controller)
        window.title = controller.activeTabTitle
        window.toolbarStyle = .preference
        XCTAssertEqual(window.toolbarStyle, .preference)
        XCTAssertEqual(window.title, "General")

        controller.selectedTabViewItemIndex = 2
        XCTAssertEqual(controller.activeTabTitle, "Permissions")
        XCTAssertEqual(window.title, "Permissions")

        controller.selectedTabViewItemIndex = 3
        XCTAssertEqual(controller.activeTabTitle, "Import / Export")
        XCTAssertEqual(window.title, "Import / Export")
    }

    func testGrantAccessProminenceDemotesWhenAccessibilityIsGranted() {
        XCTAssertTrue(PreferencesView.shouldHighlightGrantAccess(isAccessibilityTrusted: false))
        XCTAssertFalse(PreferencesView.shouldHighlightGrantAccess(isAccessibilityTrusted: true))
    }
}
