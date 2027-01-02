import CoreGraphics
import KeylooEngine
import XCTest

@testable import KeylooCore

final class DateFormatAndURLTests: XCTestCase {
    func testDateFormatSpecPresetsAndCustomTokens() throws {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 14
        comps.minute = 5
        comps.second = 9
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        XCTAssertEqual(DateFormatSpec.isoDate.format(date, timeZone: utc), "2026-12-30")
        XCTAssertEqual(DateFormatSpec.usDate.format(date, timeZone: utc), "12/30/2026")
        XCTAssertEqual(DateFormatSpec.longDate.format(date, timeZone: utc), "Dec 30, 2026")
        XCTAssertEqual(DateFormatSpec.timestamp.format(date, timeZone: utc), "2026-12-30 14:05")
    }

    func testDateFormatSpecPresetEqualityMatching() {
        let presets = DateFormatSpec.presets
        XCTAssertFalse(presets.isEmpty)

        // Each preset matches its own static spec and an equivalent freshly constructed spec
        let customISO = DateFormatSpec(parts: [
            .yearFull, .literal("-"), .monthPadded, .literal("-"), .dayPadded
        ])
        XCTAssertEqual(customISO, DateFormatSpec.isoDate)
        XCTAssertEqual(presets.filter { $0.spec == customISO }.count, 1)

        for preset in presets {
            let matches = presets.filter { $0.spec == preset.spec }
            XCTAssertEqual(matches.count, 1, "Expected exactly one preset match for \(preset.name)")
            XCTAssertEqual(matches.first?.name, preset.name)
        }

        // Custom or empty specs must not match any preset
        let customSpec = DateFormatSpec(parts: [.weekdayFull, .literal(", "), .monthFull, .literal(" "), .dayNumeric])
        XCTAssertTrue(presets.allSatisfy { $0.spec != customSpec })

        let emptySpec = DateFormatSpec(parts: [])
        XCTAssertTrue(presets.allSatisfy { $0.spec != emptySpec })
    }

    func testDateFormatSpecCustomLiteralsAndEscaping() throws {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 14
        comps.minute = 5
        comps.second = 9
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let literalSpec = DateFormatSpec(parts: [
            .yearFull,
            .literal(" 'at' "),
            .hour24,
            .literal(":"),
            .minute,
            .literal(":"),
            .second
        ])
        XCTAssertEqual(literalSpec.format(date, timeZone: utc), "2026 'at' 14:05:09")

        let emptySpec = DateFormatSpec(parts: [])
        XCTAssertEqual(emptySpec.format(date, timeZone: utc), "")
    }

