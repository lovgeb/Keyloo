import AppKit
import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class FloatingPanelAccessibilityTests: XCTestCase {
    private func makeAppState(macros: [Macro] = []) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-panel-a11y-tests-\(UUID().uuidString)", isDirectory: true)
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

    func testFloatingHostingPanelAssignsTitleAccessibilityTitleAndChromeFlags() {
        let hiddenChromePanel = FloatingHostingPanel(
            title: "Custom Floating Panel",
            contentSize: NSSize(width: 320, height: 180),
            styleMask: [.titled, .fullSizeContentView],
            isInteractive: true,
            hideTitleBarChrome: true
        )
        XCTAssertEqual(hiddenChromePanel.title, "Custom Floating Panel")
        XCTAssertEqual(hiddenChromePanel.accessibilityTitle(), "Custom Floating Panel")
        XCTAssertEqual(hiddenChromePanel.titleVisibility, .hidden)
        XCTAssertTrue(hiddenChromePanel.titlebarAppearsTransparent)
        XCTAssertTrue(hiddenChromePanel.canBecomeKey)
        XCTAssertFalse(hiddenChromePanel.canBecomeMain)

        let standardChromePanel = FloatingHostingPanel(
            title: "  Trimmed Panel Title  ",
            contentSize: NSSize(width: 300, height: 140),
            styleMask: [.titled],
            isInteractive: false,
            hideTitleBarChrome: false
        )
        XCTAssertEqual(standardChromePanel.title, "Trimmed Panel Title")
        XCTAssertEqual(standardChromePanel.accessibilityTitle(), "Trimmed Panel Title")
        XCTAssertEqual(standardChromePanel.titleVisibility, .visible)
    }

    func testFloatingPanelSubclassesAssignDescriptiveTitlesAndPreserveHUDNonActivatingStyle() throws {
        let appState = try makeAppState()

        let conflictPanel = ConflictPalettePanel(appState: appState)
        XCTAssertEqual(conflictPanel.title, "Conflict Palette")
        XCTAssertEqual(conflictPanel.accessibilityTitle(), "Conflict Palette")
        XCTAssertEqual(conflictPanel.titleVisibility, .hidden)
        XCTAssertTrue(conflictPanel.canBecomeKey)
        XCTAssertFalse(conflictPanel.canBecomeMain)

        let quickLauncherPanel = QuickLauncherPanel(appState: appState)
        XCTAssertEqual(quickLauncherPanel.title, "Quick Launcher")
        XCTAssertEqual(quickLauncherPanel.accessibilityTitle(), "Quick Launcher")
        XCTAssertEqual(quickLauncherPanel.titleVisibility, .hidden)
        XCTAssertTrue(quickLauncherPanel.canBecomeKey)
        XCTAssertFalse(quickLauncherPanel.canBecomeMain)

        let repeatPanel = RepeatMacroPanel(appState: appState)
        XCTAssertEqual(repeatPanel.title, "Repeat Macro")
        XCTAssertEqual(repeatPanel.accessibilityTitle(), "Repeat Macro")
        XCTAssertEqual(repeatPanel.titleVisibility, .hidden)
        XCTAssertTrue(repeatPanel.canBecomeKey)
        XCTAssertFalse(repeatPanel.canBecomeMain)

        let hudPanel = FloatingHUDPanel(appState: appState)
        XCTAssertEqual(hudPanel.title, "Keyloo Status")
        XCTAssertEqual(hudPanel.accessibilityTitle(), "Keyloo Status")
        XCTAssertFalse(hudPanel.isInteractive)
        XCTAssertTrue(hudPanel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(hudPanel.styleMask.contains(.borderless))
    }

    func testSearchResultsAnnouncementFormattingForCountsAndEmptyStates() {
        XCTAssertEqual(
            QuickLauncherMatcher.searchResultsAnnouncement(resultCount: 0, totalMacroCount: 0),
            "No macros yet"
        )
        XCTAssertEqual(
            QuickLauncherMatcher.searchResultsAnnouncement(resultCount: 0, totalMacroCount: 5),
            "No matching macros"
        )
        XCTAssertEqual(
            QuickLauncherMatcher.searchResultsAnnouncement(resultCount: 1, totalMacroCount: 5),
            "1 matching macro"
        )
        XCTAssertEqual(
            QuickLauncherMatcher.searchResultsAnnouncement(resultCount: 4, totalMacroCount: 10),
            "4 matching macros"
        )
    }

    func testConflictPaletteReturnKeyGuardDefersWhenDismissButtonFocused() {
        XCTAssertFalse(ConflictPalettePanel.shouldHandleReturnKey(focusedTarget: .dismissButton))
        XCTAssertTrue(ConflictPalettePanel.shouldHandleReturnKey(focusedTarget: .row(UUID())))
        XCTAssertTrue(ConflictPalettePanel.shouldHandleReturnKey(focusedTarget: nil))
    }

    func testTriggerKeyBadgeScaledMetricDefaultsToExpectedSize() {
        let metrics = KeylooScaledMetrics()
        XCTAssertEqual(metrics.triggerKeyBadgeSize, 26, accuracy: 0.5)
    }

    func testAccessibilityAnnouncerDeduplicatesRapidIdenticalStatusAnnouncements() {
        var now: TimeInterval = 100.0
        var posted: [(String, NSAccessibilityPriorityLevel)] = []
        let announcer = AccessibilityAnnouncer(
            deduplicationWindow: 0.75,
            nowProvider: { now },
            poster: { message, priority in
                posted.append((message, priority))
            }
        )

        announcer.announce("Failed to copy run URL", priority: .high)
        now += 0.1
        announcer.announce("Failed to copy run URL", priority: .high)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].0, "Failed to copy run URL")
        XCTAssertEqual(posted[0].1, .high)

        now += 1.0
        announcer.announce("Failed to copy run URL", priority: .high)
        XCTAssertEqual(posted.count, 2)
    }
}
