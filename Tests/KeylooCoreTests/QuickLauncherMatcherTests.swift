import KeylooCore
import XCTest

final class QuickLauncherMatcherTests: XCTestCase {
    func testFuzzyMatchingAndActiveAppBoost() {
        let globalDate = Macro(
            name: "Insert Today's Date",
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .global
        )
        let notesInsert = Macro(
            name: "Insert Meeting Template",
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        let xcodeFormat = Macro(
            name: "Format Swift File",
            keyboardShortcutScope: .app(bundleID: "com.apple.dt.Xcode", appName: "Xcode")
        )

        let all = [globalDate, notesInsert, xcodeFormat]

        // Empty query boosts active app macro to top
        let emptyInNotes = QuickLauncherMatcher.match(
            query: "",
            in: all,
            activeAppBundleID: "com.apple.Notes",
            activeWebsiteHost: nil
        )
        XCTAssertEqual(emptyInNotes.first?.macro.id, notesInsert.id)
        XCTAssertTrue(emptyInNotes.first?.matchesCurrentContext == true)

        // Subsequence match by name
        let subseq = QuickLauncherMatcher.match(
            query: "fsf",
            in: all,
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(subseq.first?.macro.id, xcodeFormat.id)

        // Match by hotkey symbol
        let byHotkey = QuickLauncherMatcher.match(
            query: "⌃⌥⌘D",
            in: all,
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(byHotkey.first?.macro.id, globalDate.id)
    }
}
