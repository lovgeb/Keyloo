import KeylooCore
import XCTest

final class HotkeyAndScopeTests: XCTestCase {
    func testScopePrecedenceWebsiteOverAppOverGlobal() {
        let shortcut = Keystroke(key: .j, modifiers: [.control, .option])
        let global = Macro(name: "Global", keyboardShortcut: shortcut, keyboardShortcutScope: .global)
        let chrome = Macro(name: "Chrome", keyboardShortcut: shortcut, keyboardShortcutScope: .app(bundleID: "com.google.Chrome", appName: "Chrome"))
        let github = Macro(name: "GitHub", keyboardShortcut: shortcut, keyboardShortcutScope: .website(host: "www.github.com"))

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
}
