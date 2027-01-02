import CoreGraphics
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class StubSearchSyncEventTapHandle: EventTapHandle {
    func setEnabled(_ enabled: Bool) {}
    func invalidate() {}
}

private final class StubSearchSyncEventTapBackend: EventTapBackend {
    func isAccessibilityTrusted() -> Bool {
        true
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        StubSearchSyncEventTapHandle()
    }
}

@MainActor
final class SearchSelectionSyncTests: XCTestCase {
    private func makeAppState(macros: [Macro]) throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-search-sync-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let permissions = PermissionsManager(
            trustProvider: { true },
            promptTrustProvider: { true },
            notificationCenter: NotificationCenter()
        )
        let eventMonitor = SystemEventMonitor(backend: StubSearchSyncEventTapBackend())
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            permissions: permissions,
            eventMonitor: eventMonitor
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

    func testSearchStoreTrimmingMatchingAndFocusRequest() {
        let store = MacroSearchStore()
        let safariScope = ShortcutScope.app(bundleID: "com.apple.Safari", name: "Safari")
        let shortcut = Keystroke(key: .d, modifiers: [.command, .shift])
        let deploy = Macro(
            name: "Deploy Release",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: safariScope
        )
        let standup = Macro(name: "Morning Standup")

        XCTAssertFalse(store.isSearchActive)
        XCTAssertTrue(store.matches(deploy))
        XCTAssertEqual(store.focusRequestToken, 0)

        store.searchQuery = "   \n\t  "
        XCTAssertFalse(store.isSearchActive)
        XCTAssertEqual(store.trimmedQuery, "")
        XCTAssertEqual(store.filteredMacros(from: [deploy, standup]).map(\.id), [deploy.id, standup.id])

        store.searchQuery = "  Safari  "
        XCTAssertTrue(store.isSearchActive)
        XCTAssertEqual(store.trimmedQuery, "Safari")
        XCTAssertTrue(store.matches(deploy))
        XCTAssertFalse(store.matches(standup))
        XCTAssertEqual(store.filteredMacros(from: [deploy, standup]).map(\.id), [deploy.id])

        store.clearSearch()
        XCTAssertEqual(store.searchQuery, "")
        XCTAssertFalse(store.isSearchActive)

        store.requestSearchFocus()
        store.requestSearchFocus()
        XCTAssertEqual(store.focusRequestToken, 2)
    }

    func testWhitespaceOnlySearchAllowsReordering() throws {
        let first = Macro(name: "Alpha")
        let second = Macro(name: "Beta")
        let appState = try makeAppState(macros: [first, second])
        appState.selectedMacroID = first.id

        // Whitespace-only query is treated as inactive search
        appState.searchStore.searchQuery = "   "
        XCTAssertTrue(appState.canMoveMacro(id: first.id, offset: 1))
        XCTAssertTrue(appState.canMoveSelectedItem(offset: 1))
        XCTAssertTrue(appState.moveSelectedItem(offset: 1))
        XCTAssertEqual(appState.macros.map(\.id), [second.id, first.id])

        // Non-empty trimmed query disables macro reordering
        appState.searchStore.searchQuery = "  Alpha  "
        XCTAssertFalse(appState.canMoveMacro(id: first.id, offset: -1))
        XCTAssertFalse(appState.canMoveSelectedItem(offset: -1))
        XCTAssertFalse(appState.moveSelectedItem(offset: -1))
        XCTAssertEqual(appState.macros.map(\.id), [second.id, first.id])
    }

