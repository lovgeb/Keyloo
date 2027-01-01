import Foundation
import Keyloo
import KeylooCore
import SwiftUI
import XCTest

final class ActionParameterEditingTests: XCTestCase {
    func testUpdatingClickStrategyInitializesMissingWindowAndScreenCoordinates() {
        let clickWithoutCoords = MacroActionKind.systemClick(
            button: .left,
            clickCount: 1,
            modifiers: [],
            strategy: .element,
            elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
            windowRelative: nil,
            screenPoint: nil,
            originalWindowSize: nil
        )

        let windowSwitched = clickWithoutCoords.updatingClickStrategy(.windowRelative)
        guard
            case .systemClick(
                let wButton,
                let wCount,
                let wMods,
                let wStrategy,
                let wElement,
                let wRel,
                let wScreen,
                _
            ) = windowSwitched
        else {
            return XCTFail("Expected .systemClick after switching to .windowRelative")
        }
        XCTAssertEqual(wButton, .left)
        XCTAssertEqual(wCount, 1)
        XCTAssertEqual(wMods, [])
        XCTAssertEqual(wStrategy, .windowRelative)
        XCTAssertEqual(wElement?.title, "Save")
        XCTAssertEqual(wRel, RelativePoint(x: 100, y: 100, baseCorner: .topLeft))
        XCTAssertNil(wScreen)

        let screenSwitched = windowSwitched.updatingClickStrategy(.screenRelative)
        guard case .systemClick(_, _, _, let sStrategy, _, let sRel, let sScreen, _) = screenSwitched else {
            return XCTFail("Expected .systemClick after switching to .screenRelative")
        }
        XCTAssertEqual(sStrategy, .screenRelative)
        XCTAssertEqual(sRel, RelativePoint(x: 100, y: 100, baseCorner: .topLeft))
        XCTAssertEqual(sScreen, CodablePoint(x: 400, y: 300))
    }

    func testUpdatingClickStrategyPreservesExistingCoordinates() {
        let existingWindow = RelativePoint(x: 42, y: 84, baseCorner: .bottomRight)
        let existingScreen = CodablePoint(x: 900, y: 550)
        let click = MacroActionKind.systemClick(
            button: .right,
            clickCount: 2,
            modifiers: [.command],
            strategy: .element,
            elementTarget: nil,
            windowRelative: existingWindow,
            screenPoint: existingScreen,
            originalWindowSize: CodableSize(width: 1200, height: 800)
        )

        let toWindow = click.updatingClickStrategy(.windowRelative)
        if case .systemClick(_, _, _, let strategy, _, let wp, let sp, _) = toWindow {
            XCTAssertEqual(strategy, .windowRelative)
            XCTAssertEqual(wp, existingWindow)
            XCTAssertEqual(sp, existingScreen)
        } else {
            XCTFail("Expected .systemClick")
        }

        let toScreen = toWindow.updatingClickStrategy(.screenRelative)
        if case .systemClick(_, _, _, let strategy, _, let wp, let sp, _) = toScreen {
            XCTAssertEqual(strategy, .screenRelative)
            XCTAssertEqual(wp, existingWindow)
            XCTAssertEqual(sp, existingScreen)
        } else {
            XCTFail("Expected .systemClick")
        }
    }

    func testClickSummaryReflectsButtonModifiersAndCoordinates() {
        let kind = MacroActionKind.systemClick(
            button: .right,
            clickCount: 1,
            modifiers: [.command, .shift],
            strategy: .windowRelative,
            elementTarget: nil,
            windowRelative: RelativePoint(x: 120, y: 45, baseCorner: .topRight),
            screenPoint: nil,
            originalWindowSize: nil
        )
        XCTAssertEqual(kind.summary, "⇧⌘ Right-click window (120, 45) ↗")
    }

