import KeylooCore
import XCTest

final class MacroModelAndCodableTests: XCTestCase {
    func testAll15ActionKindsRoundTripCodable() throws {
        let refMacroID = UUID()
        let app = AppReference(bundleID: "com.apple.Notes", name: "Notes")
        let target = AXElementTarget(role: "AXButton", title: "Save", identifier: "save-btn", ancestorRoles: ["AXWindow", "AXGroup"], indexInParent: 2, neighborTitles: ["Cancel"])
        let rel = RelativePoint(x: 24, y: 18, baseCorner: .topRight)

        let actions: [MacroAction] = [
            MacroAction(kind: .systemKeystroke(Keystroke(key: .k, modifiers: [.command]))),
            MacroAction(kind: .typedText(text: "Hello Keyloo")),
            MacroAction(kind: .pasteText(text: "Snippet", strategy: .customText)),
            MacroAction(kind: .systemClick(button: .left, clickCount: 2, modifiers: [.shift], strategy: .windowRelative, elementTarget: target, windowRelative: rel, screenPoint: CodablePoint(x: 300, y: 200), originalWindowSize: CodableSize(width: 800, height: 600))),
            MacroAction(kind: .menuItemClick(menuPath: ["File", "Export"])),
            MacroAction(kind: .menuBarItemSelect(itemTitle: "Wi-Fi", menuPath: ["Join"])),
            MacroAction(kind: .dockItemClick(itemName: "Safari", targetBundleID: "com.apple.Safari")),
            MacroAction(kind: .activateApp(app: app, windowTitle: "Main")),
            MacroAction(kind: .insertDate(format: .isoDate)),
            MacroAction(kind: .manualWait(seconds: 1.5)),
            MacroAction(kind: .cyborgWait(prompt: "Review draft", continueOnEnter: true)),
            MacroAction(kind: .executeAppleScript(script: "return \"ok\"")),
            MacroAction(kind: .executeAppleShortcut(shortcutName: "Daily Note")),
            MacroAction(kind: .executeMacro(macroID: refMacroID)),
            MacroAction(kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari"))
        ]

        XCTAssertEqual(actions.count, 15)

        let macro = Macro(
            name: "Kitchen Sink",
            actions: actions,
            repeatCount: 2,
            startingAppBundleID: app.bundleID,
            keyboardShortcut: Keystroke(key: .m, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .app(bundleID: app.bundleID, appName: app.name),
            shouldResizeWindowsBeforeActions: true
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(macro)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Macro.self, from: data)
        XCTAssertEqual(decoded, macro)
    }

    func testImportRemapsUUIDsAndPreservesNestedMacroLink() {
        let child = Macro(
            name: "Child Macro",
            actions: [MacroAction(kind: .typedText(text: "hi"))],
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .command]),
            keyboardShortcutScope: .global
        )
        let parent = Macro(
            name: "Parent Macro",
            actions: [
                MacroAction(kind: .activateApp(app: AppReference(bundleID: "com.missing.app", name: "Missing"), windowTitle: nil)),
                MacroAction(kind: .executeMacro(macroID: child.id))
            ]
        )

        let existing = [
            Macro(
                name: "Existing",
                actions: [],
                keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .command]),
                keyboardShortcutScope: .global
            )
        ]

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [parent, child]),
            existingMacros: existing,
            installedBundleIDs: ["com.apple.Finder"]
        )

        XCTAssertEqual(plan.importedMacros.count, 2)
        let newParent = plan.importedMacros[0]
        let newChild = plan.importedMacros[1]

        XCTAssertNotEqual(newParent.id, parent.id)
        XCTAssertNotEqual(newChild.id, child.id)

        if case .executeMacro(let targetID) = newParent.actions[1].kind {
            XCTAssertEqual(targetID, newChild.id)
        } else {
            XCTFail("Expected executeMacro action with remapped ID")
        }

        XCTAssertEqual(plan.hotkeyConflicts.count, 1)
        XCTAssertEqual(plan.missingAppBundleIDs, ["com.missing.app"])
    }

    func testTypedTextConversionsAndPersistenceAndUndoRedo() throws {
        let typed = MacroAction(kind: .typedText(text: "Hi"))
        XCTAssertEqual(typed.convertedTypedTextToPaste()?.kind, .pasteText(text: "Hi", strategy: .customText))

        let keys = typed.convertedTypedTextToKeystrokes()
        XCTAssertEqual(keys?.count, 2)
        XCTAssertEqual(keys?[0].kind, .systemKeystroke(Keystroke(key: .h, modifiers: [.shift])))
        XCTAssertEqual(keys?[1].kind, .systemKeystroke(Keystroke(key: .i, modifiers: [])))

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = MacroStorePersistence(fileURL: tempURL)
        let sample = [Macro(name: "Saved", actions: [typed])]
        try store.save(sample)
        let reloaded = try store.load()
        XCTAssertEqual(reloaded, sample)

        let history = UndoRedoManager<Int>(maxHistory: 2)
        history.record(previousState: 0, newState: 1)
        history.record(previousState: 1, newState: 2)
        history.record(previousState: 2, newState: 3)
        XCTAssertEqual(history.undo(currentState: 3), 2)
        XCTAssertEqual(history.undo(currentState: 2), 1)
        XCTAssertNil(history.undo(currentState: 1))
        XCTAssertEqual(history.redo(currentState: 1), 2)
    }
}
