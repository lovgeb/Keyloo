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

    func testUpdatingDockItemNameClearsStaleBundleIDOrMatchesInstalledApp() {
        let finderDock = MacroActionKind.dockItemClick(
            itemName: "Finder",
            targetBundleID: "com.apple.finder"
        )
        let installedApps = [
            AppReference(bundleID: "com.apple.finder", name: "Finder"),
            AppReference(bundleID: "com.apple.Safari", name: "Safari")
        ]

        // Editing to an unmatched custom name clears stale com.apple.finder
        let renamedToDownloads = finderDock.updatingDockItemName(
            "Downloads",
            installedApps: installedApps
        )
        XCTAssertEqual(
            renamedToDownloads,
            .dockItemClick(itemName: "Downloads", targetBundleID: nil)
        )

        // Editing without an installed app list also clears stale com.apple.finder
        let renamedWithoutApps = finderDock.updatingDockItemName("Safari")
        XCTAssertEqual(
            renamedWithoutApps,
            .dockItemClick(itemName: "Safari", targetBundleID: nil)
        )

        // Editing to a matching installed app (case-insensitive) binds its bundle ID
        let renamedToSafari = finderDock.updatingDockItemName(
            "safari",
            installedApps: installedApps
        )
        XCTAssertEqual(
            renamedToSafari,
            .dockItemClick(itemName: "Safari", targetBundleID: "com.apple.Safari")
        )

        // Keeping the same name preserves the existing bundle ID
        let unchangedName = finderDock.updatingDockItemName("Finder")
        XCTAssertEqual(
            unchangedName,
            .dockItemClick(itemName: "Finder", targetBundleID: "com.apple.finder")
        )
    }

    func testClickStrategyValidationBlocksElementWithoutTargetAndSanitizesCoordinates() {
        let manualClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .screenRelative,
                elementTarget: nil,
                windowRelative: nil,
                screenPoint: CodablePoint(x: 400, y: 300),
                originalWindowSize: nil
            )
        )

        XCTAssertFalse(manualClick.canSelectClickStrategy(.element))
        XCTAssertTrue(manualClick.canSelectClickStrategy(.windowRelative))
        XCTAssertTrue(manualClick.canSelectClickStrategy(.screenRelative))
        XCTAssertEqual(manualClick.availableClickStrategies, [.windowRelative, .screenRelative])
        XCTAssertFalse(manualClick.hasValidClickTarget(for: .element))
        XCTAssertFalse(manualClick.hasValidClickTarget(for: .windowRelative))
        XCTAssertTrue(manualClick.hasValidClickTarget(for: .screenRelative))

        // Attempting to switch to .element without elementTarget is a no-op
        let blocked = manualClick.kind.updatingClickStrategy(.element)
        XCTAssertEqual(blocked, manualClick.kind)

        // Switching to .windowRelative initializes default finite RelativePoint
        let switchedToWindow = manualClick.kind.updatingClickStrategy(.windowRelative)
        XCTAssertTrue(switchedToWindow.hasValidClickTarget(for: .windowRelative))
        if case .systemClick(_, _, _, let strategy, _, let wp, _, _) = switchedToWindow {
            XCTAssertEqual(strategy, .windowRelative)
            XCTAssertEqual(wp, ClickCoordinateDefaults.windowRelative)
        } else {
            XCTFail("Expected .systemClick")
        }

        // Non-finite coordinates are rejected by hasValidClickTarget and replaced with defaults
        let nonFiniteClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .screenRelative,
                elementTarget: nil,
                windowRelative: RelativePoint(x: .nan, y: .infinity),
                screenPoint: CodablePoint(x: .infinity, y: 10),
                originalWindowSize: nil
            )
        )
        XCTAssertFalse(nonFiniteClick.hasValidClickTarget(for: .windowRelative))
        XCTAssertFalse(nonFiniteClick.hasValidClickTarget(for: .screenRelative))
        let repairedWindow = nonFiniteClick.kind.updatingClickStrategy(.windowRelative)
        XCTAssertTrue(repairedWindow.hasValidClickTarget(for: .windowRelative))

        // Click with an elementTarget allows all three strategies
        let elementClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: RelativePoint(x: 50, y: 60),
                screenPoint: CodablePoint(x: 300, y: 200),
                originalWindowSize: nil
            )
        )
        XCTAssertTrue(elementClick.canSelectClickStrategy(.element))
        XCTAssertEqual(elementClick.availableClickStrategies, ClickTargetStrategy.allCases)
        XCTAssertTrue(elementClick.hasValidClickTarget(for: .element))
    }

    func testConversionEligibilityForTypedTextAndSystemClicks() {
        let asciiTyped = MacroAction(kind: .typedText(text: "Hello 123"))
        XCTAssertTrue(asciiTyped.canConvertTypedTextToPaste)
        XCTAssertTrue(asciiTyped.canConvertTypedTextToKeystrokes)

        let emptyTyped = MacroAction(kind: .typedText(text: ""))
        XCTAssertTrue(emptyTyped.canConvertTypedTextToPaste)
        XCTAssertFalse(emptyTyped.canConvertTypedTextToKeystrokes)
        XCTAssertNil(emptyTyped.convertedTypedTextToKeystrokes())

        let nonASCIITyped = MacroAction(kind: .typedText(text: "Hello 👋"))
        XCTAssertTrue(nonASCIITyped.canConvertTypedTextToPaste)
        XCTAssertFalse(nonASCIITyped.canConvertTypedTextToKeystrokes)
        XCTAssertNil(nonASCIITyped.convertedTypedTextToKeystrokes())

        let elementClickWithCoords = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "OK"),
                windowRelative: RelativePoint(x: 20, y: 30),
                screenPoint: CodablePoint(x: 100, y: 200),
                originalWindowSize: nil
            )
        )
        XCTAssertTrue(elementClickWithCoords.canConvertClickToCoordinate)

        let elementClickWithoutCoords = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "OK"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        XCTAssertFalse(elementClickWithoutCoords.canConvertClickToCoordinate)
        XCTAssertNil(elementClickWithoutCoords.convertedClickToCoordinate())

        let alreadyWindowClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .windowRelative,
                elementTarget: nil,
                windowRelative: RelativePoint(x: 20, y: 30),
                screenPoint: CodablePoint(x: 100, y: 200),
                originalWindowSize: nil
            )
        )
        XCTAssertFalse(alreadyWindowClick.canConvertClickToCoordinate)
        XCTAssertNil(alreadyWindowClick.convertedClickToCoordinate())

        let alreadyScreenClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .screenRelative,
                elementTarget: nil,
                windowRelative: RelativePoint(x: 20, y: 30),
                screenPoint: CodablePoint(x: 100, y: 200),
                originalWindowSize: nil
            )
        )
        XCTAssertFalse(alreadyScreenClick.canConvertClickToCoordinate)
        XCTAssertNil(alreadyScreenClick.convertedClickToCoordinate())
    }

    @MainActor
    func testAppStateEmitsToastOnNilConversionsWithoutRecordingUndo() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-conversion-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let nonASCIITyped = MacroAction(kind: .typedText(text: "Café"))
        let coordClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .screenRelative,
                elementTarget: nil,
                windowRelative: ClickCoordinateDefaults.windowRelative,
                screenPoint: ClickCoordinateDefaults.screenPoint,
                originalWindowSize: nil
            )
        )
        let macro = Macro(name: "Conversion Test", actions: [nonASCIITyped, coordClick])
        try persistence.save([macro])

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0
        )
        await appState.waitForInitialLoad()
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        appState.convertTypedTextToKeystrokes(actionID: nonASCIITyped.id, in: macro.id)
        XCTAssertNotNil(appState.statusMessage)
        XCTAssertFalse(appState.canUndo)

        appState.statusMessage = nil
        appState.convertClickToCoordinate(actionID: coordClick.id, in: macro.id)
        XCTAssertNotNil(appState.statusMessage)
        XCTAssertFalse(appState.canUndo)

        appState.statusMessage = nil
        appState.convertTypedTextToPaste(actionID: coordClick.id, in: macro.id)
        XCTAssertNotNil(appState.statusMessage)
        XCTAssertFalse(appState.canUndo)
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

    @MainActor
    func testAccessibleTextEditorPlaceholderVisibility() {
        let emptyWithPlaceholder = AccessibleTextEditor(
            label: "Text to paste",
            text: .constant(""),
            placeholder: "Text to paste…"
        )
        XCTAssertEqual(emptyWithPlaceholder.placeholder, "Text to paste…")
        XCTAssertTrue(emptyWithPlaceholder.shouldShowPlaceholder)

        let nonEmptyWithPlaceholder = AccessibleTextEditor(
            label: "Text to paste",
            text: .constant("Hello"),
            placeholder: "Text to paste…"
        )
        XCTAssertFalse(nonEmptyWithPlaceholder.shouldShowPlaceholder)

        let emptyWithoutPlaceholder = AccessibleTextEditor(
            label: "Text to paste",
            text: .constant("")
        )
        XCTAssertNil(emptyWithoutPlaceholder.placeholder)
        XCTAssertFalse(emptyWithoutPlaceholder.shouldShowPlaceholder)

        let emptyBlankPlaceholder = AccessibleTextEditor(
            label: "Text to paste",
            text: .constant(""),
            placeholder: ""
        )
        XCTAssertFalse(emptyBlankPlaceholder.shouldShowPlaceholder)
    }
}