    func testMenuPathParsingAndFormattingRoundTrip() {
        XCTAssertEqual(
            MacroActionKind.parseMenuPath("File > Export > Export as PDF…"),
            ["File", "Export", "Export as PDF…"]
        )
        XCTAssertEqual(
            MacroActionKind.parseMenuPath("  Item  >  > Subitem  > "),
            ["Item", "Subitem"]
        )
        XCTAssertEqual(MacroActionKind.parseMenuPath("   "), [])
        XCTAssertEqual(
            MacroActionKind.formatMenuPath(["Item", "Subitem"]),
            "Item > Subitem"
        )

        let menuBarKind = MacroActionKind.menuBarItemSelect(
            itemTitle: "Wi-Fi",
            menuPath: MacroActionKind.parseMenuPath("Preferred Networks > Office")
        )
        XCTAssertEqual(menuBarKind.summary, "Menu bar \"Wi-Fi\" ▸ Preferred Networks ▸ Office")
    }

    func testDockItemBundleIDSynchronizationAndCustomClear() {
        let selectedSafari = MacroActionKind.dockItemSelectingApp(
            name: "Safari",
            bundleID: "com.apple.Safari"
        )
        XCTAssertEqual(
            selectedSafari,
            .dockItemClick(itemName: "Safari", targetBundleID: "com.apple.Safari")
        )

        let blankBundle = MacroActionKind.dockItemSelectingApp(
            name: "Downloads",
            bundleID: "   "
        )
        XCTAssertEqual(
            blankBundle,
            .dockItemClick(itemName: "Downloads", targetBundleID: nil)
        )

        let customFolder = MacroActionKind.dockItemCustom(name: "Downloads")
        XCTAssertEqual(
            customFolder,
            .dockItemClick(itemName: "Downloads", targetBundleID: nil)
        )
        XCTAssertEqual(customFolder.summary, "Click Dock item \"Downloads\"")
    }

    func testWaitBeforeClampingAndAutoLaunchAppScopeRules() throws {
        let unscoped = MacroAction(kind: .typedText(text: "Hello"))
        XCTAssertEqual(unscoped.updatingWaitBeforeSeconds(-5).waitBeforeSeconds, 0)
        XCTAssertEqual(unscoped.updatingWaitBeforeSeconds(.nan).waitBeforeSeconds, 0)
        XCTAssertEqual(unscoped.updatingWaitBeforeSeconds(.infinity).waitBeforeSeconds, 0)
        XCTAssertEqual(unscoped.updatingWaitBeforeSeconds(0.5).waitBeforeSeconds, 0.5)
        XCTAssertEqual(
            unscoped.updatingWaitBeforeSeconds(MacroLimits.maxWaitSeconds + 500).waitBeforeSeconds,
            MacroLimits.maxWaitSeconds
        )

        // Unscoped action cannot enable shouldAutoLaunchApp
        XCTAssertFalse(unscoped.updatingAutoLaunchApp(true).shouldAutoLaunchApp)

        // App-scoped action can toggle shouldAutoLaunchApp and preserves both fields via Codable
        let scoped = MacroAction(
            kind: .typedText(text: "Hello"),
            appScope: AppReference(bundleID: "com.apple.Notes", name: "Notes")
        )
        let configured =
            scoped
            .updatingWaitBeforeSeconds(0.5)
            .updatingAutoLaunchApp(true)
        XCTAssertEqual(configured.waitBeforeSeconds, 0.5)
        XCTAssertTrue(configured.shouldAutoLaunchApp)

        let data = try JSONEncoder().encode(configured)
        let decoded = try JSONDecoder().decode(MacroAction.self, from: data)
        XCTAssertEqual(decoded, configured)
    }

    @MainActor
    func testHotkeyRecorderViewAllowsClearDefaultsAndOverride() {
        let binding: Binding<Keystroke?> = .constant(Keystroke(key: .return, modifiers: []))

        let defaultRecorder = HotkeyRecorderView(keystroke: binding)
        XCTAssertTrue(defaultRecorder.allowsClear)

        let nonClearableRecorder = HotkeyRecorderView(keystroke: binding, allowsClear: false)
        XCTAssertFalse(nonClearableRecorder.allowsClear)
    }
}
