import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

final class HotkeyAndScopeTests: XCTestCase {
    func testScopePrecedenceWebsiteOverAppOverGlobal() {
        let shortcut = Keystroke(key: .j, modifiers: [.control, .option])
        let global = Macro(name: "Global", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let chrome = Macro(
            name: "Chrome", keyboardShortcut: shortcut,
            keyboardShortcutScope: .app(bundleID: "com.google.Chrome", appName: "Chrome"))
        let github = Macro(
            name: "GitHub", keyboardShortcut: shortcut, keyboardShortcutScope: .website(host: "www.github.com"))

        let macros = [global, chrome, github]

        let onGitHub = HotkeyValidator.resolveMacro(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: "gist.github.com"
        )
        XCTAssertEqual(onGitHub?.name, "GitHub")

        let onOtherSite = HotkeyValidator.resolveMacro(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: "example.com"
        )
        XCTAssertEqual(onOtherSite?.name, "Chrome")

        let inNotes = HotkeyValidator.resolveMacro(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.apple.Notes",
            activeWebsiteHost: nil
        )
        XCTAssertEqual(inNotes?.name, "Global")
    }

    func testConflictDetectionRules() {
        let existing = Macro(
            name: "Insert Date",
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .global
        )
        let reserved = [(name: "Quick Launcher", keystroke: Keystroke(key: .space, modifiers: [.option, .command]))]

        // Same scope duplicate
        let dup = HotkeyValidator.validate(
            Keystroke(key: .d, modifiers: [.control, .option, .command]),
            scope: .global,
            forMacroID: nil,
            against: [existing],
            globalActions: reserved
        )
        XCTAssertTrue(dup.contains(.duplicateMacro(macroName: "Insert Date", scopeName: "Everywhere")))

        // Different app scope is allowed
        let diffScope = HotkeyValidator.validate(
            Keystroke(key: .d, modifiers: [.control, .option, .command]),
            scope: .app(bundleID: "com.apple.Notes", appName: "Notes"),
            forMacroID: nil,
            against: [existing],
            globalActions: reserved
        )
        XCTAssertTrue(diffScope.isEmpty)

        // No-modifier warning
        let plain = HotkeyValidator.validate(
            Keystroke(key: .a, modifiers: []),
            scope: .global,
            forMacroID: nil,
            against: [],
            globalActions: reserved
        )
        XCTAssertEqual(plain, [.missingModifiers(character: "a")])

        // Reserved global action collision
        let res = HotkeyValidator.validate(
            Keystroke(key: .space, modifiers: [.option, .command]),
            scope: .global,
            forMacroID: nil,
            against: [],
            globalActions: reserved
        )
        XCTAssertEqual(res, [.reservedGlobalAction(actionName: "Quick Launcher")])
    }

    func testDisplayStringFormatting() {
        let ks = Keystroke(key: .r, modifiers: [.command, .shift, .option, .control])
        XCTAssertEqual(ks.displayString, "⌃⌥⇧⌘R")
    }

    func testHotkeyCaptureActionTabEscapeDeleteAndModifiedShortcuts() {
        // Unmodified Tab and Shift+Tab must exit capture and pass through to AppKit
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: []),
            .cancelAndPassThrough
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.shift]),
            .cancelAndPassThrough
        )

        // Tab combined with a non-shift modifier remains recordable
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.control]),
            .record(Keystroke(key: .tab, modifiers: [.control]))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.option]),
            .record(Keystroke(key: .tab, modifiers: [.option]))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.command]),
            .record(Keystroke(key: .tab, modifiers: [.command]))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [.control, .shift]),
            .record(Keystroke(key: .tab, modifiers: [.control, .shift]))
        )

        // Unmodified Escape cancels; modified Escape is recordable
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.escape.virtualKeyCode, modifiers: []),
            .cancel
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.escape.virtualKeyCode, modifiers: [.command]),
            .record(Keystroke(key: .escape, modifiers: [.command]))
        )

        // Unmodified Delete clears when allowsClear is true; modified Delete is recordable
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.delete.virtualKeyCode, modifiers: []),
            .clear
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.delete.virtualKeyCode, modifiers: [.command]),
            .record(Keystroke(key: .delete, modifiers: [.command]))
        )

        // When allowsClear is false (e.g. Press Key action step), unmodified Delete records Delete
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.delete.virtualKeyCode, modifiers: [], allowsClear: false),
            .record(Keystroke(key: .delete, modifiers: []))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.escape.virtualKeyCode, modifiers: [], allowsClear: false),
            .cancel
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.tab.virtualKeyCode, modifiers: [], allowsClear: false),
            .cancelAndPassThrough
        )

        // Standard modified shortcuts record as expected
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.k.virtualKeyCode, modifiers: [.command, .shift]),
            .record(Keystroke(key: .k, modifiers: [.command, .shift]))
        )
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: KeyCode.space.virtualKeyCode, modifiers: [.option, .command]),
            .record(Keystroke(key: .space, modifiers: [.option, .command]))
        )

        // Unrecognized virtual key codes are ignored
        XCTAssertEqual(
            HotkeyCaptureAction.evaluate(keyCode: 0xFFFF, modifiers: [.command]),
            .ignore
        )
    }

    func testNormalizedKeystrokeMatchesWithFunctionModifierSet() {
        let withoutFn = Keystroke(key: .f5, modifiers: [.command, .option])
        let withFn = Keystroke(key: .f5, modifiers: [.command, .option, .function])
        let differentMods = Keystroke(key: .f5, modifiers: [.command])

        XCTAssertEqual(withoutFn.normalized, withFn.normalized)
        XCTAssertEqual(withoutFn.normalized.hashValue, withFn.normalized.hashValue)
        XCTAssertNotEqual(withoutFn.normalized, differentMods.normalized)

        let macro = Macro(name: "Refresh", keyboardShortcut: withoutFn, keyboardShortcutScope: .global)
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        recognizer.macros = [macro]

        var triggered: Macro?
        recognizer.onMacroTriggered = { triggered = $0 }

        XCTAssertTrue(recognizer.handleKeystroke(withFn))
        XCTAssertEqual(triggered?.id, macro.id)
    }

    func testPreNormalizedWebsiteHostMatchingAndSubdomains() {
        let scope = ShortcutScope.website(host: "https://www.GitHub.com/orgs/keyloo")
        let preNormalizedTarget = ShortcutScope.normalizeHost("https://www.GitHub.com/orgs/keyloo")
        XCTAssertEqual(preNormalizedTarget, "github.com")

        // Exact normalized host
        XCTAssertTrue(
            scope.matchesContext(
                activeAppBundleID: "com.google.Chrome",
                activeWebsiteHost: "github.com",
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: preNormalizedTarget
            )
        )

        // Subdomain match
        XCTAssertTrue(
            scope.matchesContext(
                activeAppBundleID: "com.google.Chrome",
                activeWebsiteHost: "api.gist.github.com",
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: preNormalizedTarget
            )
        )

        // Partial label suffix must NOT match
        XCTAssertFalse(
            scope.matchesContext(
                activeAppBundleID: "com.google.Chrome",
                activeWebsiteHost: "notgithub.com",
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: preNormalizedTarget
            )
        )

        // Empty active host must NOT match
        XCTAssertFalse(
            scope.matchesContext(
                activeAppBundleID: "com.google.Chrome",
                activeWebsiteHost: "",
                isActiveWebsiteHostNormalized: true,
                normalizedTargetHost: preNormalizedTarget
            )
        )
    }

    func testTieBreakingAndInPlaceMacroMutationKeepIndexInSync() {
        let shortcut = Keystroke(key: .m, modifiers: [.control, .option])
        let firstGlobal = Macro(name: "First Global", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let secondGlobal = Macro(name: "Second Global", keyboardShortcut: shortcut, keyboardShortcutScope: .global)

        // HotkeyValidator preserves first-match insertion order on specificity ties
        let resolved = HotkeyValidator.resolveMacro(
            for: shortcut,
            in: [firstGlobal, secondGlobal],
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(resolved?.id, firstGlobal.id)

        // GlobalShortcutRecognizer preserves identical tie-breaking and updates on in-place mutation
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { "com.apple.Notes" })
        var triggeredName: String?
        recognizer.onMacroTriggered = { triggeredName = $0.name }

        recognizer.macros.append(firstGlobal)
        recognizer.macros.append(secondGlobal)
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(triggeredName, "First Global")

        // Mutate in place to higher-specificity app macro
        let appMacro = Macro(
            name: "Notes Override",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        recognizer.macros.append(appMacro)
        triggeredName = nil
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(triggeredName, "Notes Override")

        // Remove all in place -> index must clear and not serve stale shortcuts
        recognizer.macros.removeAll()
        triggeredName = nil
        XCTAssertFalse(recognizer.handleKeystroke(shortcut))
        XCTAssertNil(triggeredName)
    }

    func testZeroMatchAndGlobalOnlyBucketsSkipWorkspaceQueries() {
        var workspaceQueryCount = 0
        let cache = ActiveBrowserHostCache { _ in "gist.github.com" }
        cache.updateActiveApplication(bundleID: "com.google.Chrome", refreshIfBrowser: false)
        let seedExp = expectation(description: "Seed browser host cache")
        cache.requestRefresh(for: "com.google.Chrome") { _ in seedExp.fulfill() }
        wait(for: [seedExp], timeout: 2.0)

        let globalShortcut = Keystroke(key: .g, modifiers: [.control, .option])
        let appShortcut = Keystroke(key: .a, modifiers: [.control, .option])
        let webShortcut = Keystroke(key: .w, modifiers: [.control, .option])
        let unmatchedShortcut = Keystroke(key: .z, modifiers: [])

        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: cache,
            activeAppBundleIDProvider: {
                workspaceQueryCount += 1
                return "com.google.Chrome"
            }
        )
        recognizer.macros = [
            Macro(name: "Global", keyboardShortcut: globalShortcut, keyboardShortcutScope: .global),
            Macro(
                name: "Chrome", keyboardShortcut: appShortcut,
                keyboardShortcutScope: .app(bundleID: "com.google.Chrome", appName: "Chrome")),
            Macro(name: "GitHub", keyboardShortcut: webShortcut, keyboardShortcutScope: .website(host: "github.com"))
        ]

        var lastTriggered: String?
        recognizer.onMacroTriggered = { lastTriggered = $0.name }

        // Non-matching keystroke returns false immediately without querying workspace
        XCTAssertFalse(recognizer.handleKeystroke(unmatchedShortcut))
        XCTAssertNil(lastTriggered)
        XCTAssertEqual(workspaceQueryCount, 0)

        // Global-only bucket does not need workspace query either
        XCTAssertTrue(recognizer.handleKeystroke(globalShortcut))
        XCTAssertEqual(lastTriggered, "Global")
        XCTAssertEqual(workspaceQueryCount, 0)

        // App-scoped bucket queries workspace once
        lastTriggered = nil
        XCTAssertTrue(recognizer.handleKeystroke(appShortcut))
        XCTAssertEqual(lastTriggered, "Chrome")
        XCTAssertEqual(workspaceQueryCount, 1)

        // Website-scoped bucket queries workspace once and matches subdomain
        lastTriggered = nil
        XCTAssertTrue(recognizer.handleKeystroke(webShortcut))
        XCTAssertEqual(lastTriggered, "GitHub")
        XCTAssertEqual(workspaceQueryCount, 2)
    }

    func testGlobalActionPrecedenceEscapeAbortCyborgEnterAndSuppression() {
        let sharedShortcut = Keystroke(key: .space, modifiers: [.option, .command])
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })

        var globalActionFired = false
        var macroFired = false
        var escapeAbortFired = false
        var cyborgEnterFired = false

        recognizer.globalActions = [
            RegisteredGlobalAction(id: "launcher", name: "Quick Launcher", keystroke: sharedShortcut) {
                globalActionFired = true
            }
        ]
        recognizer.macros = [
            Macro(name: "Shadowed Macro", keyboardShortcut: sharedShortcut, keyboardShortcutScope: .global)
        ]
        recognizer.onMacroTriggered = { _ in macroFired = true }
        recognizer.onDoubleEscapeAbort = { escapeAbortFired = true }
        recognizer.onCyborgEnterPressed = { cyborgEnterFired = true }

        // Global action takes precedence over macro with the same keystroke
        XCTAssertTrue(recognizer.handleKeystroke(sharedShortcut))
        XCTAssertTrue(globalActionFired)
        XCTAssertFalse(macroFired)

        // suppressMacroTriggers blocks both global actions and macros
        globalActionFired = false
        recognizer.suppressMacroTriggers = true
        XCTAssertFalse(recognizer.handleKeystroke(sharedShortcut))
        XCTAssertFalse(globalActionFired)
        recognizer.suppressMacroTriggers = false

        // Double-tap Escape aborts without swallowing the keystroke
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 10.0))
        XCTAssertFalse(escapeAbortFired)
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 10.2))
        XCTAssertTrue(escapeAbortFired)

        // Cyborg Wait Enter continuation consumes Return
        recognizer.isWaitingForCyborgEnter = true
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertTrue(cyborgEnterFired)
    }

    func testCyborgWaitIgnoresPlainReturnWhenDisabledAndTriggersDedicatedShortcut() {
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        var cyborgContinueCount = 0
        recognizer.onCyborgEnterPressed = { cyborgContinueCount += 1 }

        // When not waiting for Cyborg Wait, neither plain Return nor dedicated shortcut fires
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return, modifiers: [.control, .option])))
        XCTAssertEqual(cyborgContinueCount, 0)

        // When Cyborg Wait is active with cyborgContinueOnEnter == false:
        // plain Return and Keypad Enter must pass through to the target app
        recognizer.isWaitingForCyborg = true
        recognizer.isWaitingForCyborgEnter = false
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .keypadEnter)))
        XCTAssertEqual(cyborgContinueCount, 0)

        // Default dedicated shortcut (⌃⌥Return) triggers continuation and consumes keystroke
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .return, modifiers: [.control, .option])))
        XCTAssertEqual(cyborgContinueCount, 1)

        // Keypad Enter with matching modifiers also triggers when configured key is .return
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .keypadEnter, modifiers: [.control, .option])))
        XCTAssertEqual(cyborgContinueCount, 2)

        // Custom configured Continue shortcut works and old default no longer triggers
        let customShortcut = Keystroke(key: .space, modifiers: [.control, .option, .shift])
        recognizer.cyborgContinueHotkey = customShortcut
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return, modifiers: [.control, .option])))
        XCTAssertEqual(cyborgContinueCount, 2)
        XCTAssertTrue(recognizer.handleKeystroke(customShortcut))
        XCTAssertEqual(cyborgContinueCount, 3)

        // HotkeyValidator flags conflicts against Continue Cyborg Wait reserved global action
        let reserved = [(name: "Continue Cyborg Wait", keystroke: customShortcut)]
        let conflicts = HotkeyValidator.validate(
            customShortcut,
            scope: .global,
            forMacroID: nil,
            against: [],
            globalActions: reserved
        )
        XCTAssertEqual(conflicts, [.reservedGlobalAction(actionName: "Continue Cyborg Wait")])
    }

    func testNonMatchingKeystrokeDispatchLatencyAcross500Macros() {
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
        let keys = KeyCode.allCases.filter { $0 != .a && $0 != .escape && $0 != .return && $0 != .keypadEnter }

        var generatedMacros: [Macro] = []
        generatedMacros.reserveCapacity(500)
        for index in 0..<500 {
            let key = keys[index % keys.count]
            let mods = modifierCombos[(index / keys.count) % modifierCombos.count]
            let scope: ShortcutScope
            switch index % 3 {
            case 0:
                scope = .website(host: "https://www.site\(index).example.com/path")
            case 1:
                scope = .app(bundleID: "com.example.app\(index)", appName: "App \(index)")
            default:
                scope = .global
            }
            generatedMacros.append(
                Macro(
                    name: "Macro \(index)",
                    keyboardShortcut: Keystroke(key: key, modifiers: mods),
                    keyboardShortcutScope: scope
                )
            )
        }

        var workspaceQueries = 0
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: {
            workspaceQueries += 1
            return "com.google.Chrome"
        })
        recognizer.macros = generatedMacros

        let nonMatching = Keystroke(key: .a, modifiers: [])
        let iterations = 1_000

        // Warm up
        _ = recognizer.handleKeystroke(nonMatching)

        let indexedStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<iterations {
            XCTAssertFalse(recognizer.handleKeystroke(nonMatching))
        }
        let indexedElapsed = CFAbsoluteTimeGetCurrent() - indexedStart

        XCTAssertEqual(
            workspaceQueries,
            0,
            "Non-matching keystrokes must never query frontmostApplication"
        )

        // Compare against linear scan baseline across the same 500 macros
        let linearStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<iterations {
            XCTAssertNil(
                HotkeyValidator.resolveMacro(
                    for: nonMatching,
                    in: generatedMacros,
                    activeAppBundleID: "com.google.Chrome",
                    activeWebsiteHost: "example.com"
                )
            )
        }
        let linearElapsed = CFAbsoluteTimeGetCurrent() - linearStart

        // Constant-time indexed dispatch should average well under 50 microseconds per keystroke
        // and outperform the 500-macro linear scan.
        let avgMicroseconds = (indexedElapsed / Double(iterations)) * 1_000_000
        XCTAssertLessThan(
            avgMicroseconds,
            50.0,
            "Expected indexed non-matching dispatch under 50 µs/keystroke, got \(avgMicroseconds) µs "
                + "(linear: \((linearElapsed / Double(iterations)) * 1_000_000) µs)"
        )
        XCTAssertLessThan(
            indexedElapsed,
            linearElapsed,
            "Expected O(1) indexed dispatch (\(indexedElapsed)s) to beat 500-macro linear scan (\(linearElapsed)s)"
        )
    }

    func testDoubleEscapeConsumesSecondPressOnlyWhenAbortableModeIsActive() {
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        var abortCount = 0
        var isAbortable = false

        recognizer.onDoubleEscapeAbort = { abortCount += 1 }
        recognizer.shouldConsumeDoubleEscapeAbort = { isAbortable }

        // When idle (not abortable), both Escape presses pass through
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 1.0))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 1.2))
        XCTAssertEqual(abortCount, 1)

        // When abortable mode is active, first Escape passes through, second Escape is consumed
        isAbortable = true
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 5.0))
        XCTAssertEqual(abortCount, 1)
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .escape), now: 5.2))
        XCTAssertEqual(abortCount, 2)

        // Outside the 0.45s window, second Escape resets timer and is not consumed
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 10.0))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .escape), now: 10.6))
        XCTAssertEqual(abortCount, 2)
    }

    func testConcurrentGlobalShortcutRecognizerUpdatesAndLookups() {
        let shortcutA = Keystroke(key: .k, modifiers: [.command, .option])
        let shortcutB = Keystroke(key: .l, modifiers: [.command, .option])
        let recognizer = GlobalShortcutRecognizer()
        recognizer.updateCachedFrontmostBundleID("com.apple.Notes")

        let macroA = Macro(name: "A", keyboardShortcut: shortcutA, keyboardShortcutScope: .global)
        let macroB = Macro(
            name: "B",
            keyboardShortcut: shortcutB,
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        recognizer.macros = [macroA, macroB]

        let group = DispatchGroup()
        let writerQueue = DispatchQueue(label: "test.shortcut.writer", attributes: .concurrent)
        let readerQueue = DispatchQueue(label: "test.shortcut.reader", attributes: .concurrent)

        for iteration in 0..<200 {
            group.enter()
            writerQueue.async {
                if iteration % 2 == 0 {
                    recognizer.macros = [macroA, macroB]
                    recognizer.suppressMacroTriggers = false
                    recognizer.updateCachedFrontmostBundleID("com.apple.Notes")
                } else {
                    recognizer.macros = [macroA]
                    recognizer.suppressMacroTriggers = true
                    recognizer.updateCachedFrontmostBundleID("com.apple.Safari")
                }
                group.leave()
            }

            group.enter()
            readerQueue.async {
                _ = recognizer.handleKeystroke(shortcutA, now: Double(iteration))
                _ = recognizer.handleKeystroke(shortcutB, now: Double(iteration) + 0.01)
                _ = recognizer.handleKeystroke(Keystroke(key: .a), now: Double(iteration) + 0.02)
                group.leave()
            }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 5.0), .success)
    }

    func testResolveMacrosReturnsAllTiedHighestSpecificityMatchesInInsertionOrder() {
        let shortcut = Keystroke(key: .k, modifiers: [.control, .option])
        let global1 = Macro(name: "Global One", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let global2 = Macro(name: "Global Two", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let chromeScope = ShortcutScope.app(bundleID: "com.google.Chrome", appName: "Chrome")
        let chrome1 = Macro(name: "Chrome Bold", keyboardShortcut: shortcut, keyboardShortcutScope: chromeScope)
        let chrome2 = Macro(name: "Chrome Italic", keyboardShortcut: shortcut, keyboardShortcutScope: chromeScope)
        let githubOnly = Macro(
            name: "GitHub Only", keyboardShortcut: shortcut, keyboardShortcutScope: .website(host: "github.com"))

        let macros = [global1, global2, chrome1, chrome2, githubOnly]

        // Single website macro wins over tied app & global macros
        let onGitHub = HotkeyValidator.resolveMacros(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: "gist.github.com"
        )
        XCTAssertEqual(onGitHub.map(\.id), [githubOnly.id])

        // Two tied app macros win over tied global macros, preserving insertion order
        let onOtherSite = HotkeyValidator.resolveMacros(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: "example.com"
        )
        XCTAssertEqual(onOtherSite.map(\.id), [chrome1.id, chrome2.id])

        // Two tied global macros returned in insertion order when no app/website scope matches
        let inNotes = HotkeyValidator.resolveMacros(
            for: shortcut,
            in: macros,
            activeAppBundleID: "com.apple.Notes",
            activeWebsiteHost: nil
        )
        XCTAssertEqual(inNotes.map(\.id), [global1.id, global2.id])
    }

    func testGlobalShortcutRecognizerFiresConflictCallbackOnlyOnTies() {
        let shortcut = Keystroke(key: .f, modifiers: [.control, .option])
        let global1 = Macro(name: "Format Bold", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let global2 = Macro(name: "Format Italic", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let notesSingle = Macro(
            name: "Notes Format",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )

        var activeBundleID: String? = "com.apple.Safari"
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { activeBundleID })
        recognizer.macros = [global1, global2, notesSingle]

        var singleTriggered: [UUID] = []
        var conflictTriggered: [[UUID]] = []
        recognizer.onMacroTriggered = { singleTriggered.append($0.id) }
        recognizer.onMacroConflictTriggered = { conflictTriggered.append($0.map(\.id)) }

        // In Safari: two global macros tie -> fires onMacroConflictTriggered, NOT onMacroTriggered
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertTrue(singleTriggered.isEmpty)
        XCTAssertEqual(conflictTriggered, [[global1.id, global2.id]])

        // In Notes: single higher-specificity app macro wins -> fires onMacroTriggered immediately
        activeBundleID = "com.apple.Notes"
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(singleTriggered, [notesSingle.id])
        XCTAssertEqual(conflictTriggered.count, 1)
    }

    func testConflictPaletteTriggerKeyAllocatorDeterministicAndUnique() {
        // Word-initial distinguishing letters
        let formattingMacros = [
            Macro(name: "Format Bold"),
            Macro(name: "Format Italic"),
            Macro(name: "Format Code")
        ]
        let formattingEntries = ConflictPaletteAllocator.assignTriggerKeys(to: formattingMacros)
        XCTAssertEqual(formattingEntries.map(\.triggerKey), ["F", "I", "C"])
        XCTAssertEqual(formattingEntries.map(\.highlightedCharacterOffset), [0, 7, 7])

        // Secondary letter fallback when word initials collide
        let prefixMacros = [
            Macro(name: "Alpha"),
            Macro(name: "Alps"),
            Macro(name: "Alt")
        ]
        let prefixEntries = ConflictPaletteAllocator.assignTriggerKeys(to: prefixMacros)
        XCTAssertEqual(prefixEntries.map(\.triggerKey), ["A", "L", "T"])
        XCTAssertEqual(prefixEntries.map(\.highlightedCharacterOffset), [0, 1, 2])

        // Numeric 1..9 fallback when letters are exhausted or absent
        let fallbackMacros = [
            Macro(name: "A"),
            Macro(name: "a"),
            Macro(name: "---"),
            Macro(name: "")
        ]
        let fallbackEntries = ConflictPaletteAllocator.assignTriggerKeys(to: fallbackMacros)
        XCTAssertEqual(fallbackEntries.map(\.triggerKey), ["A", "1", "2", "3"])
        XCTAssertEqual(fallbackEntries.map(\.highlightedCharacterOffset), [0, nil, nil, nil])

        // Case-insensitive letter match and positional 1..9 digit fallback
        XCTAssertEqual(
            ConflictPaletteAllocator.entry(matchingCharacter: "i", in: formattingEntries)?.id,
            formattingMacros[1].id
        )
        XCTAssertEqual(
            ConflictPaletteAllocator.entry(matchingCharacter: "3", in: formattingEntries)?.id,
            formattingMacros[2].id
        )
        // Explicit numeric trigger key takes precedence over positional index
        XCTAssertEqual(
            ConflictPaletteAllocator.entry(matchingCharacter: "1", in: fallbackEntries)?.id,
            fallbackMacros[1].id
        )

        // Exhausting all 26 letters + 9 digits assigns nil for 36th+ entries without crashing
        let manyMacros = (0..<37).map { Macro(name: "X\($0)") }
        let manyEntries = ConflictPaletteAllocator.assignTriggerKeys(to: manyMacros)
        let assignedKeys = manyEntries.compactMap(\.triggerKey)
        XCTAssertEqual(Set(assignedKeys).count, assignedKeys.count)
        XCTAssertEqual(assignedKeys.count, 10)  // "X" + "1"..."9"
        XCTAssertNil(manyEntries[10].triggerKey)
    }

    func testValidateGlobalActionDetectsDuplicateGlobalActionsShadowedMacrosAndMissingModifiers() {
        let shared = Keystroke(key: .space, modifiers: [.option, .command])
        let appScopedMacro = Macro(
            name: "Chrome Search",
            keyboardShortcut: shared,
            keyboardShortcutScope: .app(bundleID: "com.google.Chrome", appName: "Chrome")
        )
        let websiteScopedMacro = Macro(
            name: "GitHub Action",
            keyboardShortcut: shared,
            keyboardShortcutScope: .website(host: "github.com")
        )
        let globalActions: [(name: String, keystroke: Keystroke)] = [
            ("Quick Launcher", shared),
            ("Quick Record", shared),
            ("Run Last Recorded", Keystroke(key: .l, modifiers: [.control, .option, .command])),
            ("Repeat Last Recorded", Keystroke(key: .p, modifiers: [.control, .option, .command]))
        ]

        let conflicts = HotkeyValidator.validateGlobalAction(
            shared,
            actionName: "Quick Launcher",
            against: [appScopedMacro, websiteScopedMacro],
            globalActions: globalActions
        )

        // Excludes self ("Quick Launcher"), flags duplicate global action AND shadowed app/website macros
        XCTAssertFalse(conflicts.contains(.reservedGlobalAction(actionName: "Quick Launcher")))
        XCTAssertTrue(conflicts.contains(.reservedGlobalAction(actionName: "Quick Record")))
        XCTAssertTrue(conflicts.contains(.duplicateMacro(macroName: "Chrome Search", scopeName: "Chrome")))
        XCTAssertTrue(conflicts.contains(.duplicateMacro(macroName: "GitHub Action", scopeName: "github.com")))

        // Plain unmodified key triggers missing-modifier warning
        let plainConflicts = HotkeyValidator.validateGlobalAction(
            Keystroke(key: .k, modifiers: []),
            actionName: "Quick Launcher",
            against: [],
            globalActions: globalActions
        )
        XCTAssertEqual(plainConflicts, [.missingModifiers(character: "k")])
    }

    @MainActor
    func testAppStateConflictPaletteSuppressesTriggersAndRestoresOnDismiss() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-conflict-palette-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)

        let shared = Keystroke(key: .b, modifiers: [.control, .option])
        let macroA = Macro(name: "Bold", keyboardShortcut: shared, keyboardShortcutScope: .global)
        let macroB = Macro(name: "Bullet", keyboardShortcut: shared, keyboardShortcutScope: .global)
        try persistence.save([macroA, macroB])

        let suiteName = "app.keyloo.conflict.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        var showCount = 0
        var hideCount = 0
        appState.onShowConflictPalette = { showCount += 1 }
        appState.onHideConflictPalette = { hideCount += 1 }

        XCTAssertFalse(appState.isConflictPaletteVisible)
        XCTAssertFalse(appState.shortcutRecognizer.suppressMacroTriggers)

        appState.showConflictPalette(for: [macroA, macroB], keystroke: shared)
        XCTAssertTrue(appState.isConflictPaletteVisible)
        XCTAssertTrue(appState.shortcutRecognizer.suppressMacroTriggers)
        XCTAssertEqual(showCount, 1)
        XCTAssertEqual(appState.conflictPaletteStore.entries.map(\.triggerKey), ["B", "U"])

        appState.hideConflictPalette(restorePreviousApp: false)
        XCTAssertFalse(appState.isConflictPaletteVisible)
        XCTAssertFalse(appState.shortcutRecognizer.suppressMacroTriggers)
        XCTAssertEqual(hideCount, 1)
        XCTAssertTrue(appState.conflictPaletteStore.entries.isEmpty)
    }

    func testWebsiteHostValidationAcceptsValidHostsAndRejectsMalformedInputs() {
        XCTAssertEqual(
            ShortcutScope.validateWebsiteHost("https://www.GitHub.com/orgs/keyloo"),
            .success("github.com")
        )
        XCTAssertEqual(
            ShortcutScope.validateWebsiteHost("https://www.GitHub.com/pulls"),
            .success("github.com")
        )
        XCTAssertEqual(
            ShortcutScope.validateWebsiteHost("  www.GitHub.com/issues  "),
            .success("github.com")
        )
        XCTAssertEqual(
            ShortcutScope.validateWebsiteHost("api.gist.github.com"),
            .success("api.gist.github.com")
        )
        XCTAssertEqual(
            ShortcutScope.validateWebsiteHost("localhost"),
            .success("localhost")
        )

        XCTAssertEqual(ShortcutScope.validateWebsiteHost(""), .failure(.empty))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("   "), .failure(.empty))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("///"), .failure(.empty))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("www."), .failure(.empty))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("https://www."), .failure(.empty))

        XCTAssertEqual(ShortcutScope.validateWebsiteHost("https:"), .failure(.schemeOnly))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("http:"), .failure(.schemeOnly))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("https://"), .failure(.schemeOnly))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("https:///path"), .failure(.schemeOnly))

        XCTAssertEqual(ShortcutScope.validateWebsiteHost("github.com:8080"), .failure(.containsPort))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("https://github.com:8080/pulls"), .failure(.containsPort))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("localhost:3000"), .failure(.containsPort))

        XCTAssertEqual(ShortcutScope.validateWebsiteHost("git hub.com"), .failure(.containsWhitespace))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("github.com /pulls"), .failure(.containsWhitespace))

        XCTAssertEqual(ShortcutScope.validateWebsiteHost("github..com"), .failure(.invalidHost))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost(".github.com"), .failure(.invalidHost))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("github.com."), .failure(.invalidHost))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("-github.com"), .failure(.invalidHost))
        XCTAssertEqual(ShortcutScope.validateWebsiteHost("user@github.com"), .failure(.invalidHost))

        let allErrors: [WebsiteHostValidationError] = [
            .empty,
            .containsWhitespace,
            .schemeOnly,
            .containsPort,
            .invalidHost
        ]
        for error in allErrors {
            XCTAssertFalse(error.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func testWebsiteScopeBlockedCallbackFiresAsynchronouslyAndThrottlesPerBundleID() {
        let cache = ActiveBrowserHostCache.makeForTesting(
            trustProvider: { false },
            appleScriptLookupFetcher: { bundleID in
                .automationDenied(bundleID: bundleID)
            },
            registeredBrowserBundleIDs: ["com.operasoftware.Opera"]
        )

        let seedExp = expectation(description: "Seed Safari automationDenied state")
        cache.updateActiveApplication(bundleID: "com.apple.Safari", refreshIfBrowser: false)
        cache.requestRefresh(for: "com.apple.Safari") { _ in seedExp.fulfill() }
        wait(for: [seedExp], timeout: 2.0)

        let shortcut = Keystroke(key: .k, modifiers: [.control, .option])
        let websiteMacro = Macro(
            name: "GitHub Action",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .website(host: "github.com")
        )

        let activeAppLock = NSLock()
        var currentActiveApp: String? = "com.apple.Safari"
        let noticeQueue = DispatchQueue(label: "app.keyloo.test.website-scope-notices")
        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: cache,
            activeAppBundleIDProvider: {
                activeAppLock.lock()
                defer { activeAppLock.unlock() }
                return currentActiveApp
            },
            websiteScopeBlockedThrottleInterval: 10.0,
            noticeQueue: noticeQueue
        )
        recognizer.macros = [websiteMacro]

        let noticesLock = NSLock()
        var receivedReasons: [WebsiteScopeBlockedReason] = []
        recognizer.onWebsiteScopeBlocked = { reason in
            noticesLock.lock()
            receivedReasons.append(reason)
            noticesLock.unlock()
        }

        // First press in Safari triggers .automationDenied and passes keystroke through.
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 100.0))
        // Repeated press within 10s throttle window must NOT emit another notice.
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 105.0))
        // Press after throttle window emits again.
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 112.0))

        // Different bundle ID (unsupported browser) is tracked independently.
        activeAppLock.lock()
        currentActiveApp = "com.operasoftware.Opera"
        activeAppLock.unlock()
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 113.0))
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 114.0))

        // Non-browser app (Notes) must never trigger onWebsiteScopeBlocked.
        activeAppLock.lock()
        currentActiveApp = "com.apple.Notes"
        activeAppLock.unlock()
        XCTAssertFalse(recognizer.handleKeystroke(shortcut, now: 130.0))

        let drainExp = expectation(description: "Drain async notice queue")
        noticeQueue.async { drainExp.fulfill() }
        wait(for: [drainExp], timeout: 2.0)

        noticesLock.lock()
        let snapshot = receivedReasons
        noticesLock.unlock()

        XCTAssertEqual(
            snapshot,
            [
                .automationDenied(bundleID: "com.apple.safari"),
                .automationDenied(bundleID: "com.apple.safari"),
                .unsupportedBrowser(bundleID: "com.operasoftware.opera")
            ]
        )
    }

    func testWebsiteScopeBlockedDoesNotFireWhenFallbackMacroMatches() {
        let cache = ActiveBrowserHostCache.makeForTesting(
            registeredBrowserBundleIDs: ["com.operasoftware.Opera"]
        )

        let shortcut = Keystroke(key: .j, modifiers: [.control, .option])
        let websiteMacro = Macro(
            name: "GitHub Only",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .website(host: "github.com")
        )
        let globalFallback = Macro(
            name: "Global Fallback",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global
        )

        let noticeQueue = DispatchQueue(label: "app.keyloo.test.fallback-notices")
        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: cache,
            activeAppBundleIDProvider: { "com.operasoftware.Opera" },
            websiteScopeBlockedThrottleInterval: 0.0,
            noticeQueue: noticeQueue
        )
        recognizer.macros = [websiteMacro, globalFallback]

        var triggeredMacro: Macro?
        recognizer.onMacroTriggered = { triggeredMacro = $0 }

        let blockedLock = NSLock()
        var blockedCount = 0
        recognizer.onWebsiteScopeBlocked = { _ in
            blockedLock.lock()
            blockedCount += 1
            blockedLock.unlock()
        }

        // Global fallback matches -> consumes keystroke and must NOT fire onWebsiteScopeBlocked.
        XCTAssertTrue(recognizer.handleKeystroke(shortcut, now: 200.0))
        XCTAssertEqual(triggeredMacro?.id, globalFallback.id)

        let drainExp = expectation(description: "Drain fallback notice queue")
        noticeQueue.async { drainExp.fulfill() }
        wait(for: [drainExp], timeout: 2.0)

        blockedLock.lock()
        let finalBlockedCount = blockedCount
        blockedLock.unlock()
        XCTAssertEqual(finalBlockedCount, 0)
    }

    @MainActor
    func testAppStateDoubleEscapeConsumesOnlyWhenAbortableModeIsActive() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-double-esc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "app.keyloo.test.double-esc.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 0.01,
            userDefaults: defaults,
            urlTriggerSecretStore: HotkeyTestSecretStore(),
            runner: MacroRunner(executor: NoOpMacroExecutor())
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let escape = Keystroke(key: .escape)
        XCTAssertNotNil(appState.shortcutRecognizer.shouldConsumeDoubleEscapeAbort)

        // Idle: second Escape passes through
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 10.0))
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 10.1))

        // Active playback (paused in Cyborg Wait): second Escape is consumed
        let waitMacro = Macro(
            name: "Wait",
            actions: [MacroAction(kind: .cyborgWait(prompt: "Hold", continueOnEnter: true))]
        )
        let runTask = Task { @MainActor in
            await appState.runner.run(macro: waitMacro, allMacros: [waitMacro])
        }
        for _ in 0..<50 where !appState.runner.isRunning {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(appState.runner.isRunning)
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 20.0))
        XCTAssertTrue(appState.shortcutRecognizer.handleKeystroke(escape, now: 20.1))
        _ = await runTask.value
        XCTAssertFalse(appState.runner.isRunning)

        // Active recording: second Escape is consumed
        appState.recorder.startRecording()
        XCTAssertTrue(appState.recorder.isRecording)
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 30.0))
        XCTAssertTrue(appState.shortcutRecognizer.handleKeystroke(escape, now: 30.1))
        _ = appState.recorder.stopRecording()

        // Active element picking: second Escape is consumed
        appState.recorder.startElementPicking { _ in }
        XCTAssertTrue(appState.recorder.isPickingElement)
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 40.0))
        XCTAssertTrue(appState.shortcutRecognizer.handleKeystroke(escape, now: 40.1))
        appState.recorder.stopElementPicking()

        // Idle again: second Escape passes through
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 50.0))
        XCTAssertFalse(appState.shortcutRecognizer.handleKeystroke(escape, now: 50.1))
    }

    func testDisabledMacrosAreSkippedByRecognizerAndHotkeyValidator() {
        let shortcut = Keystroke(key: .j, modifiers: [.control, .option, .command])
        let disabledMacro = Macro(
            name: "Disabled Macro",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global,
            isEnabled: false
        )
        let enabledMacro = Macro(
            name: "Enabled Macro",
            keyboardShortcut: shortcut,
            keyboardShortcutScope: .global,
            isEnabled: true
        )

        // HotkeyValidator.validate ignores disabled macros
        let dupAgainstDisabled = HotkeyValidator.validate(
            shortcut,
            scope: .global,
            forMacroID: enabledMacro.id,
            against: [disabledMacro, enabledMacro],
            globalActions: []
        )
        XCTAssertTrue(dupAgainstDisabled.isEmpty)

        // HotkeyValidator.validateGlobalAction ignores disabled macros
        let globalConflicts = HotkeyValidator.validateGlobalAction(
            shortcut,
            actionName: "Quick Launcher",
            against: [disabledMacro],
            globalActions: []
        )
        XCTAssertTrue(globalConflicts.isEmpty)

        // HotkeyValidator.resolveMacros skips disabled macros
        let resolved = HotkeyValidator.resolveMacros(
            for: shortcut,
            in: [disabledMacro, enabledMacro],
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(resolved.map(\.id), [enabledMacro.id])

        // GlobalShortcutRecognizer does not index disabled macros
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        var triggeredMacro: Macro?
        var conflictedMacros: [Macro]?
        recognizer.onMacroTriggered = { triggeredMacro = $0 }
        recognizer.onMacroConflictTriggered = { conflictedMacros = $0 }

        recognizer.macros = [disabledMacro]
        XCTAssertFalse(recognizer.handleKeystroke(shortcut))
        XCTAssertNil(triggeredMacro)
        XCTAssertNil(conflictedMacros)

        // With one disabled and one enabled macro sharing the shortcut, only the enabled macro fires
        recognizer.macros = [disabledMacro, enabledMacro]
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(triggeredMacro?.id, enabledMacro.id)
        XCTAssertNil(conflictedMacros)

        // Re-enabling the disabled macro restores indexing with its saved shortcut intact
        var reenabled = disabledMacro
        reenabled.isEnabled = true
        recognizer.macros = [reenabled]
        triggeredMacro = nil
        XCTAssertTrue(recognizer.handleKeystroke(shortcut))
        XCTAssertEqual(triggeredMacro?.id, disabledMacro.id)
    }
}

private struct NoOpMacroExecutor: MacroActionExecutor {
    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() { throw MacroRunnerError.aborted }
    }
}

private final class HotkeyTestSecretStore: URLTriggerSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secret: String?
    func loadSecret() throws -> String? { lock.withLock { secret } }
    func saveSecret(_ secret: String) throws { lock.withLock { self.secret = secret } }
}
