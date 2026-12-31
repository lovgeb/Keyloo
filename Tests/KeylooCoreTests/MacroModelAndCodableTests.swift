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

    func testImportFlagsHighRiskActionsAndStripsUnsafeHotkeys() {
        let appleScriptMacro = Macro(
            name: "Scripted",
            actions: [
                MacroAction(kind: .executeAppleScript(script: "do shell script \"echo hi\"")),
                MacroAction(kind: .executeAppleShortcut(shortcutName: "Dangerous Shortcut"))
            ],
            keyboardShortcut: Keystroke(key: .a, modifiers: [.control, .option, .command]),
            allowURLTrigger: true
        )
        let bareKeyMacro = Macro(
            name: "Bare Space",
            actions: [
                MacroAction(kind: .openURL(urlString: "file:///etc/passwd", browserBundleID: "com.apple.Terminal")),
                MacroAction(kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari"))
            ],
            keyboardShortcut: Keystroke(key: .space, modifiers: [])
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [appleScriptMacro, bareKeyMacro]),
            existingMacros: [],
            installedBundleIDs: ["com.apple.Safari", "com.apple.Terminal"],
            allowedBrowserBundleIDs: ["com.apple.Safari"]
        )

        XCTAssertEqual(plan.importedMacros.count, 2)
        // Both hotkeys must be stripped (privileged action and bare key)
        XCTAssertNil(plan.importedMacros[0].keyboardShortcut)
        XCTAssertNil(plan.importedMacros[1].keyboardShortcut)
        // Imported macros never keep allowURLTrigger enabled
        XCTAssertFalse(plan.importedMacros[0].allowURLTrigger)
        XCTAssertEqual(plan.strippedHotkeys.count, 2)
        XCTAssertTrue(plan.hasHighRiskActions)

        let warningKinds = Set(plan.securityWarnings.map(\.kind))
        XCTAssertTrue(warningKinds.contains(.appleScript))
        XCTAssertTrue(warningKinds.contains(.appleShortcut))
        XCTAssertTrue(warningKinds.contains(.invalidURL))
        XCTAssertTrue(warningKinds.contains(.openURL))
        XCTAssertTrue(warningKinds.contains(.unverifiedBrowser))

        // Unverified browserBundleID must be cleared on import
        if case .openURL(_, let browserID) = plan.importedMacros[1].actions[0].kind {
            XCTAssertNil(browserID)
        } else {
            XCTFail("Expected openURL action")
        }
    }

    func testImportAndLoadDeduplicateDuplicateMacroUUIDs() throws {
        let sharedID = UUID()
        let first = Macro(id: sharedID, name: "First", actions: [MacroAction(kind: .typedText(text: "1"))])
        let second = Macro(id: sharedID, name: "Second", actions: [MacroAction(kind: .typedText(text: "2"))])
        let caller = Macro(name: "Caller", actions: [MacroAction(kind: .executeMacro(macroID: sharedID))])

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [first, second, caller]),
            existingMacros: [],
            installedBundleIDs: []
        )

        let importedIDs = Set(plan.importedMacros.map(\.id))
        XCTAssertEqual(importedIDs.count, 3)
        if case .executeMacro(let targetID) = plan.importedMacros[2].actions[0].kind {
            XCTAssertEqual(targetID, plan.importedMacros[0].id)
        } else {
            XCTFail("Expected executeMacro targeting first-seen remapped ID")
        }

        // Verify MacroStorePersistence.load deduplicates duplicate IDs on disk
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-dedup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([first, second]).write(to: storeURL)

        let store = MacroStorePersistence(fileURL: storeURL)
        let loaded = try store.load()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(Set(loaded.map(\.id)).count, 2)
    }

    func testStoreQuarantinesCorruptedFileAndCreatesRollingBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-quarantine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)

        // 1. Invalid JSON syntax creates quarantine backup and preserves original file
        let brokenContent = "{ not valid json"
        try Data(brokenContent.utf8).write(to: storeURL)

        let brokenResult = store.loadWithRecovery()
        XCTAssertTrue(brokenResult.hadCorruption)
        XCTAssertNotNil(brokenResult.quarantineBackupURL)
        if let backupURL = brokenResult.quarantineBackupURL {
            XCTAssertEqual(try String(contentsOf: backupURL), brokenContent)
        }
        XCTAssertEqual(try String(contentsOf: storeURL), brokenContent)

        // 2. Partially corrupted JSON array recovers valid macro entries
        let validMacro = Macro(name: "Valid One", actions: [MacroAction(kind: .typedText(text: "ok"))])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validJSON = String(data: try encoder.encode(validMacro), encoding: .utf8)!
        let partialJSON = "[\(validJSON), {\"id\": \"not-a-uuid\", \"broken\": true}]"
        try Data(partialJSON.utf8).write(to: storeURL)

        let partialResult = store.loadWithRecovery()
        XCTAssertTrue(partialResult.hadCorruption)
        XCTAssertEqual(partialResult.skippedEntryCount, 1)
        XCTAssertEqual(partialResult.macros.count, 1)
        XCTAssertEqual(partialResult.macros[0].name, "Valid One")

        // 3. Rolling backup is created on subsequent saves
        try store.save([validMacro])
        let updatedMacro = Macro(name: "Updated One", actions: [])
        try store.save([updatedMacro])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.rollingBackupURL.path))
        let backupStore = MacroStorePersistence(fileURL: store.rollingBackupURL)
        let backedUpMacros = try backupStore.load()
        XCTAssertEqual(backedUpMacros.first?.name, "Valid One")
    }

    func testPersistenceScrubsCurrentClipboardTextOnSaveAndExport() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let exportURL = tempDir.appendingPathComponent("export.keyloo")
        let store = MacroStorePersistence(fileURL: storeURL)

        let macro = Macro(
            name: "Clipboard Test",
            actions: [
                MacroAction(kind: .pasteText(text: "super-secret-password", strategy: .currentClipboard)),
                MacroAction(kind: .pasteText(text: "kept-custom-snippet", strategy: .customText))
            ]
        )

        try store.save([macro])
        let rawSaved = try String(contentsOf: storeURL)
        XCTAssertFalse(rawSaved.contains("super-secret-password"))
        XCTAssertTrue(rawSaved.contains("kept-custom-snippet"))

        try store.exportBundle(MacroExportBundle(macros: [macro]), to: exportURL)
        let rawExported = try String(contentsOf: exportURL)
        XCTAssertFalse(rawExported.contains("super-secret-password"))
        XCTAssertTrue(rawExported.contains("kept-custom-snippet"))
    }

    func testLoadBundleRejectsOversizedFileAndTooManyMacros() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-size-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        // Oversized file (> 10 MiB)
        let oversizedURL = tempDir.appendingPathComponent("oversized.keyloo")
        let oversizedData = Data(repeating: 0x20, count: MacroLimits.maxBundleFileSizeBytes + 1)
        try oversizedData.write(to: oversizedURL)

        XCTAssertThrowsError(try store.loadBundle(from: oversizedURL)) { error in
            guard case MacroStoreError.bundleTooLarge = error else {
                XCTFail("Expected bundleTooLarge error, got \(error)")
                return
            }
        }

        // Too many macros (> 500)
        let manyMacrosURL = tempDir.appendingPathComponent("many.keyloo")
        let manyMacros = (0..<(MacroLimits.maxMacrosPerBundle + 1)).map { Macro(name: "M\($0)") }
        try store.exportBundle(MacroExportBundle(macros: manyMacros), to: manyMacrosURL)

        XCTAssertThrowsError(try store.loadBundle(from: manyMacrosURL)) { error in
            guard case MacroStoreError.tooManyMacrosInBundle = error else {
                XCTFail("Expected tooManyMacrosInBundle error, got \(error)")
                return
            }
        }
    }
}
