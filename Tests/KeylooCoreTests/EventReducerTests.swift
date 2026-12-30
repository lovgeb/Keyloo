import KeylooCore
import XCTest

final class EventReducerTests: XCTestCase {
    private let notesApp = AppReference(bundleID: "com.apple.Notes", name: "Notes")
    private let safariApp = AppReference(bundleID: "com.apple.Safari", name: "Safari")
    private let keylooApp = AppReference(bundleID: "app.keyloo.Keyloo", name: "Keyloo")

    func testCoalescesPrintableKeystrokesAndAppliesBackspace() {
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .h, modifiers: [.shift]), characters: "H", clipboardText: nil)),
            .init(timestamp: 1.1, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .i), characters: "i", clipboardText: nil)),
            .init(timestamp: 1.2, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .x), characters: "x", clipboardText: nil)),
            .init(timestamp: 1.3, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil)),
            .init(timestamp: 1.4, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .one, modifiers: [.shift]), characters: "!", clipboardText: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].kind, .typedText(text: "Hi!"))
        XCTAssertEqual(actions[0].appScope, notesApp)
    }

    func testBackspaceEmptyingBufferRemovesTypedAction() {
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .a), characters: "a", clipboardText: nil)),
            .init(timestamp: 1.1, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertTrue(actions.isEmpty)
    }

    func testModifiedKeystrokeFlushesTextAndCmdVBecomesPaste() {
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .o), characters: "o", clipboardText: nil)),
            .init(timestamp: 1.1, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .k), characters: "k", clipboardText: nil)),
            .init(timestamp: 1.2, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .v, modifiers: [.command]), characters: "v", clipboardText: "hello")),
            .init(timestamp: 1.3, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .s, modifiers: [.command]), characters: "s", clipboardText: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertEqual(actions.count, 3)
        XCTAssertEqual(actions[0].kind, .typedText(text: "ok"))
        XCTAssertEqual(actions[1].kind, .pasteText(text: "hello", strategy: .currentClipboard))
        XCTAssertEqual(actions[2].kind, .systemKeystroke(Keystroke(key: .s, modifiers: [.command])))
    }

    func testCollapsesDoubleAndTripleClicksAtSameLocation() {
        let target = AXElementTarget(role: "AXStaticText", title: "Word")
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 100, y: 200), windowFrame: CodableRect(x: 0, y: 0, width: 800, height: 600), elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 1.15, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 101, y: 200), windowFrame: CodableRect(x: 0, y: 0, width: 800, height: 600), elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 1.30, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 100, y: 201), windowFrame: CodableRect(x: 0, y: 0, width: 800, height: 600), elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertEqual(actions.count, 1)
        if case .systemClick(_, let count, _, let strategy, _, _, _, _) = actions[0].kind {
            XCTAssertEqual(count, 3)
            XCTAssertEqual(strategy, .element)
        } else {
            XCTFail("Expected systemClick action")
        }
    }

    func testMenuDockAndMenuBarReductions() {
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: safariApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 50, y: 50), windowFrame: nil, elementTarget: nil, menuPath: ["File", "New Tab"], menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 2.0, app: AppReference(bundleID: "com.apple.dock", name: "Dock"), payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 300, y: 900), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: nil, dockItemName: "Notes", dockTargetBundleID: "com.apple.Notes")),
            .init(timestamp: 3.0, app: AppReference(bundleID: "com.apple.systemuiserver", name: "SystemUIServer"), payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 1100, y: 12), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: "Control Center", dockItemName: nil, dockTargetBundleID: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertEqual(actions.count, 3)
        XCTAssertEqual(actions[0].kind, .menuItemClick(menuPath: ["File", "New Tab"]))
        XCTAssertEqual(actions[1].kind, .dockItemClick(itemName: "Notes", targetBundleID: "com.apple.Notes"))
        XCTAssertEqual(actions[2].kind, .menuBarItemSelect(itemTitle: "Control Center", menuPath: []))
    }

    func testDeduplicatesAppActivationsAndIgnoresKeyloo() {
        let events: [RecordedRawEvent] = [
            .init(timestamp: 1.0, app: safariApp, payload: .appActivated(app: safariApp, windowTitle: "Home")),
            .init(timestamp: 1.2, app: safariApp, payload: .appActivated(app: safariApp, windowTitle: "Docs")),
            .init(timestamp: 1.5, app: keylooApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 10, y: 10), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil))
        ]

        let actions = EventReducer.reduce(events)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].kind, .activateApp(app: safariApp, windowTitle: "Home"))
    }
}
