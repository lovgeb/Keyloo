import Foundation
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
        XCTAssertEqual(actions[1].kind, .pasteText(text: "", strategy: .currentClipboard))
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

    func testClassifyClickPriorityOrderAndActionKinds() {
        let target = AXElementTarget(role: "AXButton", title: "Save")
        let windowFrame = CodableRect(x: 100, y: 50, width: 800, height: 600)
        let screenPoint = CodablePoint(x: 140, y: 90)

        // Dock item takes highest priority over menu bar, menu path, and system click
        let dockKind = EventReducer.classifyClick(
            button: .left,
            modifiers: [.command],
            screenPoint: screenPoint,
            windowFrame: windowFrame,
            elementTarget: target,
            menuPath: ["File", "Save"],
            menuBarItemTitle: "Control Center",
            dockItemName: "Notes",
            dockTargetBundleID: "com.apple.Notes"
        )
        XCTAssertEqual(dockKind, .dockItemClick(itemName: "Notes", targetBundleID: "com.apple.Notes"))

        // Menu bar item takes priority over menu path (and preserves menuPath); empty dockItemName falls through
        let menuBarWithPath = EventReducer.classifyClick(
            button: .left,
            modifiers: [],
            screenPoint: screenPoint,
            windowFrame: windowFrame,
            elementTarget: target,
            menuPath: ["Wi-Fi", "Connect"],
            menuBarItemTitle: "Control Center",
            dockItemName: "",
            dockTargetBundleID: nil
        )
        XCTAssertEqual(menuBarWithPath, .menuBarItemSelect(itemTitle: "Control Center", menuPath: ["Wi-Fi", "Connect"]))

        // Menu bar item with nil menuPath defaults to empty array
        let menuBarNoPath = EventReducer.classifyClick(
            button: .left,
            modifiers: [],
            screenPoint: screenPoint,
            menuBarItemTitle: "Clock"
        )
        XCTAssertEqual(menuBarNoPath, .menuBarItemSelect(itemTitle: "Clock", menuPath: []))

        // App menu item takes priority over system click; empty menuBarItemTitle falls through
        let menuItemKind = EventReducer.classifyClick(
            button: .left,
            modifiers: [],
            screenPoint: screenPoint,
            windowFrame: windowFrame,
            elementTarget: target,
            menuPath: ["File", "New Tab"],
            menuBarItemTitle: "",
            dockItemName: nil,
            dockTargetBundleID: nil
        )
        XCTAssertEqual(menuItemKind, .menuItemClick(menuPath: ["File", "New Tab"]))
    }

    func testClassifyClickSystemClickStrategies() {
        let target = AXElementTarget(role: "AXButton", title: "Submit")
        let windowFrame = CodableRect(x: 100, y: 50, width: 800, height: 600)
        let screenPoint = CodablePoint(x: 250, y: 170)

        // 1. Element strategy when elementTarget is present (with windowFrame)
        let elementKind = EventReducer.classifyClick(
            button: .right,
            modifiers: [.shift],
            screenPoint: screenPoint,
            windowFrame: windowFrame,
            elementTarget: target,
            menuPath: [],
            menuBarItemTitle: nil,
            dockItemName: nil,
            dockTargetBundleID: nil
        )
        XCTAssertEqual(
            elementKind,
            .systemClick(
                button: .right,
                clickCount: 1,
                modifiers: [.shift],
                strategy: .element,
                elementTarget: target,
                windowRelative: RelativePoint(x: 150, y: 120, baseCorner: .topLeft),
                screenPoint: screenPoint,
                originalWindowSize: CodableSize(width: 800, height: 600)
            )
        )

        // 2. Window-relative strategy when elementTarget is nil and windowFrame is present
        let windowRelKind = EventReducer.classifyClick(
            button: .left,
            modifiers: [.option],
            screenPoint: screenPoint,
            windowFrame: windowFrame,
            elementTarget: nil
        )
        XCTAssertEqual(
            windowRelKind,
            .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [.option],
                strategy: .windowRelative,
                elementTarget: nil,
                windowRelative: RelativePoint(x: 150, y: 120, baseCorner: .topLeft),
                screenPoint: screenPoint,
                originalWindowSize: CodableSize(width: 800, height: 600)
            )
        )

        // 3. Screen-relative strategy when both elementTarget and windowFrame are nil
        let screenRelKind = EventReducer.classifyClick(
            button: .other,
            modifiers: [],
            screenPoint: screenPoint,
            windowFrame: nil,
            elementTarget: nil
        )
        XCTAssertEqual(
            screenRelKind,
            .systemClick(
                button: .other,
                clickCount: 1,
                modifiers: [],
                strategy: .screenRelative,
                elementTarget: nil,
                windowRelative: nil,
                screenPoint: screenPoint,
                originalWindowSize: nil
            )
        )
    }

    func testIncrementalReducerMatchesBatchReduceAtEveryStep() {
        let target = AXElementTarget(role: "AXButton", title: "Submit")
        let windowFrame = CodableRect(x: 0, y: 0, width: 800, height: 600)
        let events: [RecordedRawEvent] = [
            // App activation and duplicate activation
            .init(timestamp: 1.0, app: notesApp, payload: .appActivated(app: notesApp, windowTitle: "Draft")),
            .init(timestamp: 1.1, app: notesApp, payload: .appActivated(app: notesApp, windowTitle: "Draft 2")),
            // Ignored Keyloo event
            .init(timestamp: 1.2, app: keylooApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 5, y: 5), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            // Typing + Backspace emptying the pending text buffer
            .init(timestamp: 1.3, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .h, modifiers: [.shift]), characters: "H", clipboardText: nil)),
            .init(timestamp: 1.4, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .i), characters: "i", clipboardText: nil)),
            .init(timestamp: 1.5, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil)),
            .init(timestamp: 1.6, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil)),
            // Backspace on empty buffer becomes a systemKeystroke
            .init(timestamp: 1.7, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil)),
            // Typing across app change flushes previous buffer
            .init(timestamp: 1.8, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .o), characters: "o", clipboardText: nil)),
            .init(timestamp: 1.9, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .k), characters: "k", clipboardText: nil)),
            .init(timestamp: 2.0, app: safariApp, payload: .keyDown(keystroke: Keystroke(key: .one, modifiers: [.shift]), characters: "!", clipboardText: nil)),
            // Cmd+V paste and Cmd+S shortcut
            .init(timestamp: 2.1, app: safariApp, payload: .keyDown(keystroke: Keystroke(key: .v, modifiers: [.command]), characters: "v", clipboardText: "secret")),
            .init(timestamp: 2.2, app: safariApp, payload: .keyDown(keystroke: Keystroke(key: .s, modifiers: [.command]), characters: "s", clipboardText: nil)),
            // Double, triple, and 4th click (4th starts a new action)
            .init(timestamp: 3.0, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 100, y: 200), windowFrame: windowFrame, elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 3.1, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 101, y: 200), windowFrame: windowFrame, elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 3.2, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 100, y: 201), windowFrame: windowFrame, elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 3.3, app: notesApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 100, y: 200), windowFrame: windowFrame, elementTarget: target, menuPath: nil, menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            // Menu, dock, and menu bar clicks
            .init(timestamp: 4.0, app: safariApp, payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 50, y: 50), windowFrame: nil, elementTarget: nil, menuPath: ["File", "New Tab"], menuBarItemTitle: nil, dockItemName: nil, dockTargetBundleID: nil)),
            .init(timestamp: 4.5, app: AppReference(bundleID: "com.apple.dock", name: "Dock"), payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 300, y: 900), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: nil, dockItemName: "Notes", dockTargetBundleID: "com.apple.Notes")),
            .init(timestamp: 5.0, app: AppReference(bundleID: "com.apple.systemuiserver", name: "SystemUIServer"), payload: .mouseClick(button: .left, modifiers: [], screenPoint: CodablePoint(x: 1100, y: 12), windowFrame: nil, elementTarget: nil, menuPath: nil, menuBarItemTitle: "Control Center", dockItemName: nil, dockTargetBundleID: nil)),
            // Trailing text followed by long pause and more text (exercises wait insertion flushing activeTextBuffer)
            .init(timestamp: 5.5, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .a), characters: "a", clipboardText: nil)),
            .init(timestamp: 8.2, app: notesApp, payload: .keyDown(keystroke: Keystroke(key: .b), characters: "b", clipboardText: nil))
        ]

        let optionSets: [ReducerOptions] = [
            ReducerOptions(),
            ReducerOptions(insertWaitThresholdSeconds: 2.0)
        ]

        for options in optionSets {
            var incremental = IncrementalEventReducer(options: options)
            XCTAssertEqual(incremental.liveActionCount, 0)

            var previousCount = 0
            for index in events.indices {
                incremental.append(events[index])
                let expectedPrefix = EventReducer.reduce(Array(events[...index]), options: options)
                XCTAssertEqual(
                    incremental.liveActionCount,
                    expectedPrefix.count,
                    "liveActionCount mismatch at event index \(index) with options \(options)"
                )

                // Verify Backspace emptying the text buffer decrements liveActionCount
                if index == 6 {
                    XCTAssertEqual(incremental.liveActionCount, previousCount - 1)
                }
                // Verify 2nd and 3rd rapid clicks collapse without increasing liveActionCount
                if index == 14 || index == 15 {
                    XCTAssertEqual(incremental.liveActionCount, previousCount)
                }
                previousCount = incremental.liveActionCount
            }

            let incrementalFinal = incremental.finalize()
            let batchFinal = EventReducer.reduce(events, options: options)
            assertActionsEquivalent(incrementalFinal, batchFinal)
            XCTAssertEqual(incremental.liveActionCount, incrementalFinal.count)

            // finalize() should be idempotent
            let finalizedAgain = incremental.finalize()
            assertActionsEquivalent(finalizedAgain, batchFinal)
        }
    }

    func testIncrementalReducerScalesLinearlyComparedToRepeatedFullReduction() {
        let events2k = makeSyntheticEvents(count: 2_000)
        let events5k = makeSyntheticEvents(count: 5_000)

        let (inc2k, incTime2k) = measureIncrementalReduction(events2k)
        let (full2k, fullTime2k) = measureRepeatedFullReduction(events2k)
        assertActionsEquivalent(inc2k, full2k)

        let (inc5k, incTime5k) = measureIncrementalReduction(events5k)
        let (full5k, fullTime5k) = measureRepeatedFullReduction(events5k)
        assertActionsEquivalent(inc5k, full5k)

        XCTAssertLessThan(
            incTime2k * 5,
            fullTime2k,
            "Expected incremental reduction on 2,000 events (\(incTime2k * 1000) ms) to be at least 5x faster than repeated full reduction (\(fullTime2k * 1000) ms)"
        )
        XCTAssertLessThan(
            incTime5k * 10,
            fullTime5k,
            "Expected incremental reduction on 5,000 events (\(incTime5k * 1000) ms) to be at least 10x faster than repeated full reduction (\(fullTime5k * 1000) ms)"
        )
        XCTAssertLessThan(
            incTime5k,
            1.0,
            "Expected incremental reduction on 5,000 events to complete well under 1 second (took \(incTime5k * 1000) ms)"
        )
    }

    private func assertActionsEquivalent(
        _ lhs: [MacroAction],
        _ rhs: [MacroAction],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(lhs.count, rhs.count, file: file, line: line)
        for (index, pair) in zip(lhs, rhs).enumerated() {
            XCTAssertEqual(pair.0.kind, pair.1.kind, "Action kind mismatch at index \(index)", file: file, line: line)
            XCTAssertEqual(pair.0.appScope, pair.1.appScope, "Action appScope mismatch at index \(index)", file: file, line: line)
            XCTAssertEqual(pair.0.waitBeforeSeconds, pair.1.waitBeforeSeconds, "waitBeforeSeconds mismatch at index \(index)", file: file, line: line)
            XCTAssertEqual(pair.0.shouldAutoLaunchApp, pair.1.shouldAutoLaunchApp, "shouldAutoLaunchApp mismatch at index \(index)", file: file, line: line)
        }
    }

    private func makeSyntheticEvents(count: Int) -> [RecordedRawEvent] {
        let letters: [(KeyCode, String)] = [
            (.a, "a"), (.b, "b"), (.h, "h"), (.i, "i"), (.k, "k"), (.o, "o"), (.s, "s"), (.x, "x")
        ]
        var events: [RecordedRawEvent] = []
        events.reserveCapacity(count)

        for i in 0..<count {
            let timestamp = 1_000.0 + Double(i) * 0.05
            let app = (i / 100) % 2 == 0 ? notesApp : safariApp
            switch i % 20 {
            case 0:
                events.append(.init(timestamp: timestamp, app: app, payload: .appActivated(app: app, windowTitle: "Window \(i / 20)")))
            case 10, 11:
                // Rapid double-click at same location
                events.append(.init(
                    timestamp: timestamp,
                    app: app,
                    payload: .mouseClick(
                        button: .left,
                        modifiers: [],
                        screenPoint: CodablePoint(x: 200, y: 300),
                        windowFrame: CodableRect(x: 0, y: 0, width: 800, height: 600),
                        elementTarget: nil,
                        menuPath: nil,
                        menuBarItemTitle: nil,
                        dockItemName: nil,
                        dockTargetBundleID: nil
                    )
                ))
            case 15:
                events.append(.init(timestamp: timestamp, app: app, payload: .keyDown(keystroke: Keystroke(key: .delete), characters: nil, clipboardText: nil)))
            case 19:
                events.append(.init(timestamp: timestamp, app: app, payload: .keyDown(keystroke: Keystroke(key: .s, modifiers: [.command]), characters: "s", clipboardText: nil)))
            default:
                let (code, char) = letters[i % letters.count]
                events.append(.init(timestamp: timestamp, app: app, payload: .keyDown(keystroke: Keystroke(key: code), characters: char, clipboardText: nil)))
            }
        }
        return events
    }

    private func measureIncrementalReduction(_ events: [RecordedRawEvent]) -> ([MacroAction], TimeInterval) {
        let start = DispatchTime.now().uptimeNanoseconds
        var reducer = IncrementalEventReducer()
        var lastCount = 0
        for event in events {
            reducer.append(event)
            lastCount = reducer.liveActionCount
        }
        let actions = reducer.finalize()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0
        XCTAssertEqual(lastCount, actions.count)
        return (actions, elapsed)
    }

    private func measureRepeatedFullReduction(_ events: [RecordedRawEvent]) -> ([MacroAction], TimeInterval) {
        let start = DispatchTime.now().uptimeNanoseconds
        var buffer: [RecordedRawEvent] = []
        buffer.reserveCapacity(events.count)
        var latestActions: [MacroAction] = []
        for event in events {
            buffer.append(event)
            latestActions = EventReducer.reduce(buffer)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0
        return (latestActions, elapsed)
    }
}
