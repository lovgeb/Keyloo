import Foundation
import KeylooCore
import XCTest

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

final class MacroModelAndCodableTests: XCTestCase {
    func testAll15ActionKindsRoundTripCodable() throws {
        let refMacroID = UUID()
        let app = AppReference(bundleID: "com.apple.Notes", name: "Notes")
        let target = AXElementTarget(
            role: "AXButton", title: "Save", identifier: "save-btn", ancestorRoles: ["AXWindow", "AXGroup"],
            indexInParent: 2, neighborTitles: ["Cancel"])
        let rel = RelativePoint(x: 24, y: 18, baseCorner: .topRight)

        let actions: [MacroAction] = [
            MacroAction(kind: .systemKeystroke(Keystroke(key: .k, modifiers: [.command]))),
            MacroAction(kind: .typedText(text: "Hello Keyloo")),
            MacroAction(kind: .pasteText(text: "Snippet", strategy: .customText)),
            MacroAction(
                kind: .systemClick(
                    button: .left, clickCount: 2, modifiers: [.shift], strategy: .windowRelative, elementTarget: target,
                    windowRelative: rel, screenPoint: CodablePoint(x: 300, y: 200),
                    originalWindowSize: CodableSize(width: 800, height: 600))),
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
                MacroAction(
                    kind: .activateApp(
                        app: AppReference(bundleID: "com.missing.app", name: "Missing"), windowTitle: nil)),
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
        let validJSON = try XCTUnwrap(String(data: try encoder.encode(validMacro), encoding: .utf8))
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

    func testBundleRoundTripFormattingAndUndoRedoStackTrimming() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-roundtrip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        let bundleURL = tempDir.appendingPathComponent("sample.keyloo")
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let originalBundle = MacroExportBundle(
            exportedAt: fixedDate,
            macros: [Macro(name: "Round Trip", actions: [MacroAction(kind: .typedText(text: "hello"))])]
        )

        try store.exportBundle(originalBundle, to: bundleURL)
        let rawJSON = try String(contentsOf: bundleURL, encoding: .utf8)
        // Verify pretty-printed & sorted-keys output from shared encoder
        XCTAssertTrue(rawJSON.contains("\n"))
        let exportedAtRange = rawJSON.range(of: "\"exportedAt\"")
        let macrosRange = rawJSON.range(of: "\"macros\"")
        let schemaRange = rawJSON.range(of: "\"schemaVersion\"")
        XCTAssertNotNil(exportedAtRange)
        XCTAssertNotNil(macrosRange)
        XCTAssertNotNil(schemaRange)
        if let e = exportedAtRange, let m = macrosRange, let s = schemaRange {
            XCTAssertLessThan(e.lowerBound, m.lowerBound)
            XCTAssertLessThan(m.lowerBound, s.lowerBound)
        }

        let loadedBundle = try store.loadBundle(from: bundleURL)
        XCTAssertEqual(loadedBundle, originalBundle)

        // Verify UndoRedoManager trims redoStack at maxHistory as well as undoStack
        let history = UndoRedoManager<Int>(maxHistory: 2)
        history.record(previousState: 0, newState: 1)
        history.record(previousState: 1, newState: 2)
        XCTAssertEqual(history.undo(currentState: 2), 1)
        XCTAssertEqual(history.undo(currentState: 1), 0)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redo(currentState: 0), 1)
        XCTAssertEqual(history.redo(currentState: 1), 2)
        XCTAssertFalse(history.canRedo)
    }

    func testLoadBundleRejectsSymlinksFIFOsAndDirectories() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-special-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        // 1. Symlink to a valid regular bundle must be rejected (O_NOFOLLOW)
        let validURL = tempDir.appendingPathComponent("valid.keyloo")
        try store.exportBundle(MacroExportBundle(macros: [Macro(name: "Valid")]), to: validURL)
        let symlinkValidURL = tempDir.appendingPathComponent("link-valid.keyloo")
        try FileManager.default.createSymbolicLink(at: symlinkValidURL, withDestinationURL: validURL)

        XCTAssertThrowsError(try store.loadBundle(from: symlinkValidURL)) { error in
            XCTAssertEqual(error as? MacroStoreError, .unsupportedBundleFileType)
        }

        // 2. Symlink to an oversized file (> 10 MiB) must be rejected without reading
        let oversizedURL = tempDir.appendingPathComponent("oversized-target.keyloo")
        try Data(repeating: 0x20, count: MacroLimits.maxBundleFileSizeBytes + 1).write(to: oversizedURL)
        let symlinkOversizedURL = tempDir.appendingPathComponent("link-oversized.keyloo")
        try FileManager.default.createSymbolicLink(at: symlinkOversizedURL, withDestinationURL: oversizedURL)

        XCTAssertThrowsError(try store.loadBundle(from: symlinkOversizedURL)) { error in
            XCTAssertEqual(error as? MacroStoreError, .unsupportedBundleFileType)
        }

        // 3. FIFO (named pipe) must be rejected without blocking
        let fifoURL = tempDir.appendingPathComponent("pipe.keyloo")
        let mkfifoResult = mkfifo(fifoURL.path, 0o600)
        XCTAssertEqual(mkfifoResult, 0, "Expected mkfifo to succeed")

        XCTAssertThrowsError(try store.loadBundle(from: fifoURL)) { error in
            XCTAssertEqual(error as? MacroStoreError, .unsupportedBundleFileType)
        }

