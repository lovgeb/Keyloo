import Foundation
import KeylooCore
import KeylooEngine
import XCTest

final class TerminologyAndResolversTests: XCTestCase {
    func testCanonicalTerminologyConstants() {
        XCTAssertEqual(KeylooTerminology.pauseForUser, "Pause for User")
        XCTAssertEqual(KeylooTerminology.resumePausedMacro, "Resume Paused Macro")
        XCTAssertEqual(KeylooTerminology.menuBarItem, "Menu Bar Item")
        XCTAssertEqual(KeylooTerminology.menuBarItemFieldLabel, "Menu bar item:")
        XCTAssertEqual(KeylooTerminology.deletedMacro, "Deleted Macro")
        XCTAssertEqual(KeylooTerminology.unavailableBrowser, "Unavailable browser")
        XCTAssertFalse(KeylooTerminology.websiteTabDetectionHelp.localizedCaseInsensitiveContains("AppleScript"))

        XCTAssertEqual(
            MacroActionKind.cyborgWait(prompt: "", continueOnEnter: true).categoryName,
            KeylooTerminology.pauseForUser
        )
        XCTAssertEqual(
            MacroActionKind.menuBarItemSelect(itemTitle: "", menuPath: []).categoryName,
            KeylooTerminology.menuBarItem
        )
    }

    func testBrowserDisplayNameResolverCases() {
        let browsers: [(bundleID: String, name: String)] = [
            (bundleID: "com.apple.Safari", name: "Safari"),
            (bundleID: "com.google.Chrome", name: "Google Chrome")
        ]

        XCTAssertEqual(
            BrowserDisplayNameResolver.resolve(bundleID: "com.apple.Safari", in: browsers),
            "Safari"
        )
        XCTAssertEqual(
            BrowserDisplayNameResolver.resolve(bundleID: "  COM.GOOGLE.CHROME  ", in: browsers),
            "Google Chrome"
        )
        XCTAssertNil(BrowserDisplayNameResolver.resolve(bundleID: "com.unknown.Browser", in: browsers))
        XCTAssertNil(BrowserDisplayNameResolver.resolve(bundleID: "   ", in: browsers))
        XCTAssertNil(BrowserDisplayNameResolver.resolve(bundleID: nil, in: browsers))

        XCTAssertEqual(
            BrowserDisplayNameResolver.displayName(for: "com.apple.Safari", in: browsers),
            "Safari"
        )
        XCTAssertEqual(
            BrowserDisplayNameResolver.displayName(for: "com.unknown.Browser", in: browsers),
            KeylooTerminology.unavailableBrowser
        )
    }

    @MainActor
    func testAppIconCacheBrowserDisplayNameLookup() async {
        let center = NotificationCenter()
        let cache = AppIconCache(
            iconLoader: { _ in nil },
            webBrowsersProvider: {
                [
                    (bundleID: "com.apple.Safari", name: "Safari"),
                    (bundleID: "company.thebrowser.Browser", name: "Arc")
                ]
            },
            notificationCenter: center
        )

        _ = cache.installedWebBrowsers()
        await cache.waitForPendingWebBrowserLoads()

        XCTAssertEqual(cache.browserDisplayName(forBundleID: "com.apple.Safari"), "Safari")
        XCTAssertEqual(cache.browserDisplayName(forBundleID: "COMPANY.THEBROWSER.BROWSER"), "Arc")
        XCTAssertNil(cache.browserDisplayName(forBundleID: "com.uninstalled.Browser"))
        XCTAssertNil(cache.browserDisplayName(forBundleID: nil))
    }