    func testCreateAndDuplicateMacroSyncSearchVisibility() throws {
        let shortcut = Keystroke(key: .d, modifiers: [.command, .shift])
        let deploy = Macro(name: "Deploy Release", keyboardShortcut: shortcut)
        let standup = Macro(name: "Morning Standup")
        let appState = try makeAppState(macros: [deploy, standup])

        // Creating a macro that does not match active search clears the query
        appState.searchStore.searchQuery = "Deploy"
        let created = appState.createMacro(name: "Invoice Helper")
        XCTAssertEqual(appState.selectedMacroID, created.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")

        // Duplicating a macro whose copy still matches keeps the active query
        appState.searchStore.searchQuery = "Deploy"
        appState.duplicateMacro(deploy)
        let duplicateByName = try XCTUnwrap(appState.macros.first { $0.name == "Deploy Release Copy" })
        XCTAssertEqual(appState.selectedMacroID, duplicateByName.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "Deploy")

        // Duplicating strips the hotkey, so a hotkey-only filter clears to keep the copy visible
        appState.searchStore.searchQuery = shortcut.displayString
        appState.duplicateMacro(deploy)
        let duplicateByHotkeyID = try XCTUnwrap(appState.selectedMacroID)
        XCTAssertNotEqual(duplicateByHotkeyID, deploy.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")
    }

    func testLauncherFailureAndHighlightSyncSearchVisibility() throws {
        let action = MacroAction(kind: .typedText(text: "Hello"))
        let alpha = Macro(name: "Alpha", actions: [action])
        let beta = Macro(name: "Beta")
        let appState = try makeAppState(macros: [alpha, beta])

        var showWindowCount = 0
        appState.onShowMainWindow = { showWindowCount += 1 }

        // Quick Launcher Edit clears non-matching search
        appState.searchStore.searchQuery = "Beta"
        appState.editMacroFromLauncher(alpha)
        XCTAssertEqual(appState.selectedMacroID, alpha.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")
        XCTAssertEqual(showWindowCount, 1)

        // Inspect failure clears non-matching search and highlights failing action
        appState.searchStore.searchQuery = "Beta"
        let failure = MacroRunFailure(
            macroID: alpha.id,
            macroName: alpha.name,
            failedActionID: action.id,
            errorKind: .elementNotFound,
            message: "Missing button"
        )
        appState.inspectFailure(failure)
        XCTAssertEqual(appState.selectedMacroID, alpha.id)
        XCTAssertEqual(appState.selectionStore.highlightedActionID, action.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")
        XCTAssertEqual(showWindowCount, 2)

        // Highlight action clears non-matching search
        appState.searchStore.searchQuery = "Beta"
        appState.highlightAction(id: action.id, in: alpha.id)
        XCTAssertEqual(appState.selectedMacroID, alpha.id)
        XCTAssertEqual(appState.selectionStore.highlightedActionID, action.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")
    }

    func testStopRecordingAndImportSyncSearchVisibility() throws {
        let alpha = Macro(name: "Alpha")
        let beta = Macro(name: "Beta")
        let appState = try makeAppState(macros: [alpha, beta])
        defer { appState.stopRecording() }

        // Append recording to a macro hidden by active search clears the query on stop
        appState.searchStore.searchQuery = "Beta"
        appState.startRecording(into: alpha.id)
        appState.stopRecording()
        XCTAssertEqual(appState.selectedMacroID, alpha.id)
        XCTAssertEqual(appState.searchStore.searchQuery, "")

        // Confirming an import clears non-matching search so imported macro is visible
        let imported = Macro(name: "Imported Flow", actions: [MacroAction(kind: .typedText(text: "Hi"))])
        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [imported]),
            existingMacros: appState.macros,
            installedBundleIDs: [],
            mode: .importAsCopies,
            sourceFormat: .keyloo
        )
        appState.searchStore.searchQuery = "Beta"
        appState.pendingImportPlan = plan
        appState.confirmPendingImport(keepSafeHotkeys: true)

        let selectedID = try XCTUnwrap(appState.selectedMacroID)
        let selectedMacro = try XCTUnwrap(appState.macros.first { $0.id == selectedID })
        XCTAssertEqual(selectedMacro.name, "Imported Flow")
        XCTAssertEqual(appState.searchStore.searchQuery, "")
    }

    func testSyncSelectionToFilteredMacrosAndFocusSearch() throws {
        let alpha = Macro(name: "Alpha")
        let beta = Macro(name: "Beta")
        let appState = try makeAppState(macros: [alpha, beta])
        appState.selectedMacroID = alpha.id

        // Query excluding current selection switches selection to first matching macro
        appState.searchStore.searchQuery = "Beta"
        let syncedID = appState.syncSelectionToFilteredMacros()
        XCTAssertEqual(syncedID, beta.id)
        XCTAssertEqual(appState.selectedMacroID, beta.id)

        // Query matching zero macros returns nil while preserving prior selection for clear
        appState.searchStore.searchQuery = "NoSuchMacro"
        XCTAssertNil(appState.syncSelectionToFilteredMacros())
        XCTAssertEqual(appState.selectedMacroID, beta.id)

        // focusSidebarSearch opens main window and bumps focus token
        var showWindowCount = 0
        appState.onShowMainWindow = { showWindowCount += 1 }
        let beforeToken = appState.searchStore.focusRequestToken
        appState.focusSidebarSearch()
        XCTAssertEqual(showWindowCount, 1)
        XCTAssertEqual(appState.searchStore.focusRequestToken, beforeToken + 1)
    }
}
