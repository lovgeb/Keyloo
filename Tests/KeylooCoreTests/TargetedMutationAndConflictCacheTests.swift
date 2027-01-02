import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private struct CountingEquatableState: Equatable {
    static var comparisonCount: Int = 0

    let value: Int

    static func == (lhs: CountingEquatableState, rhs: CountingEquatableState) -> Bool {
        comparisonCount += 1
        return lhs.value == rhs.value
    }
}

private final class RecordingMockExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [MacroAction] = []
    private var onExecute: (() -> Void)?

    var executedActions: [MacroAction] {
        lock.withLock { actions }
    }

    func setOnExecute(_ callback: (() -> Void)?) {
        lock.withLock { onExecute = callback }
    }

    func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let callback: (() -> Void)? = lock.withLock {
            actions.append(action)
            return onExecute
        }
        callback?()
    }
}

@MainActor
final class TargetedMutationAndConflictCacheTests: XCTestCase {
    private func makeAppState(
        macros: [Macro],
        runner: MacroRunner? = nil
    ) async throws -> AppState {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-targeted-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let suiteName = "app.keyloo.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            runner: runner
        )
        await appState.waitForInitialLoad()
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        return appState
    }

    private func makeLargeMacroLibrary(count: Int) -> [Macro] {
        let modifierCombos: [ModifierFlags] = [
            [.control],
            [.option],
            [.command],
            [.control, .option],
            [.control, .command],
            [.option, .command],
            [.control, .shift],
            [.option, .shift],
            [.command, .shift],
            [.control, .option, .command]
        ]
        let keys = KeyCode.allCases.filter { $0 != .escape && $0 != .return && $0 != .keypadEnter }

        var result: [Macro] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let key = keys[index % keys.count]
            let mods = modifierCombos[(index / keys.count) % modifierCombos.count]
            let scope: ShortcutScope
            switch index % 3 {
            case 0:
                scope = .website(host: "site\(index).example.com")
            case 1:
                scope = .app(bundleID: "com.example.app\(index)", appName: "App \(index)")
            default:
                scope = .global
            }
            result.append(
                Macro(
                    name: "Macro \(index)",
                    actions: [
                        MacroAction(kind: .typedText(text: "Initial text \(index)")),
                        MacroAction(kind: .manualWait(seconds: 0.2)),
                        MacroAction(kind: .pasteText(text: "Clip \(index)", strategy: .customText))
                    ],
                    keyboardShortcut: Keystroke(key: key, modifiers: mods),
                    keyboardShortcutScope: scope
                )
            )
        }
        return result
    }

    func testUndoRedoManagerRecordUncheckedSkipsEqualityComparison() {
        CountingEquatableState.comparisonCount = 0
        let history = UndoRedoManager<CountingEquatableState>(maxHistory: 2)

        // Legacy record(previousState:newState:) compares states once and ignores equal transitions
        history.record(
            previousState: CountingEquatableState(value: 1),
            newState: CountingEquatableState(value: 1)
        )
        XCTAssertEqual(CountingEquatableState.comparisonCount, 1)
        XCTAssertFalse(history.canUndo)

        history.record(
            previousState: CountingEquatableState(value: 1),
            newState: CountingEquatableState(value: 2)
        )
        XCTAssertEqual(CountingEquatableState.comparisonCount, 2)
        XCTAssertTrue(history.canUndo)

        // recordUnchecked(previousState:) must perform zero equality comparisons
        let countBeforeUnchecked = CountingEquatableState.comparisonCount
        history.recordUnchecked(previousState: CountingEquatableState(value: 2))
        history.recordUnchecked(previousState: CountingEquatableState(value: 3))
        XCTAssertEqual(CountingEquatableState.comparisonCount, countBeforeUnchecked)

        // History trimming (maxHistory: 2) and undo/redo order remain intact
        XCTAssertEqual(history.undo(currentState: CountingEquatableState(value: 4))?.value, 3)
        XCTAssertEqual(history.undo(currentState: CountingEquatableState(value: 3))?.value, 2)
        XCTAssertNil(history.undo(currentState: CountingEquatableState(value: 2)))
        XCTAssertEqual(history.redo(currentState: CountingEquatableState(value: 2))?.value, 3)
    }

    func testNameAndActionEditsSkipHotkeyReindexingAndPreserveUndoRedo() async throws {
        let action = MacroAction(kind: .typedText(text: "Hello"))
        let macroWithShortcut = Macro(
            name: "Greeting",
            actions: [action],
            keyboardShortcut: Keystroke(key: .g, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .global
        )
        let macroWithoutShortcut = Macro(
            name: "Plain",
            actions: [MacroAction(kind: .typedText(text: "World"))]
        )

        let appState = try await makeAppState(macros: [macroWithShortcut, macroWithoutShortcut])
        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount

        // No-op macro and action updates must not record undo history or rebuild indexes
        appState.updateMacro(macroWithShortcut)
        appState.updateAction(action, in: macroWithShortcut.id)
        XCTAssertFalse(appState.canUndo)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)

        // Editing macro name (with and without shortcut) must not rebuild shortcut indexes
        var renamedPlain = macroWithoutShortcut
        renamedPlain.name = "Plain Edited"
        appState.updateMacro(renamedPlain)

        var renamedShortcut = macroWithShortcut
        renamedShortcut.name = "Greeting Edited"
        appState.updateMacro(renamedShortcut)

        // Editing action text must not rebuild shortcut indexes
        var editedAction = action
        editedAction.kind = .typedText(text: "Hello, Keyloo!")
        appState.updateAction(editedAction, in: macroWithShortcut.id)

        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.macros[0].name, "Greeting Edited")
        XCTAssertEqual(appState.macros[0].actions[0].kind, .typedText(text: "Hello, Keyloo!"))
        XCTAssertTrue(appState.canUndo)

        // Undo & redo restore state and sync macro hotkeys without rebuilding global action hotkeys
        appState.undo()
        XCTAssertEqual(appState.macros[0].actions[0].kind, .typedText(text: "Hello"))
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 1)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)

        appState.redo()
        XCTAssertEqual(appState.macros[0].actions[0].kind, .typedText(text: "Hello, Keyloo!"))
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 2)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
    }

    func testRenamingShortcutBearingMacroInvalidatesConflictCacheWithoutReindexing() async throws {
        let sharedShortcut = Keystroke(key: .d, modifiers: [.control, .option, .command])
        let macroA = Macro(name: "Original Name", keyboardShortcut: sharedShortcut, keyboardShortcutScope: .global)
        let macroB = Macro(name: "Conflicting Macro", keyboardShortcut: sharedShortcut, keyboardShortcutScope: .global)
        let macroC = Macro(name: "No Shortcut Macro", keyboardShortcut: nil, keyboardShortcutScope: .global)

        let appState = try await makeAppState(macros: [macroA, macroB, macroC])
        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount

        // Initial conflict lookup misses once and reports macroA's original name
        let initialConflicts = appState.hotkeyConflicts(for: appState.macros[1])
        XCTAssertEqual(initialConflicts, [.duplicateMacro(macroName: "Original Name", scopeName: "Everywhere")])
        let missesAfterWarmup = appState.hotkeyConflictCache.missCount
        let hitsAfterWarmup = appState.hotkeyConflictCache.hitCount

        // Repeated lookup hits cache in O(1)
        let repeatedConflicts = appState.hotkeyConflicts(for: appState.macros[1])
        XCTAssertEqual(repeatedConflicts, initialConflicts)
        XCTAssertEqual(appState.hotkeyConflictCache.missCount, missesAfterWarmup)
        XCTAssertEqual(appState.hotkeyConflictCache.hitCount, hitsAfterWarmup + 1)

        // Renaming a macro without a shortcut must NOT invalidate the conflict cache
        let revisionBeforePlainRename = appState.libraryStore.shortcutRevision
        var renamedC = appState.macros[2]
        renamedC.name = "Still No Shortcut"
        appState.updateMacro(renamedC)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, revisionBeforePlainRename)

        _ = appState.hotkeyConflicts(for: appState.macros[1])
        XCTAssertEqual(appState.hotkeyConflictCache.missCount, missesAfterWarmup)
        XCTAssertEqual(appState.hotkeyConflictCache.hitCount, hitsAfterWarmup + 2)

        // Renaming macroA (which has an active shortcut) must invalidate the conflict cache
        // so duplicate conflict banners display the new name, while still skipping index rebuilds.
        var renamedA = appState.macros[0]
        renamedA.name = "Renamed Macro"
        appState.updateMacro(renamedA)

        XCTAssertEqual(appState.libraryStore.shortcutRevision, revisionBeforePlainRename + 1)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)

        let updatedConflicts = appState.hotkeyConflicts(for: appState.macros[1])
        XCTAssertEqual(updatedConflicts, [.duplicateMacro(macroName: "Renamed Macro", scopeName: "Everywhere")])
        XCTAssertEqual(appState.hotkeyConflictCache.missCount, missesAfterWarmup + 1)
    }

    func testShortcutAndScopeChangesSyncOnlyMacroHotkeysAndGlobalPreferencesSyncOnlyGlobalHotkeys() async throws {
        let shortcut = Keystroke(key: .k, modifiers: [.control, .option, .command])
        let macro = Macro(name: "Test Macro", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let appState = try await makeAppState(macros: [macro])

        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount
        let baselineLibraryRev = appState.libraryStore.shortcutRevision
        let baselineGlobalRev = appState.preferencesStore.globalHotkeyRevision

        // Warm conflict cache
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[0]).isEmpty)
        let missesAfterWarmup = appState.hotkeyConflictCache.missCount

        // Changing macro shortcut syncs ONLY macro hotkeys and bumps library revision
        var updated = appState.macros[0]
        updated.keyboardShortcut = Keystroke(key: .j, modifiers: [.control, .option, .command])
        appState.updateMacro(updated)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 1)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineLibraryRev + 1)

        // Changing macro scope syncs ONLY macro hotkeys and bumps library revision
        updated = appState.macros[0]
        updated.keyboardShortcutScope = .app(bundleID: "com.apple.Notes", appName: "Notes")
        appState.updateMacro(updated)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 2)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineLibraryRev + 2)

        // Warm cache again at current revisions
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[0]).isEmpty)
        let missesBeforeNonHotkeyPref = appState.hotkeyConflictCache.missCount
        let hitsBeforeNonHotkeyPref = appState.hotkeyConflictCache.hitCount

        // Non-hotkey preference change must NOT rebuild any hotkey index or invalidate conflict cache
        appState.preferences.enableMouseWiggleAbort.toggle()
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 2)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.preferencesStore.globalHotkeyRevision, baselineGlobalRev)
        _ = appState.hotkeyConflicts(for: appState.macros[0])
        XCTAssertEqual(appState.hotkeyConflictCache.missCount, missesBeforeNonHotkeyPref)
        XCTAssertEqual(appState.hotkeyConflictCache.hitCount, hitsBeforeNonHotkeyPref + 1)

        // Global hotkey preference change must sync ONLY global action hotkeys and invalidate conflict cache
        appState.preferences.quickLauncherHotkey = Keystroke(key: .j, modifiers: [.control, .option, .command])
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 2)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds + 1)
        XCTAssertEqual(appState.preferencesStore.globalHotkeyRevision, baselineGlobalRev + 1)

        let conflictsAfterGlobalChange = appState.hotkeyConflicts(for: appState.macros[0])
        XCTAssertEqual(conflictsAfterGlobalChange, [.reservedGlobalAction(actionName: "Quick Launcher")])
        XCTAssertGreaterThan(appState.hotkeyConflictCache.missCount, missesAfterWarmup)
    }

    func testRunLogAppendDoesNotRebuildShortcutIndexesOrInvalidateConflictCache() async throws {
        let shortcut = Keystroke(key: .r, modifiers: [.control, .option, .command])
        let macro = Macro(name: "Logged Macro", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let appState = try await makeAppState(macros: [macro])

        // Warm conflict cache
        _ = appState.hotkeyConflicts(for: appState.macros[0])
        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount
        let baselineRevision = appState.libraryStore.shortcutRevision
        let baselineMisses = appState.hotkeyConflictCache.missCount
        let baselineHits = appState.hotkeyConflictCache.hitCount

        let log = MacroRunLog(durationSeconds: 0.12, succeeded: true, executedActionCount: 1)
        appState.runner.onRunLogAppended?(macro.id, log)

        XCTAssertEqual(appState.macros[0].runLogs.count, 1)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision)

        _ = appState.hotkeyConflicts(for: appState.macros[0])
        XCTAssertEqual(appState.hotkeyConflictCache.missCount, baselineMisses)
        XCTAssertEqual(appState.hotkeyConflictCache.hitCount, baselineHits + 1)
    }

    func testTriggeringHotkeyAfterActionEditExecutesUpdatedActionWithoutReindexing() async throws {
        let executor = RecordingMockExecutor()
        let runner = MacroRunner(executor: executor)
        let shortcut = Keystroke(key: .y, modifiers: [.control, .option, .command])
        let action = MacroAction(kind: .typedText(text: "Before Edit"))
        let macro = Macro(
            name: "Triggerable",
            actions: [action],
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global
        )

        let appState = try await makeAppState(macros: [macro], runner: runner)
        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount

        // Edit the action text — shortcut index must NOT rebuild
        var updatedAction = action
        updatedAction.kind = .typedText(text: "After Edit")
        appState.updateAction(updatedAction, in: macro.id)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)

        // Trigger the existing hotkey and verify the latest edited action executes
        let executedExpectation = expectation(description: "Updated macro action executed")
        executor.setOnExecute {
            executedExpectation.fulfill()
        }

        XCTAssertTrue(appState.shortcutRecognizer.handleKeystroke(shortcut))
        wait(for: [executedExpectation], timeout: 2.0)

        XCTAssertEqual(executor.executedActions.count, 1)
        XCTAssertEqual(executor.executedActions.first?.kind, .typedText(text: "After Edit"))
    }

    func testStructuralMutationsConditionallySyncShortcutBearingMacros() async throws {
        let shortcut = Keystroke(key: .t, modifiers: [.control, .option, .command])
        let withShortcut = Macro(name: "With Shortcut", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let plainA = Macro(name: "Plain A")
        let plainB = Macro(name: "Plain B")
        let appState = try await makeAppState(macros: [withShortcut, plainA, plainB])

        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount
        let baselineRevision = appState.libraryStore.shortcutRevision

        // Create, duplicate (clears shortcut), move non-shortcut, delete non-shortcut -> zero rebuilds
        let created = appState.createMacro(name: "Created")
        appState.duplicateMacro(withShortcut)
        _ = appState.moveMacro(id: plainA.id, offset: 1)
        appState.deleteMacro(created)

        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision)

        // Reordering a shortcut-bearing macro syncs macro hotkeys and bumps revision
        XCTAssertTrue(appState.moveMacro(id: withShortcut.id, offset: 1))
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 1)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision + 1)

        // Deleting a shortcut-bearing macro syncs macro hotkeys and bumps revision
        appState.deleteMacro(withShortcut)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineMacroRebuilds + 2)
        XCTAssertEqual(appState.shortcutRecognizer.globalActionIndexRebuildCount, baselineGlobalRebuilds)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision + 2)
    }

    func test500MacroLibraryTargetedEditsAndConflictCacheBenchmark() async throws {
        var library = makeLargeMacroLibrary(count: 500)
        // Make macro 0 have no shortcut for pure name-typing cache-hit test, and macro 1 have a shortcut
        // for action-editing + conflict-cache-hit test.
        library[0].keyboardShortcut = nil
        let appState = try await makeAppState(macros: library)

        let shortcutMacroID = appState.macros[1].id
        let shortcutActionID = appState.macros[1].actions[0].id
        let plainMacroID = appState.macros[0].id

        // Warm up conflict cache for the shortcut-bearing macro
        _ = appState.hotkeyConflicts(for: appState.macros[1])

        let baselineMacroRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineGlobalRebuilds = appState.shortcutRecognizer.globalActionIndexRebuildCount
        let baselineConflictMisses = appState.hotkeyConflictCache.missCount
        let baselineConflictHits = appState.hotkeyConflictCache.hitCount

        let iterations = 60

        let targetedStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<iterations {
            // Simulate typing in a macro name field
            var plain = appState.macros[0]
            plain.name = "Plain Macro Typing \(step)"
            appState.updateMacro(plain)

            // Simulate typing in an action text field on a shortcut-bearing macro
            var action = appState.macros[1].actions[0]
            action.kind = .typedText(text: "Action typing \(step)")
            appState.updateAction(action, in: shortcutMacroID)

            // Simulate MacroDetailView body checking hotkeyConflicts on every keystroke
            _ = appState.hotkeyConflicts(for: appState.macros[1])
        }
        let targetedElapsed = CFAbsoluteTimeGetCurrent() - targetedStart

        XCTAssertEqual(appState.macros[0].id, plainMacroID)
        XCTAssertEqual(appState.macros[1].actions[0].id, shortcutActionID)
        XCTAssertEqual(
            appState.shortcutRecognizer.macroIndexRebuildCount,
            baselineMacroRebuilds,
            "Macro name and action text edits must never rebuild the macro shortcut index"
        )
        XCTAssertEqual(
            appState.shortcutRecognizer.globalActionIndexRebuildCount,
            baselineGlobalRebuilds,
            "Macro name and action text edits must never rebuild the global action index"
        )
        XCTAssertEqual(
            appState.hotkeyConflictCache.missCount,
            baselineConflictMisses,
            "Conflict cache must not miss during non-shortcut name edits or action edits"
        )
        XCTAssertEqual(
            appState.hotkeyConflictCache.hitCount,
            baselineConflictHits + iterations,
            "Every MacroDetailView conflict lookup during action editing must hit the O(1) cache"
        )

        // Baseline simulating the previous O(N) per-keystroke work on the same 500-macro library:
        // two full [Macro] equality diffs + full shortcut index rebuild + O(N) signature array mapping.
        let baselineRecognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        var baselineMacros = appState.macros
        var sinkCount = 0

        let baselineStart = CFAbsoluteTimeGetCurrent()
        for step in 0..<iterations {
            let previous = baselineMacros
            var next = previous
            next[0].name = "Baseline Plain \(step)"
            if next != previous && previous != next {
                baselineMacros = next
                baselineRecognizer.macros = baselineMacros
            }

            let previousActionPass = baselineMacros
            var nextActionPass = previousActionPass
            nextActionPass[1].actions[0].kind = .typedText(text: "Baseline Action \(step)")
            if nextActionPass != previousActionPass && previousActionPass != nextActionPass {
                baselineMacros = nextActionPass
                baselineRecognizer.macros = baselineMacros
            }

            let signatureEntries = baselineMacros.map {
                ($0.id, $0.name, $0.keyboardShortcut, $0.keyboardShortcutScope)
            }
            sinkCount += signatureEntries.count
        }
        let baselineElapsed = CFAbsoluteTimeGetCurrent() - baselineStart

        XCTAssertGreaterThan(sinkCount, 0)
        XCTAssertLessThan(
            targetedElapsed,
            baselineElapsed,
            "Targeted O(1) edit + revision-keyed conflict cache path (\(targetedElapsed)s) must outperform "
                + "legacy O(N) double-diff + reindex + signature-map path (\(baselineElapsed)s)"
        )
    }

    func testCoalescedEditsPreserveDeletedMacroInHistory() async throws {
        let deletedMacro = Macro(name: "Delete Me", actions: [MacroAction(kind: .manualWait(seconds: 1.0))])
        let editedMacro = Macro(
            name: "Editor Target",
            actions: [MacroAction(kind: .executeAppleScript(script: ""))]
        )
        let appState = try await makeAppState(macros: [deletedMacro, editedMacro])

        appState.deleteMacro(deletedMacro)
        XCTAssertEqual(appState.macros.count, 1)
        XCTAssertEqual(appState.undoRedo.undoCount, 1)

        let scriptActionID = editedMacro.actions[0].id
        var scriptText = ""
        for idx in 1...120 {
            scriptText.append(idx % 2 == 0 ? "a" : "b")
            let updatedAction = MacroAction(id: scriptActionID, kind: .executeAppleScript(script: scriptText))
            appState.updateAction(
                updatedAction,
                in: editedMacro.id,
                coalescingKey: "action:\(scriptActionID.uuidString):appleScript"
            )
        }

        // Live library store reflects the full 120-char script while using only one coalesced undo entry.
        XCTAssertEqual(appState.macros[0].actions[0].kind, .executeAppleScript(script: scriptText))
        XCTAssertEqual(appState.undoRedo.undoCount, 2)

        appState.undo()
        XCTAssertEqual(appState.macros[0].actions[0].kind, .executeAppleScript(script: ""))
        XCTAssertEqual(appState.macros.count, 1)

        appState.undo()
        XCTAssertEqual(appState.macros.count, 2)
        XCTAssertTrue(appState.macros.contains(where: { $0.id == deletedMacro.id }))
    }

    func testDeleteMacroAndActionShowUndoToastAndRestore() async throws {
        let waitAction = MacroAction(kind: .manualWait(seconds: 1.0))
        let typedAction = MacroAction(kind: .typedText(text: "Hello"))
        let firstMacro = Macro(name: "Deploy Staging", actions: [typedAction, waitAction])
        let secondMacro = Macro(name: "Secondary", actions: [])
        let appState = try await makeAppState(macros: [firstMacro, secondMacro])
        appState.selectedMacroID = firstMacro.id

        // 1. Delete step -> interactive Undo toast with step summary
        appState.deleteAction(id: waitAction.id, from: firstMacro.id)
        XCTAssertEqual(appState.macros[0].actions.count, 1)
        XCTAssertEqual(appState.feedbackStore.statusMessage, "Deleted step \"Wait 1.0s\"")
        XCTAssertEqual(appState.feedbackStore.statusActionTitle, "Undo")
        let undoStepAction = try XCTUnwrap(appState.feedbackStore.statusAction)

        undoStepAction()
        XCTAssertEqual(appState.macros[0].actions.count, 2)
        XCTAssertTrue(appState.macros[0].actions.contains(where: { $0.id == waitAction.id }))
        XCTAssertNil(appState.feedbackStore.statusMessage)
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
        XCTAssertNil(appState.feedbackStore.statusAction)

        // 2. Delete macro -> interactive Undo toast restores macro, reselects it, and dismisses toast
        appState.deleteMacro(firstMacro)
        XCTAssertEqual(appState.macros.map(\.id), [secondMacro.id])
        XCTAssertEqual(appState.selectedMacroID, secondMacro.id)
        XCTAssertEqual(appState.feedbackStore.statusMessage, "Deleted macro \"Deploy Staging\"")
        XCTAssertEqual(appState.feedbackStore.statusActionTitle, "Undo")
        let undoMacroAction = try XCTUnwrap(appState.feedbackStore.statusAction)

        undoMacroAction()
        XCTAssertEqual(appState.macros.map(\.id), [firstMacro.id, secondMacro.id])
        XCTAssertEqual(appState.selectedMacroID, firstMacro.id)
        XCTAssertNil(appState.feedbackStore.statusMessage)
        XCTAssertNil(appState.feedbackStore.statusActionTitle)
    }

    func testRedoAfterMacroDeletionValidatesSelectedMacroID() async throws {
        let first = Macro(name: "First", actions: [])
        let second = Macro(name: "Second", actions: [])
        let appState = try await makeAppState(macros: [first, second])
        appState.selectedMacroID = first.id

        // Delete first -> Undo restores first and selects it -> Redo deletes first again.
        appState.deleteMacro(first)
        XCTAssertEqual(appState.selectedMacroID, second.id)

        appState.feedbackStore.statusAction?()
        XCTAssertEqual(appState.selectedMacroID, first.id)

        appState.redo()
        XCTAssertEqual(appState.macros.map(\.id), [second.id])
        XCTAssertEqual(appState.selectedMacroID, second.id)

        // Deleting the final remaining macro, undoing, then redoing leaves selectedMacroID as nil.
        appState.deleteMacro(second)
        XCTAssertTrue(appState.macros.isEmpty)
        XCTAssertNil(appState.selectedMacroID)

        appState.undo()
        XCTAssertEqual(appState.macros.map(\.id), [second.id])
        XCTAssertEqual(appState.selectedMacroID, second.id)

        appState.redo()
        XCTAssertTrue(appState.macros.isEmpty)
        XCTAssertNil(appState.selectedMacroID)
    }

    func testAppDelegateRoutesUndoRedoToEditableTextView() throws {
        let delegate = AppDelegate()
        delegate.appState.libraryStore.isPersistenceBlocked = true
        delegate.appState.persistenceWriter.cancelPendingSave()
        delegate.appState.undoRedo.clear()
        let original = Macro(name: "Original", actions: [])
        delegate.appState.macros = [original]
        delegate.appState.selectedMacroID = original.id

        var renamed = original
        renamed.name = "Renamed"
        delegate.appState.updateMacro(renamed)
        XCTAssertEqual(delegate.appState.macros[0].name, "Renamed")
        XCTAssertTrue(delegate.appState.canUndo)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        textView.isEditable = true
        textView.allowsUndo = true
        window.contentView = textView
        window.makeFirstResponder(textView)

        let textUndoManager = try XCTUnwrap(textView.undoManager)
        textUndoManager.groupsByEvent = false

        var localTextUndoCount = 0
        var localTextRedoCount = 0
        textUndoManager.beginUndoGrouping()
        textUndoManager.registerUndo(withTarget: textView) { tv in
            localTextUndoCount += 1
            tv.undoManager?.registerUndo(withTarget: tv) { _ in
                localTextRedoCount += 1
            }
        }
        textUndoManager.endUndoGrouping()

        // First Undo hits the focused text view's local UndoManager without triggering AppState.undo().
        delegate.performUndo(firstResponder: textView)
        XCTAssertEqual(localTextUndoCount, 1)
        XCTAssertEqual(delegate.appState.macros[0].name, "Renamed")

        // Redo hits the focused text view's local UndoManager without triggering AppState.redo().
        delegate.performRedo(firstResponder: textView)
        XCTAssertEqual(localTextRedoCount, 1)
        XCTAssertEqual(delegate.appState.macros[0].name, "Renamed")

        // Once local text undo history is exhausted, Undo falls back to AppState.undo().
        textUndoManager.removeAllActions()
        delegate.performUndo(firstResponder: textView)
        XCTAssertEqual(delegate.appState.macros[0].name, "Original")
    }

    func testToggleMacroEnabledSyncsHotkeysInvalidatesConflictCacheAndSupportsUndo() async throws {
        let sharedShortcut = Keystroke(key: .k, modifiers: [.control, .option, .command])
        let macroA = Macro(
            name: "Macro A",
            actions: [MacroAction(kind: .typedText(text: "A"))],
            keyboardShortcut: sharedShortcut,
            keyboardShortcutScope: .global
        )
        let macroB = Macro(
            name: "Macro B",
            actions: [MacroAction(kind: .typedText(text: "B"))],
            keyboardShortcut: sharedShortcut,
            keyboardShortcutScope: .global
        )
        let plainMacro = Macro(
            name: "No Hotkey",
            actions: [MacroAction(kind: .typedText(text: "Plain"))]
        )

        let appState = try await makeAppState(macros: [macroA, macroB, plainMacro])
        let baselineRebuilds = appState.shortcutRecognizer.macroIndexRebuildCount
        let baselineRevision = appState.libraryStore.shortcutRevision

        // Both enabled shortcut macros initially report a duplicate conflict
        XCTAssertEqual(
            appState.hotkeyConflicts(for: appState.macros[0]),
            [.duplicateMacro(macroName: "Macro B", scopeName: "Everywhere")]
        )
        XCTAssertEqual(
            appState.hotkeyConflicts(for: appState.macros[1]),
            [.duplicateMacro(macroName: "Macro A", scopeName: "Everywhere")]
        )

        // Disabling Macro A syncs hotkeys, bumps shortcutRevision, preserves its shortcut, and clears conflicts
        appState.toggleMacroEnabled(id: macroA.id)
        XCTAssertFalse(appState.macros[0].isEnabled)
        XCTAssertEqual(appState.macros[0].keyboardShortcut, sharedShortcut)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineRebuilds + 1)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision + 1)
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[0]).isEmpty)
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[1]).isEmpty)

        // Re-enabling Macro A immediately recomputes conflicts for both macros
        appState.toggleMacroEnabled(id: macroA.id)
        XCTAssertTrue(appState.macros[0].isEnabled)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, baselineRebuilds + 2)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, baselineRevision + 2)
        XCTAssertEqual(
            appState.hotkeyConflicts(for: appState.macros[0]),
            [.duplicateMacro(macroName: "Macro B", scopeName: "Everywhere")]
        )
        XCTAssertEqual(
            appState.hotkeyConflicts(for: appState.macros[1]),
            [.duplicateMacro(macroName: "Macro A", scopeName: "Everywhere")]
        )

        // Undo restores disabled state and clears conflicts; Redo restores enabled state and conflicts
        appState.undo()
        XCTAssertFalse(appState.macros[0].isEnabled)
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[0]).isEmpty)
        XCTAssertTrue(appState.hotkeyConflicts(for: appState.macros[1]).isEmpty)

        appState.redo()
        XCTAssertTrue(appState.macros[0].isEnabled)
        XCTAssertEqual(
            appState.hotkeyConflicts(for: appState.macros[1]),
            [.duplicateMacro(macroName: "Macro A", scopeName: "Everywhere")]
        )

        // Toggling a macro without a shortcut does not rebuild the hotkey index or bump shortcutRevision
        let rebuildsBeforePlain = appState.shortcutRecognizer.macroIndexRebuildCount
        let revisionBeforePlain = appState.libraryStore.shortcutRevision
        appState.toggleMacroEnabled(id: plainMacro.id)
        XCTAssertFalse(appState.macros[2].isEnabled)
        XCTAssertEqual(appState.shortcutRecognizer.macroIndexRebuildCount, rebuildsBeforePlain)
        XCTAssertEqual(appState.libraryStore.shortcutRevision, revisionBeforePlain)
    }

    func testHandleIncomingURLBlocksDisabledMacroWithToast() async throws {
        let secret = "test-url-secret-1234"
        let secretStore = InMemoryURLTriggerSecretStore(secret: secret)
        let executor = RecordingMockExecutor()
        let runner = MacroRunner(executor: executor)
        let disabledMacro = Macro(
            name: "Paused URL Macro",
            actions: [MacroAction(kind: .typedText(text: "should-not-run"))],
            allowURLTrigger: true,
            isEnabled: false
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-url-disabled-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        try persistence.save([disabledMacro])
        let suiteName = "app.keyloo.tests.url-disabled.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            urlTriggerSecretStore: secretStore,
            runner: runner
        )
        await appState.waitForInitialLoad()
        _ = await appState.setEnableURLTriggers(true)
        appState.preferences.confirmURLTriggers = false
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let triggerURL = MacroURLParser.makeRunURL(for: disabledMacro, token: secret)
        appState.handleIncomingURL(triggerURL)
        await appState.waitForPendingURLTriggers()

        XCTAssertEqual(appState.statusMessage, "Macro \"Paused URL Macro\" is disabled")
        XCTAssertTrue(executor.executedActions.isEmpty)
    }
}

private final class InMemoryURLTriggerSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secret: String?

    init(secret: String?) {
        self.secret = secret
    }

    func loadSecret() throws -> String? {
        lock.withLock { secret }
    }

    func saveSecret(_ secret: String) throws {
        lock.withLock { self.secret = secret }
    }
}