    func testOpenURLSummaryOmitsRawBundleIDs() {
        let action = MacroAction(
            kind: .openURL(urlString: "https://keyloo.app", browserBundleID: "com.apple.Safari")
        )
        XCTAssertEqual(
            action.summary,
            "Open https://keyloo.app in \(KeylooTerminology.unavailableBrowser)"
        )
        XCTAssertFalse(action.summary.contains("com.apple.Safari"))

        let resolved = action.summary(browserNameLookup: { bundleID in
            bundleID.caseInsensitiveCompare("com.apple.Safari") == .orderedSame ? "Safari" : nil
        })
        XCTAssertEqual(resolved, "Open https://keyloo.app in Safari")

        let defaultBrowserAction = MacroAction(
            kind: .openURL(urlString: "https://keyloo.app", browserBundleID: nil)
        )
        XCTAssertEqual(defaultBrowserAction.summary, "Open https://keyloo.app")
    }

    func testMacroRunnerErrorsOmitRawIdentifiers() {
        let missingID = UUID()
        let uuidPrefix = String(missingID.uuidString.prefix(8))
        let macroErrorText = MacroRunnerError.macroNotFound(missingID).errorDescription ?? ""
        XCTAssertFalse(macroErrorText.isEmpty)
        XCTAssertFalse(macroErrorText.contains(uuidPrefix))
        XCTAssertFalse(macroErrorText.contains(missingID.uuidString))

        let browserBundleID = "com.example.UnverifiedBrowser"
        let browserErrorText = MacroRunnerError.invalidBrowser(browserBundleID).errorDescription ?? ""
        XCTAssertTrue(browserErrorText.contains(KeylooTerminology.unavailableBrowser))
        XCTAssertFalse(browserErrorText.contains(browserBundleID))
    }

    func testDateFormatPartMetadataAndLiveExamples() throws {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 3
        comps.day = 5
        comps.hour = 14
        comps.minute = 7
        comps.second = 9
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))

        let allTokens: [DateFormatPart] = [
            .weekdayShort, .weekdayFull,
            .monthNumeric, .monthPadded, .monthShort, .monthFull,
            .dayNumeric, .dayPadded,
            .yearTwoDigit, .yearFull,
            .hour24, .hour12, .minute, .second, .amPm
        ]

        // Every token has a distinct plain label, non-empty tooltip, and matching accessible name.
        XCTAssertEqual(Set(allTokens.map(\.tokenLabel)).count, allTokens.count)
        for token in allTokens {
            XCTAssertFalse(token.tokenLabel.isEmpty)
            XCTAssertFalse(token.tokenTooltip.isEmpty)
            XCTAssertEqual(token.accessibleTokenName, token.tokenLabel)
        }

        // Padded vs unpadded and 12h vs 24h are clearly distinguished in labels and live examples.
        XCTAssertNotEqual(DateFormatPart.monthNumeric.tokenLabel, DateFormatPart.monthPadded.tokenLabel)
        XCTAssertNotEqual(DateFormatPart.dayNumeric.tokenLabel, DateFormatPart.dayPadded.tokenLabel)
        XCTAssertNotEqual(DateFormatPart.hour12.tokenLabel, DateFormatPart.hour24.tokenLabel)

        XCTAssertEqual(DateFormatPart.monthNumeric.liveExample(for: date, timeZone: utc), "3")
        XCTAssertEqual(DateFormatPart.monthPadded.liveExample(for: date, timeZone: utc), "03")
        XCTAssertEqual(DateFormatPart.dayNumeric.liveExample(for: date, timeZone: utc), "5")
        XCTAssertEqual(DateFormatPart.dayPadded.liveExample(for: date, timeZone: utc), "05")
        XCTAssertEqual(DateFormatPart.hour24.liveExample(for: date, timeZone: utc), "14")
        XCTAssertEqual(DateFormatPart.hour12.liveExample(for: date, timeZone: utc), "2")
        XCTAssertEqual(DateFormatPart.minute.liveExample(for: date, timeZone: utc), "07")
        XCTAssertEqual(DateFormatPart.second.liveExample(for: date, timeZone: utc), "09")
        XCTAssertEqual(DateFormatPart.amPm.liveExample(for: date, timeZone: utc), "PM")
        XCTAssertEqual(DateFormatPart.literal("-").liveExample(for: date, timeZone: utc), "-")
    }
}
