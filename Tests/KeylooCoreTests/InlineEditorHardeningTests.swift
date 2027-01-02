import AppKit
import Foundation
import Keyloo
import KeylooCore
import XCTest

final class InlineEditorHardeningTests: XCTestCase {
    func testPasteStrategyCachesAndRestoresCustomText() {
        var cachedCustomText = ""

        let toClipboard = InlineEditorDraftPolicy.resolvePasteStrategyChange(
            currentText: "Confidential boilerplate",
            newStrategy: .currentClipboard,
            cachedCustomText: &cachedCustomText
        )
        XCTAssertEqual(toClipboard, .pasteText(text: "", strategy: .currentClipboard))
        XCTAssertEqual(cachedCustomText, "Confidential boilerplate")

        let restored = InlineEditorDraftPolicy.resolvePasteStrategyChange(
            currentText: "",
            newStrategy: .customText,
            cachedCustomText: &cachedCustomText
        )
        XCTAssertEqual(restored, .pasteText(text: "Confidential boilerplate", strategy: .customText))

        // Switching to .currentClipboard when text is already empty keeps the previous cached draft
        let emptyToClipboard = InlineEditorDraftPolicy.resolvePasteStrategyChange(
            currentText: "",
            newStrategy: .currentClipboard,
            cachedCustomText: &cachedCustomText
        )
        XCTAssertEqual(emptyToClipboard, .pasteText(text: "", strategy: .currentClipboard))
        XCTAssertEqual(cachedCustomText, "Confidential boilerplate")

        // Switching to .customText when model already carries text preserves model text
        let nonEmptyModel = InlineEditorDraftPolicy.resolvePasteStrategyChange(
            currentText: "Explicit model text",
            newStrategy: .customText,
            cachedCustomText: &cachedCustomText
        )
        XCTAssertEqual(nonEmptyModel, .pasteText(text: "Explicit model text", strategy: .customText))
    }

    func testPasteStrategyPersistenceScrubsCurrentClipboard() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-paste-scrub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let exportURL = tempDir.appendingPathComponent("export.json")
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let macro = Macro(
            name: "Clipboard Paste",
            actions: [
                MacroAction(kind: .pasteText(text: "Should be scrubbed", strategy: .currentClipboard))
            ]
        )

        let sanitized = MacroStorePersistence.sanitizeForPersistence([macro])
        XCTAssertEqual(
            sanitized.first?.actions.first?.kind,
            .pasteText(text: "", strategy: .currentClipboard)
        )