        // 4. Directory must be rejected
        XCTAssertThrowsError(try store.loadBundle(from: tempDir)) { error in
            XCTAssertEqual(error as? MacroStoreError, .unsupportedBundleFileType)
        }
    }

    func testPersistenceEnforcesOwnerOnlyPOSIXPermissions() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-perms-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let storeDir = rootDir.appendingPathComponent("store", isDirectory: true)
        let storeURL = storeDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)

        try store.save([Macro(name: "First")])
        try store.save([Macro(name: "Second")])

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: storeDir.path)
        let dirMode = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(dirMode.map { $0 & 0o777 }, 0o700)

        let fileAttrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        let fileMode = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(fileMode.map { $0 & 0o777 }, 0o600)

        let backupAttrs = try FileManager.default.attributesOfItem(atPath: store.rollingBackupURL.path)
        let backupMode = (backupAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(backupMode.map { $0 & 0o777 }, 0o600)

        // Quarantine backup created during loadWithRecovery must also be 0600
        try Data("{ invalid json".utf8).write(to: storeURL)
        let recovery = store.loadWithRecovery()
        let quarantineURL = try XCTUnwrap(recovery.quarantineBackupURL)
        let quarantineAttrs = try FileManager.default.attributesOfItem(atPath: quarantineURL.path)
        let quarantineMode = (quarantineAttrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(quarantineMode.map { $0 & 0o777 }, 0o600)
    }

    func testImportPropagatesPrivilegedActionsTransitivelyAndHandlesCycles() {
        // Single-hop and multi-hop chains to AppleScript and Apple Shortcuts
        let scriptLeaf = Macro(
            name: "Script Leaf",
            actions: [MacroAction(kind: .executeAppleScript(script: "return 1"))],
            keyboardShortcut: nil
        )
        let middle = Macro(
            name: "Middle Caller",
            actions: [MacroAction(kind: .executeMacro(macroID: scriptLeaf.id))],
            keyboardShortcut: Keystroke(key: .m, modifiers: [.control, .option, .command])
        )
        let topWrapper = Macro(
            name: "Top Wrapper",
            actions: [MacroAction(kind: .executeMacro(macroID: middle.id))],
            keyboardShortcut: Keystroke(key: .t, modifiers: [.control, .option, .command])
        )

        let shortcutLeaf = Macro(
            name: "Shortcut Leaf",
            actions: [MacroAction(kind: .executeAppleShortcut(shortcutName: "Deploy"))],
            keyboardShortcut: nil
        )
        let shortcutWrapper = Macro(
            name: "Shortcut Wrapper",
            actions: [MacroAction(kind: .executeMacro(macroID: shortcutLeaf.id))],
            keyboardShortcut: Keystroke(key: .s, modifiers: [.control, .option, .command])
        )

        // Safe cyclic graph (A -> B -> A) must terminate and keep safe non-conflicting hotkeys
        let safeCycleAID = UUID()
        let safeCycleBID = UUID()
        let safeCycleA = Macro(
            id: safeCycleAID,
            name: "Safe Cycle A",
            actions: [MacroAction(kind: .executeMacro(macroID: safeCycleBID))],
            keyboardShortcut: Keystroke(key: .k, modifiers: [.control, .option, .command])
        )
        let safeCycleB = Macro(
            id: safeCycleBID,
            name: "Safe Cycle B",
            actions: [MacroAction(kind: .executeMacro(macroID: safeCycleAID))],
            keyboardShortcut: Keystroke(key: .l, modifiers: [.control, .option, .command])
        )

        // Privileged cyclic graph (C -> D -> C where D runs AppleScript) must terminate and strip both hotkeys
        let privCycleCID = UUID()
        let privCycleDID = UUID()
        let privCycleC = Macro(
            id: privCycleCID,
            name: "Priv Cycle C",
            actions: [MacroAction(kind: .executeMacro(macroID: privCycleDID))],
            keyboardShortcut: Keystroke(key: .c, modifiers: [.control, .option, .command])
        )
        let privCycleD = Macro(
            id: privCycleDID,
            name: "Priv Cycle D",
            actions: [
                MacroAction(kind: .executeAppleScript(script: "beep")),
                MacroAction(kind: .executeMacro(macroID: privCycleCID))
            ],
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command])
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [
                topWrapper, middle, scriptLeaf,
                shortcutWrapper, shortcutLeaf,
                safeCycleA, safeCycleB,
                privCycleC, privCycleD
            ]),
            existingMacros: [],
            installedBundleIDs: []
        )

        XCTAssertTrue(plan.hasHighRiskActions)
        // Transitive callers must have hotkeys stripped
        XCTAssertNil(plan.importedMacros[0].keyboardShortcut)  // Top Wrapper
        XCTAssertNil(plan.importedMacros[1].keyboardShortcut)  // Middle Caller
        XCTAssertNil(plan.importedMacros[3].keyboardShortcut)  // Shortcut Wrapper
        // Safe cycle keeps its hotkeys
        XCTAssertNotNil(plan.importedMacros[5].keyboardShortcut)  // Safe Cycle A
        XCTAssertNotNil(plan.importedMacros[6].keyboardShortcut)  // Safe Cycle B
        // Privileged cycle strips both hotkeys
        XCTAssertNil(plan.importedMacros[7].keyboardShortcut)  // Priv Cycle C
        XCTAssertNil(plan.importedMacros[8].keyboardShortcut)  // Priv Cycle D

        let strippedNames = Set(plan.strippedHotkeys.map(\.macroName))
        XCTAssertTrue(strippedNames.contains("Top Wrapper"))
        XCTAssertTrue(strippedNames.contains("Middle Caller"))
        XCTAssertTrue(strippedNames.contains("Shortcut Wrapper"))
        XCTAssertTrue(strippedNames.contains("Priv Cycle C"))
        XCTAssertTrue(strippedNames.contains("Priv Cycle D"))
    }

    func testImportHandlesExternalExecuteMacroTargetsConservatively() {
        let existingPrivileged = Macro(
            name: "Local AppleScript",
            actions: [MacroAction(kind: .executeAppleScript(script: "do shell script \"id\""))]
        )
        let unknownExternalID = UUID()

        let callsExistingPrivileged = Macro(
            name: "External Priv Caller",
            actions: [MacroAction(kind: .executeMacro(macroID: existingPrivileged.id))],
            keyboardShortcut: Keystroke(key: .p, modifiers: [.control, .option, .command])
        )
        let callsUnknownExternal = Macro(
            name: "Unknown External Caller",
            actions: [MacroAction(kind: .executeMacro(macroID: unknownExternalID))],
            keyboardShortcut: Keystroke(key: .u, modifiers: [.control, .option, .command])
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [callsExistingPrivileged, callsUnknownExternal]),
            existingMacros: [existingPrivileged],
            installedBundleIDs: []
        )

        // Calling an existing privileged local macro must flag high-risk and strip hotkey
        XCTAssertTrue(plan.hasHighRiskActions)
        XCTAssertTrue(
            plan.securityWarnings.contains { $0.macroName == "External Priv Caller" && $0.kind == .appleScript })
        XCTAssertNil(plan.importedMacros[0].keyboardShortcut)

        // Calling an unknown external macro UUID must conservatively strip hotkey
        XCTAssertNil(plan.importedMacros[1].keyboardShortcut)

        let strippedNames = Set(plan.strippedHotkeys.map(\.macroName))
        XCTAssertTrue(strippedNames.contains("External Priv Caller"))
        XCTAssertTrue(strippedNames.contains("Unknown External Caller"))
    }

    func testPersistenceAndImportScrubAXElementTargetValuePreview() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-value-preview-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let exportURL = tempDir.appendingPathComponent("export.keyloo")
        let legacyURL = tempDir.appendingPathComponent("legacy.json")
        let store = MacroStorePersistence(fileURL: storeURL)

        let sensitiveTarget = AXElementTarget(
            role: "AXTextField",
            title: "API Token",
            identifier: "api-token-field",
            valuePreview: "leaked-field-secret",
            ancestorRoles: ["AXWindow", "AXGroup"],
            indexInParent: 1,
            neighborTitles: ["Save"]
        )

        // 1. MacroAction.init / MacroActionKind.sanitized() strips valuePreview immediately
        let initAction = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: sensitiveTarget,
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        if case .systemClick(_, _, _, _, let target, _, _, _) = initAction.kind {
            XCTAssertNil(target?.valuePreview)
            XCTAssertEqual(target?.identifier, "api-token-field")
            XCTAssertEqual(target?.title, "API Token")
        } else {
            XCTFail("Expected systemClick action")
        }

        // Construct an action whose kind was mutated post-init so valuePreview is still populated in memory
        var unsanitizedAction = MacroAction(kind: .manualWait(seconds: 0))
        unsanitizedAction.kind = .systemClick(
            button: .left,
            clickCount: 1,
            modifiers: [],
            strategy: .element,
            elementTarget: sensitiveTarget,
            windowRelative: nil,
            screenPoint: nil,
            originalWindowSize: nil
        )
        let macro = Macro(name: "Token Click", actions: [unsanitizedAction])

        // 2. MacroStorePersistence.sanitizeForPersistence clears valuePreview
        let sanitizedMacros = MacroStorePersistence.sanitizeForPersistence([macro])
        if case .systemClick(_, _, _, _, let target, _, _, _) = sanitizedMacros[0].actions[0].kind {
            XCTAssertNil(target?.valuePreview)
            XCTAssertEqual(target?.identifier, "api-token-field")
        } else {
            XCTFail("Expected systemClick action")
        }

        // 3. save(_:) omits valuePreview from macros.json
        try store.save([macro])
        let rawSaved = try String(contentsOf: storeURL, encoding: .utf8)
        XCTAssertFalse(rawSaved.contains("leaked-field-secret"))
        XCTAssertFalse(rawSaved.contains("valuePreview"))
        XCTAssertTrue(rawSaved.contains("api-token-field"))

        // 4. exportBundle(_:to:) omits valuePreview from .keyloo bundle
        try store.exportBundle(MacroExportBundle(macros: [macro]), to: exportURL)
        let rawExported = try String(contentsOf: exportURL, encoding: .utf8)
        XCTAssertFalse(rawExported.contains("leaked-field-secret"))
        XCTAssertFalse(rawExported.contains("valuePreview"))
        XCTAssertTrue(rawExported.contains("api-token-field"))

        // 5. MacroImporter.prepareImport strips valuePreview from imported bundles
        let importPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [macro]),
            existingMacros: [],
            installedBundleIDs: []
        )
        if case .systemClick(_, _, _, _, let importedTarget, _, _, _) = importPlan.importedMacros[0].actions[0].kind {
            XCTAssertNil(importedTarget?.valuePreview)
            XCTAssertEqual(importedTarget?.identifier, "api-token-field")
        } else {
            XCTFail("Expected systemClick action")
        }

        // 6. Legacy JSON containing valuePreview decodes cleanly and strips valuePreview
        let rawEncoder = JSONEncoder()
        rawEncoder.dateEncodingStrategy = .iso8601
        let legacyData = try rawEncoder.encode([macro])
        let legacyJSON = try XCTUnwrap(String(data: legacyData, encoding: .utf8))
        XCTAssertTrue(legacyJSON.contains("leaked-field-secret"))
        XCTAssertTrue(legacyJSON.contains("valuePreview"))
        try legacyData.write(to: legacyURL)

        let legacyStore = MacroStorePersistence(fileURL: legacyURL)
        let decodedLegacy = try legacyStore.load()
        if case .systemClick(_, _, _, _, let decodedTarget, _, _, _) = decodedLegacy[0].actions[0].kind {
            XCTAssertNil(decodedTarget?.valuePreview)
            XCTAssertEqual(decodedTarget?.identifier, "api-token-field")
        } else {
            XCTFail("Expected systemClick action")
        }
    }

    func testImportIndexedHotkeyValidationAcrossScopesAndStrippedHotkeys() {
        // Verify canonical bucket key equivalence directly
        XCTAssertEqual(
            ShortcutScope.global.bucketKey,
            ShortcutScope.global.bucketKey
        )
        XCTAssertEqual(
            ShortcutScope.app(bundleID: "com.apple.Notes", appName: "Notes").bucketKey,
            ShortcutScope.app(bundleID: "COM.APPLE.NOTES", appName: "Notes Variant").bucketKey
        )
        XCTAssertEqual(
            ShortcutScope.website(host: "https://WWW.GitHub.com/keyloo").bucketKey,
            ShortcutScope.website(host: "github.com").bucketKey
        )
        XCTAssertNotEqual(
            ShortcutScope.global.bucketKey,
            ShortcutScope.app(bundleID: "com.apple.Notes", appName: "Notes").bucketKey
        )

        let globalShortcut = Keystroke(key: .g, modifiers: [.control, .option, .command])
        let appShortcut = Keystroke(key: .a, modifiers: [.control, .option, .command])
        let webShortcut = Keystroke(key: .w, modifiers: [.control, .option, .command])
        let bundleShortcut = Keystroke(key: .p, modifiers: [.control, .option, .command])
        let reservedShortcut = Keystroke(key: .space, modifiers: [.option, .command])

        let existingMacros = [
            Macro(
                name: "Existing Global",
                keyboardShortcut: globalShortcut,
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Existing Notes",
                keyboardShortcut: appShortcut,
                keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
            ),
            Macro(
                name: "Existing GitHub",
                keyboardShortcut: webShortcut,
                keyboardShortcutScope: .website(host: "https://www.GitHub.com/orgs/keyloo")
            ),
            Macro(
                name: "Existing No Shortcut",
                keyboardShortcut: nil,
                keyboardShortcutScope: .global
            )
        ]

        let globalActions = [
            (name: "Quick Launcher", keystroke: reservedShortcut)
        ]

        let bundleMacros = [
            // 0: Global duplicate (with .function modifier to verify NormalizedKeystroke matching)
            Macro(
                name: "Dup Global",
                keyboardShortcut: Keystroke(key: .g, modifiers: [.control, .option, .command, .function]),
                keyboardShortcutScope: .global
            ),
            // 1: Case-variant app bundle ID duplicate
            Macro(
                name: "Dup App Case Variant",
                keyboardShortcut: appShortcut,
                keyboardShortcutScope: .app(bundleID: "COM.APPLE.NOTES", appName: "Notes Copy")
            ),
            // 2: Host-variant website duplicate
            Macro(
                name: "Dup Website Host Variant",
                keyboardShortcut: webShortcut,
                keyboardShortcutScope: .website(host: "github.com")
            ),
            // 3: Same keystroke as globalShortcut, but different app scope -> allowed & kept
            Macro(
                name: "Finder Scoped Allowed",
                keyboardShortcut: globalShortcut,
                keyboardShortcutScope: .app(bundleID: "com.apple.Finder", appName: "Finder")
            ),
            // 4: Collides with reserved global action
            Macro(
                name: "Reserved Action",
                keyboardShortcut: reservedShortcut,
                keyboardShortcutScope: .global
            ),
            // 5: Bare key without non-shift modifier
            Macro(
                name: "Bare Key",
                keyboardShortcut: Keystroke(key: .k, modifiers: []),
                keyboardShortcutScope: .global
            ),
            // 6: Privileged macro stripped before indexing -> must NOT block subsequent imported macro
            Macro(
                name: "Privileged First",
                actions: [MacroAction(kind: .executeAppleScript(script: "beep"))],
                keyboardShortcut: bundleShortcut,
                keyboardShortcutScope: .global
            ),
            // 7: Reuses bundleShortcut after privileged macro was stripped -> kept
            Macro(
                name: "Safe After Privileged",
                actions: [MacroAction(kind: .typedText(text: "safe"))],
                keyboardShortcut: bundleShortcut,
                keyboardShortcutScope: .global
            ),
            // 8: Collides with #7 (which kept its hotkey) -> stripped
            Macro(
                name: "Dup Within Bundle",
                actions: [MacroAction(kind: .typedText(text: "dup"))],
                keyboardShortcut: bundleShortcut,
                keyboardShortcutScope: .global
            ),
            // 9: References a missing app
            Macro(
                name: "Missing App Macro",
                actions: [
                    MacroAction(
                        kind: .activateApp(
                            app: AppReference(bundleID: "com.example.MissingApp", name: "Missing"),
                            windowTitle: nil
                        )
                    )
                ]
            )
        ]

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: bundleMacros),
            existingMacros: existingMacros,
            installedBundleIDs: ["com.apple.Finder", "com.apple.Notes", "COM.APPLE.NOTES"],
            globalActions: globalActions
        )

        XCTAssertEqual(plan.importedMacros.count, bundleMacros.count)

        let expectedConflicts: [(macroName: String, conflict: HotkeyConflict)] = [
            ("Dup Global", .duplicateMacro(macroName: "Existing Global", scopeName: "Everywhere")),
            ("Dup App Case Variant", .duplicateMacro(macroName: "Existing Notes", scopeName: "Notes")),
            ("Dup Website Host Variant", .duplicateMacro(macroName: "Existing GitHub", scopeName: "github.com")),
            ("Reserved Action", .reservedGlobalAction(actionName: "Quick Launcher")),
            ("Bare Key", .missingModifiers(character: "k")),
            ("Dup Within Bundle", .duplicateMacro(macroName: "Safe After Privileged", scopeName: "Everywhere"))
        ]
        XCTAssertEqual(plan.hotkeyConflicts.count, expectedConflicts.count)
        for (actual, expected) in zip(plan.hotkeyConflicts, expectedConflicts) {
            XCTAssertEqual(actual.macroName, expected.macroName)
            XCTAssertEqual(actual.conflict, expected.conflict)
        }

        // Kept hotkeys
        XCTAssertEqual(plan.importedMacros[3].keyboardShortcut, globalShortcut)
        XCTAssertEqual(plan.importedMacros[7].keyboardShortcut, bundleShortcut)

        // Stripped hotkeys
        for strippedIndex in [0, 1, 2, 4, 5, 6, 8] {
            XCTAssertNil(plan.importedMacros[strippedIndex].keyboardShortcut)
        }
        XCTAssertEqual(
            plan.strippedHotkeys.map(\.macroName),
            [
                "Dup Global",
                "Dup App Case Variant",
                "Dup Website Host Variant",
                "Reserved Action",
                "Bare Key",
                "Privileged First",
                "Dup Within Bundle"
            ]
        )

        XCTAssertEqual(plan.missingAppBundleIDs, ["com.example.MissingApp"])
    }

    func testImportPrepare500MacrosWith500ExistingCompletesQuickly() {
        let keys = Array(KeyCode.allCases.prefix(26))
        let existingCount = MacroLimits.maxMacrosPerBundle
        let importCount = MacroLimits.maxMacrosPerBundle

        var existingMacros: [Macro] = []
        existingMacros.reserveCapacity(existingCount)
        for i in 0..<existingCount {
            let key = keys[i % keys.count]
            let scope: ShortcutScope
            switch i % 3 {
            case 0:
                scope = .app(bundleID: "com.example.existing.\(i)", appName: "Existing \(i)")
            case 1:
                scope = .website(host: "https://www.existing-\(i).example.com")
            default:
                scope = .app(bundleID: "com.example.shared.\(i)", appName: "Shared \(i)")
            }
            existingMacros.append(
                Macro(
                    name: "Existing \(i)",
                    keyboardShortcut: Keystroke(key: key, modifiers: [.control, .option, .command]),
                    keyboardShortcutScope: scope
                )
            )
        }

        var importedMacros: [Macro] = []
        importedMacros.reserveCapacity(importCount)
        for i in 0..<importCount {
            let key = keys[i % keys.count]
            let scope: ShortcutScope
            if i < 50 {
                // Intentional conflicts with first 50 existing macros (including case/host variants)
                switch i % 3 {
                case 0:
                    scope = .app(bundleID: "COM.EXAMPLE.EXISTING.\(i)", appName: "Existing \(i)")
                case 1:
                    scope = .website(host: "existing-\(i).example.com")
                default:
                    scope = .app(bundleID: "com.example.shared.\(i)", appName: "Shared \(i)")
                }
            } else {
                scope = .app(bundleID: "com.example.imported.\(i)", appName: "Imported \(i)")
            }
            importedMacros.append(
                Macro(
                    name: "Imported \(i)",
                    actions: [MacroAction(kind: .typedText(text: "macro-\(i)"))],
                    keyboardShortcut: Keystroke(key: key, modifiers: [.control, .option, .command]),
                    keyboardShortcutScope: scope
                )
            )
        }

        let globalActions = [
            (name: "Quick Launcher", keystroke: Keystroke(key: .space, modifiers: [.option, .command])),
            (name: "Quick Record", keystroke: Keystroke(key: .r, modifiers: [.control, .option, .command]))
        ]

        let start = CFAbsoluteTimeGetCurrent()
        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: importedMacros),
            existingMacros: existingMacros,
            installedBundleIDs: [],
            globalActions: globalActions
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(plan.importedMacros.count, importCount)
        // First 50 collide with existing macros; plus any non-conflicting imported macros with .r
        // collide with Quick Record
        XCTAssertGreaterThanOrEqual(plan.hotkeyConflicts.count, 50)
        XCTAssertGreaterThanOrEqual(plan.strippedHotkeys.count, 50)
        XCTAssertLessThan(
            elapsed, 2.0, "Indexed prepareImport for 500+500 macros should complete well under 2s (took \(elapsed)s)")
    }

    func testMacroRunLogBackwardCompatibleDecodingAndRoundTrip() throws {
        let logID = UUID()
        let actionID = UUID()

        // 1. Legacy JSON without failedActionID, failedStepIndex, or errorKind decodes cleanly
        let legacyJSON = """
            {
              "id": "\(logID.uuidString)",
              "startedAt": "2027-01-01T12:00:00Z",
              "durationSeconds": 1.25,
              "succeeded": false,
              "aborted": false,
              "errorMessage": "Legacy error message",
              "executedActionCount": 2
            }
            """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyDecoded = try decoder.decode(MacroRunLog.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.id, logID)
        XCTAssertEqual(legacyDecoded.durationSeconds, 1.25, accuracy: 0.0001)
        XCTAssertFalse(legacyDecoded.succeeded)
        XCTAssertFalse(legacyDecoded.aborted)
        XCTAssertEqual(legacyDecoded.errorMessage, "Legacy error message")
        XCTAssertEqual(legacyDecoded.executedActionCount, 2)
        XCTAssertNil(legacyDecoded.failedActionID)
        XCTAssertNil(legacyDecoded.failedStepIndex)
        XCTAssertNil(legacyDecoded.failedActionSummary)
        XCTAssertNil(legacyDecoded.errorKind)

        // 2. Round-trip with failure attribution fields populated
        let attributedLog = MacroRunLog(
            id: logID,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            durationSeconds: 0.45,
            succeeded: false,
            aborted: false,
            errorMessage: "Could not find UI element \"Save\".",
            executedActionCount: 2,
            failedActionID: actionID,
            failedStepIndex: 3,
            failedActionSummary: "Click \"Save\" button",
            errorKind: .elementNotFound
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(attributedLog)
        let roundTripped = try decoder.decode(MacroRunLog.self, from: encoded)
        XCTAssertEqual(roundTripped, attributedLog)
        XCTAssertEqual(roundTripped.failedActionID, actionID)
        XCTAssertEqual(roundTripped.failedStepIndex, 3)
        XCTAssertEqual(roundTripped.failedActionSummary, "Click \"Save\" button")
        XCTAssertEqual(roundTripped.errorKind, .elementNotFound)

        // 3. Unknown future errorKind string falls back to .unknown
        let futureJSON = """
            {
              "id": "\(logID.uuidString)",
              "startedAt": "2027-01-01T12:00:00Z",
              "durationSeconds": 0.1,
              "succeeded": false,
              "aborted": false,
              "errorMessage": "Future error",
              "executedActionCount": 1,
              "failedActionID": "\(actionID.uuidString)",
              "failedStepIndex": 1,
              "errorKind": "someFutureErrorKind"
            }
            """
        let futureDecoded = try decoder.decode(MacroRunLog.self, from: Data(futureJSON.utf8))
        XCTAssertEqual(futureDecoded.failedActionID, actionID)
        XCTAssertEqual(futureDecoded.failedStepIndex, 1)
        XCTAssertEqual(futureDecoded.errorKind, .unknown)
    }

    func testMacroActionIsEnabledCodableBackwardCompatibilityAndConversions() throws {
        let actionID = UUID()
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        // 1. Legacy JSON without isEnabled decodes as true
        let legacyJSON = """
            {
              "id": "\(actionID.uuidString)",
              "kind": {
                "typedText": {
                  "text": "Legacy step"
                }
              },
              "waitBeforeSeconds": 0.5,
              "shouldAutoLaunchApp": false
            }
            """
        let legacyDecoded = try decoder.decode(MacroAction.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.id, actionID)
        XCTAssertTrue(legacyDecoded.isEnabled)
        XCTAssertEqual(legacyDecoded.waitBeforeSeconds, 0.5, accuracy: 0.0001)

        // 2. Round-trip with isEnabled = false preserves false
        let disabledTyped = MacroAction(
            id: actionID,
            kind: .typedText(text: "Hi"),
            isEnabled: false
        )
        let encoded = try encoder.encode(disabledTyped)
        let roundTripped = try decoder.decode(MacroAction.self, from: encoded)
        XCTAssertEqual(roundTripped, disabledTyped)
        XCTAssertFalse(roundTripped.isEnabled)

        // 3. Conversions preserve isEnabled = false
        let convertedPaste = try XCTUnwrap(disabledTyped.convertedTypedTextToPaste())
        XCTAssertFalse(convertedPaste.isEnabled)

        let convertedKeys = try XCTUnwrap(disabledTyped.convertedTypedTextToKeystrokes())
        XCTAssertEqual(convertedKeys.count, 2)
        XCTAssertTrue(convertedKeys.allSatisfy { !$0.isEnabled })

        let disabledClick = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "OK"),
                windowRelative: RelativePoint(x: 40, y: 20),
                screenPoint: CodablePoint(x: 200, y: 150),
                originalWindowSize: nil
            ),
            isEnabled: false
        )
        let convertedClick = try XCTUnwrap(disabledClick.convertedClickToCoordinate())
        XCTAssertFalse(convertedClick.isEnabled)
    }

    func testUndoRedoCoalescesRapidEditsWithinIdleWindow() {
        var currentTime = Date(timeIntervalSince1970: 1_000)
        let history = UndoRedoManager<String>(maxHistory: 50, coalescingWindow: 1.0, now: { currentTime })

        // Typing 100 consecutive characters on the same field within the idle window uses 1 undo entry.
        var text = ""
        for idx in 1...100 {
            let previous = text
            text.append("a")
            currentTime = currentTime.addingTimeInterval(0.1)
            history.record(previousState: previous, newState: text, coalescingKey: "macro:1:name")
            XCTAssertEqual(history.undoCount, 1, "Character \(idx) should coalesce into the first undo entry")
        }

        XCTAssertEqual(history.undo(currentState: text), "")
        XCTAssertNil(history.undo(currentState: ""))
        XCTAssertEqual(history.redo(currentState: ""), text)
    }

    func testUndoRedoBreaksCoalescingOnTimeoutFieldOrUndo() {
        var currentTime = Date(timeIntervalSince1970: 2_000)
        let history = UndoRedoManager<String>(maxHistory: 50, coalescingWindow: 1.0, now: { currentTime })

        // 1. Structural mutation (nil key) followed by 120 coalesced chars preserves the earlier entry.
        history.record(previousState: "with-deleted-macro", newState: "after-delete")
        var state = "after-delete"
        for step in 0..<120 {
            let previous = state
            state = "script-\(step)"
            currentTime = currentTime.addingTimeInterval(0.15)
            history.record(previousState: previous, newState: state, coalescingKey: "action:1:appleScript")
        }
        XCTAssertEqual(history.undoCount, 2)

        // 2. Idle pause past coalescingWindow breaks the group.
        currentTime = currentTime.addingTimeInterval(1.5)
        history.record(previousState: state, newState: "after-pause", coalescingKey: "action:1:appleScript")
        XCTAssertEqual(history.undoCount, 3)

        // 3. Switching to a different field key breaks the group even within the idle window.
        currentTime = currentTime.addingTimeInterval(0.1)
        history.record(previousState: "after-pause", newState: "other-field", coalescingKey: "action:2:typedText")
        XCTAssertEqual(history.undoCount, 4)

        // 4. Structural edit (nil key) breaks the group.
        currentTime = currentTime.addingTimeInterval(0.1)
        history.record(previousState: "other-field", newState: "structural", coalescingKey: nil)
        XCTAssertEqual(history.undoCount, 5)

        // 5. Undo breaks coalescing so a subsequent edit with the same key starts a fresh entry.
        let undone = history.undo(currentState: "structural")
        XCTAssertEqual(undone, "other-field")
        XCTAssertEqual(history.undoCount, 4)
        currentTime = currentTime.addingTimeInterval(0.1)
        history.record(previousState: "other-field", newState: "after-undo", coalescingKey: "action:2:typedText")
        XCTAssertEqual(history.undoCount, 5)

        // Unwind all the way back to verify the initial structural entry was never evicted.
        XCTAssertEqual(history.undo(currentState: "after-undo"), "other-field")
        XCTAssertEqual(history.undo(currentState: "other-field"), "after-pause")
        XCTAssertEqual(history.undo(currentState: "after-pause"), state)
        XCTAssertEqual(history.undo(currentState: state), "after-delete")
        XCTAssertEqual(history.undo(currentState: "after-delete"), "with-deleted-macro")
        XCTAssertNil(history.undo(currentState: "with-deleted-macro"))
    }

    func testSaveRotatesRollingBackupWithIndependentInodes() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-save-rotation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let storeDir = rootDir.appendingPathComponent("store", isDirectory: true)
        let storeURL = storeDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)

        // 1. First save creates compact macros.json with 0600 permissions and skips rolling backup.
        let firstVersion = [Macro(name: "Version 1", actions: [MacroAction(kind: .typedText(text: "first"))])]
        try store.save(firstVersion)

        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.rollingBackupURL.path))
        let rawFirst = try String(contentsOf: storeURL, encoding: .utf8)
        XCTAssertFalse(rawFirst.contains("\n"))
        XCTAssertEqual(try store.load(), firstVersion)

        let v1Attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        let v1Mode = (v1Attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(v1Mode.map { $0 & 0o777 }, 0o600)
        let v1Inode = try XCTUnwrap((v1Attrs[.systemFileNumber] as? NSNumber)?.uint64Value)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: storeDir.path).sorted(), ["macros.json"])

        // 2. Simulate externally loosened permissions; second save rotates via hard link and tightens to 0600.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: storeURL.path)
        let secondVersion = [Macro(name: "Version 2", actions: [MacroAction(kind: .typedText(text: "second"))])]
        try store.save(secondVersion)

        XCTAssertEqual(try store.load(), secondVersion)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.rollingBackupURL.path))
        let backupStore = MacroStorePersistence(fileURL: store.rollingBackupURL)
        XCTAssertEqual(try backupStore.load(), firstVersion)

        let v2Attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        let v2Mode = (v2Attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(v2Mode.map { $0 & 0o777 }, 0o600)
        let v2Inode = try XCTUnwrap((v2Attrs[.systemFileNumber] as? NSNumber)?.uint64Value)

        let backup1Attrs = try FileManager.default.attributesOfItem(atPath: store.rollingBackupURL.path)
        let backup1Mode = (backup1Attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(backup1Mode.map { $0 & 0o777 }, 0o600)
        let backup1Inode = try XCTUnwrap((backup1Attrs[.systemFileNumber] as? NSNumber)?.uint64Value)

        XCTAssertEqual(backup1Inode, v1Inode)
        XCTAssertNotEqual(v2Inode, v1Inode)
        XCTAssertNotEqual(v2Inode, backup1Inode)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: storeDir.path).sorted(),
            ["macros.backup.json", "macros.json"]
        )

        // 3. Third save rotates again with independent inodes and no leftover staged temp files.
        let thirdVersion = [Macro(name: "Version 3", actions: [MacroAction(kind: .typedText(text: "third"))])]
        try store.save(thirdVersion)

        XCTAssertEqual(try store.load(), thirdVersion)
        XCTAssertEqual(try backupStore.load(), secondVersion)

        let v3Attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        let v3Mode = (v3Attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(v3Mode.map { $0 & 0o777 }, 0o600)
        let v3Inode = try XCTUnwrap((v3Attrs[.systemFileNumber] as? NSNumber)?.uint64Value)

        let backup2Attrs = try FileManager.default.attributesOfItem(atPath: store.rollingBackupURL.path)
        let backup2Mode = (backup2Attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(backup2Mode.map { $0 & 0o777 }, 0o600)
        let backup2Inode = try XCTUnwrap((backup2Attrs[.systemFileNumber] as? NSNumber)?.uint64Value)

        XCTAssertEqual(backup2Inode, v2Inode)
        XCTAssertNotEqual(v3Inode, v2Inode)
        XCTAssertNotEqual(v3Inode, backup2Inode)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: storeDir.path).sorted(),
            ["macros.backup.json", "macros.json"]
        )
    }

    func testLazySanitizeSkipsCleanAndScrubsDirtyMacros() {
        let cleanTarget = AXElementTarget(role: "AXButton", title: "Save", valuePreview: nil)
        let cleanMacros = [
            Macro(
                name: "Clean Text",
                actions: [
                    MacroAction(kind: .typedText(text: "hello")),
                    MacroAction(kind: .pasteText(text: "custom", strategy: .customText))
                ]
            ),
            Macro(
                name: "Clean Clipboard And Click",
                actions: [
                    MacroAction(kind: .pasteText(text: "", strategy: .currentClipboard)),
                    MacroAction(
                        kind: .systemClick(
                            button: .left,
                            clickCount: 1,
                            modifiers: [],
                            strategy: .element,
                            elementTarget: cleanTarget,
                            windowRelative: nil,
                            screenPoint: nil,
                            originalWindowSize: nil
                        )
                    )
                ]
            )
        ]

        let sanitizedClean = MacroStorePersistence.sanitizeForPersistence(cleanMacros)
        XCTAssertEqual(sanitizedClean, cleanMacros)
        XCTAssertEqual(
            cleanMacros.withUnsafeBufferPointer { $0.baseAddress },
            sanitizedClean.withUnsafeBufferPointer { $0.baseAddress }
        )

        var dirtyClickAction = MacroAction(kind: .manualWait(seconds: 0))
        dirtyClickAction.kind = .systemClick(
            button: .left,
            clickCount: 1,
            modifiers: [],
            strategy: .element,
            elementTarget: AXElementTarget(role: "AXTextField", title: "Token", valuePreview: "secret-preview"),
            windowRelative: nil,
            screenPoint: nil,
            originalWindowSize: nil
        )
        let dirtyMacros = [
            cleanMacros[0],
            Macro(
                name: "Dirty Clipboard",
                actions: [
                    MacroAction(kind: .pasteText(text: "secret-clipboard", strategy: .currentClipboard)),
                    MacroAction(kind: .pasteText(text: "keep-me", strategy: .customText))
                ]
            ),
            Macro(name: "Dirty Click", actions: [dirtyClickAction])
        ]

        let sanitizedDirty = MacroStorePersistence.sanitizeForPersistence(dirtyMacros)
        XCTAssertEqual(sanitizedDirty.count, 3)
        XCTAssertEqual(sanitizedDirty[0], cleanMacros[0])
        XCTAssertEqual(
            dirtyMacros[0].actions.withUnsafeBufferPointer { $0.baseAddress },
            sanitizedDirty[0].actions.withUnsafeBufferPointer { $0.baseAddress }
        )
        XCTAssertEqual(sanitizedDirty[1].actions[0].kind, .pasteText(text: "", strategy: .currentClipboard))
        XCTAssertEqual(sanitizedDirty[1].actions[1].kind, .pasteText(text: "keep-me", strategy: .customText))

        if case .systemClick(_, _, _, _, let sanitizedTarget, _, _, _) = sanitizedDirty[2].actions[0].kind {
            XCTAssertNil(sanitizedTarget?.valuePreview)
            XCTAssertEqual(sanitizedTarget?.title, "Token")
        } else {
            XCTFail("Expected sanitized systemClick action")
        }

        // Verify original input array was not mutated.
        XCTAssertEqual(
            dirtyMacros[1].actions[0].kind,
            .pasteText(text: "secret-clipboard", strategy: .currentClipboard)
        )
        if case .systemClick(_, _, _, _, let originalTarget, _, _, _) = dirtyMacros[2].actions[0].kind {
            XCTAssertEqual(originalTarget?.valuePreview, "secret-preview")
        } else {
            XCTFail("Expected original systemClick action")
        }
    }

    func testSaveAndFlushPerformanceOn200MacrosWith25RunLogs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-save-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        var library: [Macro] = []
        library.reserveCapacity(200)
        for index in 0..<200 {
            let logs: [MacroRunLog] = (0..<25).map { runIndex in
                MacroRunLog(
                    startedAt: fixedDate.addingTimeInterval(Double(runIndex) * 60.0),
                    durationSeconds: 0.25,
                    succeeded: true,
                    executedActionCount: 3
                )
            }
            library.append(
                Macro(
                    name: "Perf Macro \(index)",
                    actions: [
                        MacroAction(kind: .typedText(text: "Payload for macro \(index)")),
                        MacroAction(kind: .pasteText(text: "Snippet \(index)", strategy: .customText)),
                        MacroAction(kind: .manualWait(seconds: 0.1))
                    ],
                    runLogs: logs
                )
            )
        }

        let prettyEncoder = JSONEncoder()
        prettyEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        prettyEncoder.dateEncodingStrategy = .iso8601
        let prettyByteCount = try prettyEncoder.encode(library).count

        let saveStart = CFAbsoluteTimeGetCurrent()
        try store.save(library)
        var updatedLibrary = library
        updatedLibrary[0].name = "Perf Macro 0 Updated"
        try store.save(updatedLibrary)
        let saveElapsed = CFAbsoluteTimeGetCurrent() - saveStart

        let compactByteCount = try Data(contentsOf: storeURL).count
        XCTAssertLessThan(compactByteCount, prettyByteCount)
        XCTAssertLessThan(
            saveElapsed, 5.0, "Two compact saves with hard-link rotation should complete quickly (took \(saveElapsed)s)"
        )

        let writer = DebouncedMacroPersistence(
            persistence: store,
            debounceInterval: 5.0,
            queueLabel: "com.keyloo.test.perf-flush"
        )
        var flushedLibrary = updatedLibrary
        flushedLibrary[0].name = "Perf Macro 0 Flushed"
        writer.scheduleSave(flushedLibrary)

        let flushStart = CFAbsoluteTimeGetCurrent()
        let flushResult = writer.flush()
        let flushElapsed = CFAbsoluteTimeGetCurrent() - flushStart

        XCTAssertNotNil(flushResult)
        if case .failure(let error) = flushResult {
            XCTFail("Unexpected flush failure: \(error)")
        }
        XCTAssertLessThan(flushElapsed, 2.0, "Flush of 200 macros should stay fast (took \(flushElapsed)s)")
        XCTAssertEqual(try store.load().first?.name, "Perf Macro 0 Flushed")
        XCTAssertEqual(
            try MacroStorePersistence(fileURL: store.rollingBackupURL).load().first?.name,
            "Perf Macro 0 Updated"
        )
    }

    func testMacroIsEnabledDefaultsTrueOnLegacyJSONAndRoundTripsFalse() throws {
        // 1. Legacy JSON without isEnabled decodes as true
        let legacyID = UUID()
        let legacyJSON = """
            {
              "id": "\(legacyID.uuidString)",
              "name": "Legacy Macro",
              "actions": []
            }
            """
        let legacyDecoded = try JSONDecoder().decode(Macro.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyDecoded.id, legacyID)
        XCTAssertTrue(legacyDecoded.isEnabled)

        // 2. Round-trip with isEnabled = false preserves disabled state and saved settings
        let shortcut = Keystroke(key: .k, modifiers: [.control, .option, .command])
        let disabledMacro = Macro(
            name: "Paused Macro",
            actions: [MacroAction(kind: .typedText(text: "Hello"))],
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global,
            allowURLTrigger: true,
            isEnabled: false
        )
        let data = try JSONEncoder().encode(disabledMacro)
        let roundTripped = try JSONDecoder().decode(Macro.self, from: data)
        XCTAssertFalse(roundTripped.isEnabled)
        XCTAssertEqual(roundTripped.keyboardShortcut, shortcut)
        XCTAssertTrue(roundTripped.allowURLTrigger)
        XCTAssertEqual(roundTripped, disabledMacro)
    }
}
