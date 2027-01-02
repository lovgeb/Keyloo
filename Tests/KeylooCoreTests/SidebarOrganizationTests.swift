import Foundation
import Keyloo
import KeylooCore
import XCTest

@MainActor
final class SidebarOrganizationTests: XCTestCase {
    private func makeIsolatedUserDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "app.keyloo.sidebar.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return (defaults, suiteName)
    }

    private func makeAppState(
        macros: [Macro],
        userDefaults: UserDefaults? = nil
    ) throws -> (appState: AppState, storeURL: URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-sidebar-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let defaults: UserDefaults
        if let userDefaults {
            defaults = userDefaults
        } else {
            defaults = makeIsolatedUserDefaults().defaults
        }

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        return (appState, storeURL)
    }

    func testLegacyMacrosJSONAndBundleWithoutIsPinnedDecodeAsFalse() throws {
        let macroID = UUID()
        let legacyMacroJSON = """
            [
              {
                "id": "\(macroID.uuidString)",
                "name": "Legacy Macro",
                "actions": []
              }
            ]
            """

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-legacy-pin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: tempDir)
        }

        // 1. Legacy macros.json loads via loadWithRecovery without corruption warnings
        let storeURL = tempDir.appendingPathComponent("macros.json")
        try Data(legacyMacroJSON.utf8).write(to: storeURL)
        let persistence = MacroStorePersistence(fileURL: storeURL)
        let recovery = persistence.loadWithRecovery()

        XCTAssertFalse(recovery.hadCorruption)
        XCTAssertEqual(recovery.skippedEntryCount, 0)
        XCTAssertEqual(recovery.macros.count, 1)
        XCTAssertEqual(recovery.macros[0].id, macroID)
        XCTAssertFalse(recovery.macros[0].isPinned)

        // 2. Legacy .keyloo bundle without isPinned decodes cleanly with isPinned == false
        let legacyBundleJSON = """
            {
              "schemaVersion": 1,
              "exportedAt": "2026-01-01T00:00:00Z",
              "macros": [
                {
                  "id": "\(macroID.uuidString)",
                  "name": "Legacy Bundled Macro",
                  "actions": []
                }
              ]
            }
            """
        let bundleURL = tempDir.appendingPathComponent("legacy.keyloo")
        try Data(legacyBundleJSON.utf8).write(to: bundleURL)

        let loadedBundle = try persistence.loadBundle(from: bundleURL)
        XCTAssertEqual(loadedBundle.macros.count, 1)
        XCTAssertFalse(loadedBundle.macros[0].isPinned)

        // 3. Round-trip with isPinned == true preserves pinned state
        let pinnedMacro = Macro(name: "Pinned Macro", isPinned: true)
        try persistence.save([pinnedMacro])
        let reloaded = try persistence.load()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertTrue(reloaded[0].isPinned)
    }

    func testTogglePinMacroPersistsSupportsUndoRedoAndSkipsHotkeyReindexing() throws {
        let shortcut = Keystroke(key: .p, modifiers: [.control, .option, .command])
        let macro = Macro(
            name: "Daily Standup",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global
        )
        let (appState, storeURL) = try makeAppState(macros: [macro])

        let baselineRevision = appState.libraryStore.shortcutRevision
        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount

        // Pin macro
        appState.togglePinMacro(id: macro.id)
        XCTAssertTrue(appState.macros[0].isPinned)
        XCTAssertTrue(appState.canUndo)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)

        // Flush persistence and confirm saved to disk
        appState.flushPendingPersistence()
        let savedAfterPin = try MacroStorePersistence(fileURL: storeURL).load()
        XCTAssertEqual(savedAfterPin.first?.isPinned, true)

        // Undo reverts pin cleanly
        appState.undo()
        XCTAssertFalse(appState.macros[0].isPinned)
        XCTAssertTrue(appState.canRedo)

        // Redo reapplies pin cleanly
        appState.redo()
        XCTAssertTrue(appState.macros[0].isPinned)

        // Unpin macro does not touch shortcut revision or recognizer index
        let revBeforeUnpin = appState.libraryStore.shortcutRevision
        let rebuildsBeforeUnpin = appState.shortcutRecognizer.macroIndexRebuildCount
        appState.togglePinMacro(id: macro.id)
        XCTAssertFalse(appState.macros[0].isPinned)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, revBeforeUnpin)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, rebuildsBeforeUnpin)
    }

    func testScopeFiltersAndSortOrdersReturnDeterministicResults() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let sharedShortcut = Keystroke(key: .k, modifiers: [.control, .option, .command])
        let uniqueShortcut = Keystroke(key: .u, modifiers: [.control, .option, .command])

        let globalPinned = Macro(
            name: "Zebra Global",
            actions: [MacroAction(kind: .typedText(text: "1"))],
            keyboardShortcut: sharedShortcut,
            keyboardShortcutScope: .global,
            runLogs: [
                MacroRunLog(
                    startedAt: now.addingTimeInterval(-300),
                    durationSeconds: 0.1,
                    succeeded: true,
                    executedActionCount: 1
                )
            ],
            isPinned: true
        )
        let globalConflict = Macro(
            name: "Alpha Conflict",
            actions: [
                MacroAction(kind: .typedText(text: "1")),
                MacroAction(kind: .typedText(text: "2")),
                MacroAction(kind: .typedText(text: "3"))
            ],
            keyboardShortcut: sharedShortcut,
            keyboardShortcutScope: .global,
            runLogs: [
                MacroRunLog(
                    startedAt: now.addingTimeInterval(-60),
                    durationSeconds: 0.2,
                    succeeded: true,
                    executedActionCount: 3
                )
            ]
        )
        let appMacro = Macro(
            name: "Notes Formatter",
            actions: [
                MacroAction(kind: .typedText(text: "1")),
                MacroAction(kind: .typedText(text: "2"))
            ],
            keyboardShortcut: uniqueShortcut,
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        let websiteMacro = Macro(
            name: "GitHub PR Template",
            actions: [],
            keyboardShortcut: nil,
            keyboardShortcutScope: .website(host: "github.com")
        )

        let macros = [globalPinned, globalConflict, appMacro, websiteMacro]
        let (appState, _) = try makeAppState(macros: macros)
        let searchStore = appState.searchStore

        let conflictLookup: (Macro) -> [HotkeyConflict] = { macro in
            appState.hotkeyConflicts(for: macro)
        }

        // Scope filters
        searchStore.scopeFilter = .all
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalPinned.id, globalConflict.id, appMacro.id, websiteMacro.id]
        )

        searchStore.scopeFilter = .pinned
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalPinned.id]
        )

        searchStore.scopeFilter = .global
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalPinned.id, globalConflict.id]
        )

        searchStore.scopeFilter = .app
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [appMacro.id]
        )

        searchStore.scopeFilter = .website
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [websiteMacro.id]
        )

        searchStore.scopeFilter = .conflicts
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalPinned.id, globalConflict.id]
        )

        // Sort orders (reset filter to .all)
        searchStore.scopeFilter = .all

        searchStore.sortOrder = .manual
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalPinned.id, globalConflict.id, appMacro.id, websiteMacro.id]
        )

        searchStore.sortOrder = .nameAscending
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalConflict.id, websiteMacro.id, appMacro.id, globalPinned.id]
        )

        searchStore.sortOrder = .recentlyRun
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalConflict.id, globalPinned.id, websiteMacro.id, appMacro.id]
        )

        searchStore.sortOrder = .stepCount
        XCTAssertEqual(
            searchStore.filteredMacros(from: appState.macros, conflictsForMacro: conflictLookup).map(\.id),
            [globalConflict.id, appMacro.id, globalPinned.id, websiteMacro.id]
        )
    }

    func testSectionsBuilderOrderingInByScopeAndFlatModes() {
        let (defaults, _) = makeIsolatedUserDefaults()
        let searchStore = MacroSearchStore(userDefaults: defaults)

        let pinnedApp = Macro(
            name: "Pinned Notes",
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes"),
            isPinned: true
        )
        let webMacro = Macro(
            name: "Docs Search",
            keyboardShortcutScope: .website(host: "developer.apple.com")
        )
        let safariMacro = Macro(
            name: "Safari Tab",
            keyboardShortcutScope: .app(bundleID: "com.apple.Safari", appName: "Safari")
        )
        let finderMacro = Macro(
            name: "Finder Copy",
            keyboardShortcutScope: .app(bundleID: "com.apple.finder", appName: "Finder")
        )
        let globalMacro = Macro(
            name: "Global Snippet",
            keyboardShortcutScope: .global
        )
        let safariCaseVariant = Macro(
            name: "Safari Reload",
            keyboardShortcutScope: .app(bundleID: "COM.APPLE.SAFARI", appName: "Safari")
        )

        let macros = [pinnedApp, webMacro, safariMacro, finderMacro, globalMacro, safariCaseVariant]

        // byScope mode: Pinned -> Everywhere -> Finder -> Safari (case-insensitive grouped) -> Websites
        searchStore.groupingMode = .byScope
        let grouped = searchStore.sections(from: macros)
        XCTAssertEqual(
            grouped.map(\.id),
            [
                MacroSidebarSection.pinnedID,
                MacroSidebarSection.globalID,
                MacroSidebarSection.appSectionID(bundleID: "com.apple.finder"),
                MacroSidebarSection.appSectionID(bundleID: "com.apple.safari"),
                MacroSidebarSection.websiteID
            ]
        )
        XCTAssertEqual(grouped.map(\.title), ["Pinned", "Everywhere", "Finder", "Safari", "Websites"])
        XCTAssertEqual(grouped[0].macros.map(\.id), [pinnedApp.id])
        XCTAssertEqual(grouped[1].macros.map(\.id), [globalMacro.id])
        XCTAssertEqual(grouped[2].macros.map(\.id), [finderMacro.id])
        XCTAssertEqual(grouped[3].macros.map(\.id), [safariMacro.id, safariCaseVariant.id])
        XCTAssertEqual(grouped[4].macros.map(\.id), [webMacro.id])

        // flat mode with pinned macros: Pinned -> Macros
        searchStore.groupingMode = .flat
        let flatWithPinned = searchStore.sections(from: macros)
        XCTAssertEqual(flatWithPinned.map(\.id), [MacroSidebarSection.pinnedID, MacroSidebarSection.flatID])
        XCTAssertEqual(flatWithPinned[0].macros.map(\.id), [pinnedApp.id])
        XCTAssertEqual(
            flatWithPinned[1].macros.map(\.id),
            [webMacro.id, safariMacro.id, finderMacro.id, globalMacro.id, safariCaseVariant.id]
        )

        // flat mode without pinned macros: single flat section
        let unpinnedOnly = [webMacro, globalMacro]
        let flatOnly = searchStore.sections(from: unpinnedOnly)
        XCTAssertEqual(flatOnly.map(\.id), [MacroSidebarSection.flatID])
        XCTAssertEqual(flatOnly[0].macros.map(\.id), [webMacro.id, globalMacro.id])
    }

    func testSidebarLayoutPersistsInUserDefaultsWhileFiltersRemainSessionLocal() {
        let (defaults, _) = makeIsolatedUserDefaults()

        let firstStore = MacroSearchStore(userDefaults: defaults)
        XCTAssertEqual(firstStore.groupingMode, .byScope)
        XCTAssertEqual(firstStore.sortOrder, .manual)
        XCTAssertTrue(firstStore.collapsedSectionIDs.isEmpty)

        firstStore.searchQuery = "deploy"
        firstStore.scopeFilter = .conflicts
        firstStore.groupingMode = .flat
        firstStore.sortOrder = .recentlyRun
        firstStore.toggleSectionCollapsed(MacroSidebarSection.globalID)
        firstStore.toggleSectionCollapsed(MacroSidebarSection.websiteID)

        // Simulate app relaunch with a new MacroSearchStore backed by the same UserDefaults
        let relaunchedStore = MacroSearchStore(userDefaults: defaults)
        XCTAssertEqual(relaunchedStore.groupingMode, .flat)
        XCTAssertEqual(relaunchedStore.sortOrder, .recentlyRun)
        XCTAssertEqual(
            relaunchedStore.collapsedSectionIDs,
            [MacroSidebarSection.globalID, MacroSidebarSection.websiteID]
        )
        // Session-local fields must reset on relaunch
        XCTAssertEqual(relaunchedStore.searchQuery, "")
        XCTAssertEqual(relaunchedStore.scopeFilter, .all)
    }

    func testManualReorderingConstraintsAndSectionScopedMoves() throws {
        let g1 = Macro(name: "Global 1", keyboardShortcutScope: .global)
        let a1 = Macro(name: "Notes 1", keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes"))
        let g2 = Macro(name: "Global 2", keyboardShortcutScope: .global)
        let a2 = Macro(name: "Notes 2", keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes"))

        let (appState, _) = try makeAppState(macros: [g1, a1, g2, a2])

        // In byScope + manual + all + empty query: moves within the same scope section are allowed
        appState.searchStore.groupingMode = .byScope
        appState.searchStore.sortOrder = .manual
        appState.searchStore.scopeFilter = .all
        appState.searchStore.searchQuery = ""

        XCTAssertFalse(appState.canMoveMacro(id: g1.id, offset: -1))
        XCTAssertTrue(appState.canMoveMacro(id: g1.id, offset: 1))
        XCTAssertTrue(appState.canMoveMacro(id: a2.id, offset: -1))
        XCTAssertFalse(appState.canMoveMacro(id: a2.id, offset: 1))

        // Moving g1 down swaps g1 and g2 in-place without disturbing Notes macros
        XCTAssertTrue(appState.moveMacro(id: g1.id, offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [g2.id, a1.id, g1.id, a2.id])

        // Non-empty search disables reordering
        appState.searchStore.searchQuery = "Global"
        XCTAssertFalse(appState.canMoveMacro(id: g2.id, offset: 1))
        XCTAssertFalse(appState.moveMacro(id: g2.id, offset: 1))
        appState.searchStore.searchQuery = ""

        // Active scopeFilter disables reordering
        appState.searchStore.scopeFilter = .global
        XCTAssertFalse(appState.canMoveMacro(id: g2.id, offset: 1))
        XCTAssertFalse(appState.moveMacro(id: g2.id, offset: 1))
        appState.searchStore.scopeFilter = .all

        // Non-manual sortOrder disables reordering
        appState.searchStore.sortOrder = .nameAscending
        XCTAssertFalse(appState.canMoveMacro(id: g2.id, offset: 1))
        XCTAssertFalse(appState.moveMacro(id: g2.id, offset: 1))
        appState.searchStore.sortOrder = .manual

        // In flat mode, moving across scope types is allowed
        appState.searchStore.groupingMode = .flat
        XCTAssertTrue(appState.canMoveMacro(id: a1.id, offset: -1))
        XCTAssertTrue(appState.moveMacro(id: a1.id, offset: -1))
        XCTAssertEqual(appState.macros.map(\.id), [a1.id, g2.id, g1.id, a2.id])

        // Collapsing a section does not rebuild shortcut indexes
        let baselineRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        appState.searchStore.toggleSectionCollapsed(MacroSidebarSection.globalID)
        XCTAssertTrue(appState.searchStore.isSectionCollapsed(MacroSidebarSection.globalID))
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineRebuilds)
    }
}