        try persistence.exportBundle(MacroExportBundle(macros: [macro]), to: exportURL)
        let loaded = try persistence.loadBundle(from: exportURL)
        XCTAssertEqual(
            loaded.macros.first?.actions.first?.kind,
            .pasteText(text: "", strategy: .currentClipboard)
        )
    }

    @MainActor
    func testBufferedDraftSyncUpdatesOnExternalModelChange() throws {
        let (appState, macroID, menuActionID, dockActionID) = try makeTestAppState()

        var menuSync = BufferedDraftSync(
            draft: MacroActionKind.formatMenuPath(["File", "Save"]),
            syncedValue: ["File", "Save"]
        )
        var dockSync = BufferedDraftSync(draft: "Downloads", syncedValue: "Downloads")

        // Commit a menu path edit and a dock item edit
        menuSync.draft = "File > Export > PDF"
        let parsedMenu = MacroActionKind.parseMenuPath(menuSync.draft)
        menuSync.recordCommit(
            normalizedDraft: MacroActionKind.formatMenuPath(parsedMenu),
            committedValue: parsedMenu
        )
        appState.updateAction(
            MacroAction(id: menuActionID, kind: .menuItemClick(menuPath: parsedMenu)),
            in: macroID
        )
        XCTAssertFalse(menuSync.syncModelValue(parsedMenu, format: MacroActionKind.formatMenuPath))

        dockSync.draft = "Desktop"
        dockSync.recordCommit(normalizedDraft: "Desktop", committedValue: "Desktop")
        appState.updateAction(
            MacroAction(id: dockActionID, kind: .dockItemCustom(name: "Desktop")),
            in: macroID
        )
        XCTAssertFalse(dockSync.syncModelValue("Desktop") { $0 })

        // Simulate Undo while dock field remains focused
        appState.undo()
        if case .dockItemClick(let undoneDockName, _) = appState.macros.first?.actions[1].kind {
            XCTAssertTrue(dockSync.syncModelValue(undoneDockName) { $0 })
            XCTAssertEqual(dockSync.draft, "Downloads")
            XCTAssertEqual(dockSync.lastSyncedValue, "Downloads")
            // Blur after Undo produces no change against the model
            XCTAssertEqual(dockSync.draft, undoneDockName)
        } else {
            XCTFail("Expected .dockItemClick after undo")
        }

        // Simulate Undo again while menu field remains focused
        appState.undo()
        if case .menuItemClick(let undoneMenuPath) = appState.macros.first?.actions[0].kind {
            XCTAssertTrue(menuSync.syncModelValue(undoneMenuPath, format: MacroActionKind.formatMenuPath))
            XCTAssertEqual(menuSync.draft, "File > Save")
            XCTAssertEqual(MacroActionKind.parseMenuPath(menuSync.draft), undoneMenuPath)
        } else {
            XCTFail("Expected .menuItemClick after second undo")
        }

        // Simulate Redo while menu field remains focused
        appState.redo()
        if case .menuItemClick(let redoneMenuPath) = appState.macros.first?.actions[0].kind {
            XCTAssertTrue(menuSync.syncModelValue(redoneMenuPath, format: MacroActionKind.formatMenuPath))
            XCTAssertEqual(menuSync.draft, "File > Export > PDF")
        } else {
            XCTFail("Expected .menuItemClick after redo")
        }
    }

    func testBufferedDraftSyncIgnoresOwnCommitEcho() {
        var sync = BufferedDraftSync(
            draft: "File > Save",
            syncedValue: ["File", "Save"]
        )

        sync.draft = "File > Export"
        sync.recordCommit(normalizedDraft: "File > Export", committedValue: ["File", "Export"])

        // User begins typing again before model echo arrives
        sync.draft = "File > Export > As"
        XCTAssertFalse(sync.syncModelValue(["File", "Export"], format: MacroActionKind.formatMenuPath))
        XCTAssertEqual(sync.draft, "File > Export > As")
    }

    @MainActor
    func testFlushAndRunMacroExecutesCommittedMenuPathDraft() throws {
        let (appState, macroID, menuActionID, _) = try makeTestAppState()
        let staleSnapshot = try XCTUnwrap(appState.macros.first(where: { $0.id == macroID }))

        var executedMacro: Macro?
        MacroDetailView.flushAndRunMacro(
            macroID: macroID,
            fallback: staleSnapshot,
            libraryStore: appState.libraryStore,
            resignFirstResponder: {
                appState.updateAction(
                    MacroAction(id: menuActionID, kind: .menuItemClick(menuPath: ["File", "Print…"])),
                    in: macroID
                )
            },
            runMacro: { macro in
                executedMacro = macro
            }
        )

        XCTAssertEqual(
            executedMacro?.actions.first?.kind,
            .menuItemClick(menuPath: ["File", "Print…"])
        )
    }

    @MainActor
    func testFlushAndRunMacroExecutesCommittedDockItemDraft() throws {
        let (appState, macroID, _, dockActionID) = try makeTestAppState()
        let staleSnapshot = try XCTUnwrap(appState.macros.first(where: { $0.id == macroID }))

        var executedMacro: Macro?
        MacroDetailView.flushAndRunMacro(
            macroID: macroID,
            fallback: staleSnapshot,
            libraryStore: appState.libraryStore,
            resignFirstResponder: {
                appState.updateAction(
                    MacroAction(id: dockActionID, kind: .dockItemCustom(name: "Applications")),
                    in: macroID
                )
            },
            runMacro: { macro in
                executedMacro = macro
            }
        )

        XCTAssertEqual(
            executedMacro?.actions[1].kind,
            .dockItemClick(itemName: "Applications", targetBundleID: nil)
        )
    }

    @MainActor
    func testFlushAndRunMacroResignsKeyWindowFirstResponder() throws {
        let (appState, macroID, _, _) = try makeTestAppState()
        let snapshot = try XCTUnwrap(appState.macros.first(where: { $0.id == macroID }))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        window.contentView?.addSubview(textView)
        XCTAssertTrue(window.makeFirstResponder(textView))
        XCTAssertTrue(window.firstResponder === textView)

        var notificationReceived = false
        let token = NotificationCenter.default.addObserver(
            forName: .keylooFlushInlineEditors,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        defer { NotificationCenter.default.removeObserver(token) }

        var ranMacroID: UUID?
        MacroDetailView.flushAndRunMacro(
            macroID: macroID,
            fallback: snapshot,
            libraryStore: appState.libraryStore,
            resignFirstResponder: {
                window.makeFirstResponder(nil)
                NotificationCenter.default.post(name: .keylooFlushInlineEditors, object: nil)
            },
            runMacro: { macro in
                ranMacroID = macro.id
            }
        )

        XCTAssertFalse(window.firstResponder === textView)
        XCTAssertTrue(notificationReceived)
        XCTAssertEqual(ranMacroID, macroID)
    }

    @MainActor
    func testDateFormatEmptyPreviewFallbackAndLiteralGuard() throws {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let emptySpec = DateFormatSpec(parts: [])
        XCTAssertEqual(emptySpec.previewDisplayText(for: date, timeZone: utc), "No format")
        XCTAssertFalse(emptySpec.previewDisplayText(for: date, timeZone: utc).isEmpty)

        let phantomLiteralSpec = DateFormatSpec(parts: [.literal("")])
        XCTAssertEqual(phantomLiteralSpec.previewDisplayText(for: date, timeZone: utc), "No format")

        XCTAssertEqual(DateFormatSpec.isoDate.previewDisplayText(for: date, timeZone: utc), "2026-12-30")

        // Empty custom literal is rejected; non-empty literals (including space) are allowed
        XCTAssertFalse(DateFormatEditorPopover.canAppendCustomLiteral(""))
        XCTAssertTrue(DateFormatEditorPopover.canAppendCustomLiteral("-"))
        XCTAssertTrue(DateFormatEditorPopover.canAppendCustomLiteral(" "))

        var editableSpec = DateFormatSpec(parts: [.yearFull])
        XCTAssertFalse(DateFormatEditorPopover.appendCustomLiteral("", to: &editableSpec))
        XCTAssertEqual(editableSpec.parts, [.yearFull])

        XCTAssertTrue(DateFormatEditorPopover.appendCustomLiteral("-", to: &editableSpec))
        XCTAssertEqual(editableSpec.parts, [.yearFull, .literal("-")])

        XCTAssertTrue(DateFormatEditorPopover.appendCustomLiteral(" ", to: &editableSpec))
        XCTAssertEqual(editableSpec.parts, [.yearFull, .literal("-"), .literal(" ")])
    }

    @MainActor
    private func makeTestAppState() throws -> (AppState, UUID, UUID, UUID) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-inline-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let menuAction = MacroAction(kind: .menuItemClick(menuPath: ["File", "Save"]))
        let dockAction = MacroAction(kind: .dockItemCustom(name: "Downloads"))
        let macro = Macro(name: "Inline Editor Test", actions: [menuAction, dockAction])
        try persistence.save([macro])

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

        return (appState, macro.id, menuAction.id, dockAction.id)
    }
}