    func testDateFormatSpecDistinctLocalesAndTimeZones() throws {
        var calendar = Calendar(identifier: .gregorian)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        calendar.timeZone = utc

        let winterDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 15, minute: 30))
        )
        let summerDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 15, minute: 30))
        )

        let monthSpec = DateFormatSpec(parts: [.monthFull, .literal(" "), .dayNumeric, .literal(", "), .yearFull])
        let enLocale = Locale(identifier: "en_US_POSIX")
        let frLocale = Locale(identifier: "fr_FR")

        let enOutput = monthSpec.format(winterDate, locale: enLocale, timeZone: utc)
        let frOutput = monthSpec.format(winterDate, locale: frLocale, timeZone: utc)
        XCTAssertEqual(enOutput, "January 15, 2026")
        XCTAssertNotEqual(enOutput, frOutput)
        XCTAssertEqual(frOutput.lowercased(), "janvier 15, 2026")
        XCTAssertEqual(monthSpec.format(winterDate, locale: enLocale, timeZone: utc), "January 15, 2026")

        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let plusTwo = try XCTUnwrap(TimeZone(secondsFromGMT: 7_200))

        XCTAssertEqual(DateFormatSpec.timestamp.format(winterDate, timeZone: utc), "2026-01-15 15:30")
        XCTAssertEqual(DateFormatSpec.timestamp.format(winterDate, timeZone: plusTwo), "2026-01-15 17:30")
        XCTAssertEqual(DateFormatSpec.timestamp.format(winterDate, timeZone: newYork), "2026-01-15 10:30")
        XCTAssertEqual(DateFormatSpec.timestamp.format(summerDate, timeZone: newYork), "2026-07-15 11:30")
    }

    func testDateFormatSpecBoundedCacheEviction() throws {
        DateFormatSpec.clearFormatterCache()
        XCTAssertEqual(DateFormatSpec.cachedFormatterCount, 0)

        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let limit = DateFormatSpec.maxCachedFormatters
        let totalPatterns = limit + 20

        for index in 0..<totalPatterns {
            let spec = DateFormatSpec(parts: [.yearFull, .literal("-sep\(index)-"), .monthPadded])
            XCTAssertEqual(spec.format(date, timeZone: utc), "2026-sep\(index)-12")
            XCTAssertLessThanOrEqual(DateFormatSpec.cachedFormatterCount, limit)
        }
        XCTAssertEqual(DateFormatSpec.cachedFormatterCount, limit)

        // Repeated call with an already-cached entry does not grow the cache.
        let recentSpec = DateFormatSpec(parts: [.yearFull, .literal("-sep\(totalPatterns - 1)-"), .monthPadded])
        XCTAssertEqual(recentSpec.format(date, timeZone: utc), "2026-sep\(totalPatterns - 1)-12")
        XCTAssertEqual(DateFormatSpec.cachedFormatterCount, limit)

        // Evicted entry still formats accurately when requested again.
        let firstSpec = DateFormatSpec(parts: [.yearFull, .literal("-sep0-"), .monthPadded])
        XCTAssertEqual(firstSpec.format(date, timeZone: utc), "2026-sep0-12")
        XCTAssertEqual(DateFormatSpec.cachedFormatterCount, limit)
    }

    func testDateFormatSpecConcurrentFormatting() throws {
        DateFormatSpec.clearFormatterCache()

        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 14
        comps.minute = 5
        comps.second = 9
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let plusOne = try XCTUnwrap(TimeZone(secondsFromGMT: 3_600))

        let cases: [(spec: DateFormatSpec, timeZone: TimeZone, expected: String)] = [
            (.isoDate, utc, "2026-12-30"),
            (.usDate, utc, "12/30/2026"),
            (.longDate, utc, "Dec 30, 2026"),
            (.timestamp, utc, "2026-12-30 14:05"),
            (.timestamp, plusOne, "2026-12-30 15:05")
        ]

        let lock = NSLock()
        var mismatches: [String] = []

        DispatchQueue.concurrentPerform(iterations: 200) { index in
            let testCase = cases[index % cases.count]
            let actual = testCase.spec.format(date, timeZone: testCase.timeZone)
            if actual != testCase.expected {
                lock.withLock {
                    mismatches.append("Expected \(testCase.expected), got \(actual)")
                }
            }
        }

        XCTAssertTrue(mismatches.isEmpty, mismatches.joined(separator: "; "))
        XCTAssertLessThanOrEqual(DateFormatSpec.cachedFormatterCount, DateFormatSpec.maxCachedFormatters)
    }

    func testDateFormatSpecFormatPerformance1000Calls() throws {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 14
        comps.minute = 5
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: comps))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        measure {
            var last = ""
            for _ in 0..<1_000 {
                last = DateFormatSpec.timestamp.format(date, timeZone: utc)
            }
            XCTAssertEqual(last, "2026-12-30 14:05")
        }
    }

    func testDateFormatPartDisplayLabels() {
        XCTAssertEqual(DateFormatPart.weekdayShort.displayLabel, "Mon")
        XCTAssertEqual(DateFormatPart.weekdayFull.displayLabel, "Monday")
        XCTAssertEqual(DateFormatPart.monthNumeric.displayLabel, "M")
        XCTAssertEqual(DateFormatPart.monthPadded.displayLabel, "MM")
        XCTAssertEqual(DateFormatPart.monthShort.displayLabel, "Dec")
        XCTAssertEqual(DateFormatPart.monthFull.displayLabel, "December")
        XCTAssertEqual(DateFormatPart.dayNumeric.displayLabel, "D")
        XCTAssertEqual(DateFormatPart.dayPadded.displayLabel, "DD")
        XCTAssertEqual(DateFormatPart.yearTwoDigit.displayLabel, "YY")
        XCTAssertEqual(DateFormatPart.yearFull.displayLabel, "YYYY")
        XCTAssertEqual(DateFormatPart.hour24.displayLabel, "HH")
        XCTAssertEqual(DateFormatPart.hour12.displayLabel, "h")
        XCTAssertEqual(DateFormatPart.minute.displayLabel, "mm")
        XCTAssertEqual(DateFormatPart.second.displayLabel, "ss")
        XCTAssertEqual(DateFormatPart.amPm.displayLabel, "AM/PM")
        XCTAssertEqual(DateFormatPart.literal("-").displayLabel, "-")
        XCTAssertEqual(DateFormatPart.literal(" ").displayLabel, " ")
        XCTAssertEqual(DateFormatPart.literal("").displayLabel, "")
    }

    func testDateFormatPartAccessibleTokenNames() {
        XCTAssertEqual(DateFormatPart.yearFull.accessibleTokenName, "YYYY")
        XCTAssertEqual(DateFormatPart.monthPadded.accessibleTokenName, "MM")
        XCTAssertEqual(DateFormatPart.dayPadded.accessibleTokenName, "DD")
        XCTAssertEqual(DateFormatPart.literal(" ").accessibleTokenName, "space")
        XCTAssertEqual(DateFormatPart.literal("").accessibleTokenName, "space")
        XCTAssertEqual(DateFormatPart.literal("  ").accessibleTokenName, "2 spaces")
        XCTAssertEqual(DateFormatPart.literal(", ").accessibleTokenName, "comma space")
        XCTAssertEqual(DateFormatPart.literal("-").accessibleTokenName, "hyphen")
        XCTAssertEqual(DateFormatPart.literal("/").accessibleTokenName, "slash")
        XCTAssertEqual(DateFormatPart.literal(":").accessibleTokenName, "colon")
        XCTAssertEqual(DateFormatPart.literal("T").accessibleTokenName, "T")
    }

    func testMacroURLParserValidAndInvalidURLs() throws {
        let id = UUID()
        let token = MacroURLParser.generateSecretToken()
        XCTAssertEqual(token.count, 64)
        XCTAssertTrue(MacroURLParser.constantTimeEquals(token, token))
        XCTAssertFalse(MacroURLParser.constantTimeEquals(token, "wrong-token"))
        XCTAssertFalse(MacroURLParser.constantTimeEquals("", ""))

        let uuidURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/\(id.uuidString)?token=\(token)&repeat=4")
        )
        XCTAssertEqual(
            MacroURLParser.parse(uuidURL),
            MacroURLCommand(macroID: id, token: token, repeatCount: 4)
        )

        // Repeat count is clamped to MacroLimits.maxRepeatCount
        let hugeRepeatURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/\(id.uuidString)?token=\(token)&repeat=999999")
        )
        XCTAssertEqual(
            MacroURLParser.parse(hugeRepeatURL)?.repeatCount,
            MacroLimits.maxRepeatCount
        )

        // Rejects missing token, empty token, and name-based targets
        let missingTokenURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/\(id.uuidString)?repeat=4")
        )
        let emptyTokenURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/\(id.uuidString)?token=")
        )
        let nameTargetURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/Insert%20Today%27s%20Date?token=\(token)")
        )
        let wrongSchemeURL = try XCTUnwrap(
            URL(string: "https://example.com/run-macro/\(id.uuidString)?token=\(token)")
        )
        let wrongHostURL = try XCTUnwrap(
            URL(string: "keyloo://other/\(id.uuidString)?token=\(token)")
        )
        let missingIDURL = try XCTUnwrap(
            URL(string: "keyloo://run-macro/?token=\(token)")
        )
        XCTAssertNil(MacroURLParser.parse(missingTokenURL))
        XCTAssertNil(MacroURLParser.parse(emptyTokenURL))
        XCTAssertNil(MacroURLParser.parse(nameTargetURL))
        XCTAssertNil(MacroURLParser.parse(wrongSchemeURL))
        XCTAssertNil(MacroURLParser.parse(wrongHostURL))
        XCTAssertNil(MacroURLParser.parse(missingIDURL))

        let macro = Macro(id: id, name: "Test")
        let builtURL = MacroURLParser.makeRunURL(for: macro, token: token, repeatCount: 3)
        XCTAssertEqual(
            MacroURLParser.parse(builtURL),
            MacroURLCommand(macroID: id, token: token, repeatCount: 3)
        )
    }

    func testOpenURLValidatorSchemesAndBrowsers() {
        XCTAssertNotNil(OpenURLValidator.validatedURL(from: "https://example.com/path?a=1"))
        XCTAssertNotNil(OpenURLValidator.validatedURL(from: "http://example.com"))
        XCTAssertNotNil(OpenURLValidator.validatedURL(from: "HTTPS://EXAMPLE.COM"))
        XCTAssertNotNil(OpenURLValidator.validatedURL(from: "  HTTP://example.org/test  "))

        XCTAssertNil(OpenURLValidator.validatedURL(from: "file:///etc/passwd"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: "smb://server/share"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: "ssh://user@host"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: "shortcuts://run-shortcut?name=Test"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: "keyloo://run-macro/123"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: "https://"))
        XCTAssertNil(OpenURLValidator.validatedURL(from: ""))

        let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome"]
        XCTAssertTrue(OpenURLValidator.isAllowedBrowserBundleID(nil, allowedBrowserBundleIDs: browsers))
        XCTAssertTrue(OpenURLValidator.isAllowedBrowserBundleID("", allowedBrowserBundleIDs: browsers))
        XCTAssertTrue(OpenURLValidator.isAllowedBrowserBundleID("com.apple.Safari", allowedBrowserBundleIDs: browsers))
        XCTAssertTrue(OpenURLValidator.isAllowedBrowserBundleID("com.apple.safari", allowedBrowserBundleIDs: browsers))
        XCTAssertFalse(
            OpenURLValidator.isAllowedBrowserBundleID("com.apple.Terminal", allowedBrowserBundleIDs: browsers))

        let openAction = MacroAction(
            kind: .openURL(urlString: "https://example.com", browserBundleID: "com.apple.Safari"))
        XCTAssertTrue(openAction.summary.contains("com.apple.Safari"))
    }

    func testMacroLegacyJSONDecodingDefaultsAllowURLTriggerFalseAndClampsValues() throws {
        let id = UUID()
        let actionID = UUID()
        let legacyJSON = """
            {
              "id": "\(id.uuidString)",
              "name": "Legacy Macro",
              "actions": [
                {
                  "id": "\(actionID.uuidString)",
                  "kind": { "manualWait": { "seconds": 999999.0 } },
                  "waitBeforeSeconds": 50000.0,
                  "shouldAutoLaunchApp": false
                }
              ],
              "repeatCount": 999999,
              "keyboardShortcutScope": { "global": {} },
              "shouldResizeWindowsBeforeActions": false,
              "shouldConvertAllClicksToCoordinate": false,
              "runLogs": []
            }
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Macro.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.allowURLTrigger)
        XCTAssertEqual(decoded.repeatCount, MacroLimits.maxRepeatCount)
        XCTAssertEqual(decoded.actions[0].waitBeforeSeconds, MacroLimits.maxWaitSeconds)
        XCTAssertEqual(decoded.actions[0].kind, .manualWait(seconds: MacroLimits.maxWaitSeconds))
    }

    func testRelativePointCornerResolution() {
        let frame = CGRect(x: 100, y: 50, width: 800, height: 600)
        for corner in RelativeCorner.allCases {
            let point = CGPoint(x: 780, y: 520)
            let rel = RelativePoint.from(screenPoint: point, windowFrame: frame, baseCorner: corner)
            let restored = rel.resolveScreenPoint(windowFrame: frame)
            XCTAssertEqual(restored.x, point.x, accuracy: 0.001)
            XCTAssertEqual(restored.y, point.y, accuracy: 0.001)
        }
    }

    func testMouseWiggleDetector() {
        let detector = MouseWiggleDetector(windowSeconds: 0.55, minimumSegmentDX: 25, requiredReversals: 4)

        // Steady rightward drag must NOT trigger
        for i in 0..<10 {
            XCTAssertFalse(detector.recordMousePoint(CGPoint(x: CGFloat(i * 40), y: 100), timestamp: Double(i) * 0.04))
        }

        // Rapid left/right reversals MUST trigger
        detector.reset()
        let xs: [CGFloat] = [100, 160, 100, 160, 100, 160, 100]
        var triggered = false
        for (i, x) in xs.enumerated()
        where detector.recordMousePoint(CGPoint(x: x, y: 100), timestamp: 10.0 + Double(i) * 0.05) {
            triggered = true
            break
        }
        XCTAssertTrue(triggered)
    }
}
