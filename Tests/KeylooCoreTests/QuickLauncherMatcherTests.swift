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

    func testExactScoresAndTieBreakOrdering() {
        let exact = Macro(
            name: "Deploy",
            keyboardShortcutScope: .global
        )
        let prefix = Macro(
            name: "Deploy Production",
            keyboardShortcutScope: .global
        )
        let substring = Macro(
            name: "Run Deploy Script",
            keyboardShortcutScope: .global
        )
        let boundarySubseq = Macro(
            name: "daily_edit-plan",
            keyboardShortcutScope: .global
        )
        let hotkeyMacro = Macro(
            name: "Unrelated Name",
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .global
        )
        let scopeMacro = Macro(
            name: "Open Dashboard",
            keyboardShortcutScope: .website(host: "github.com")
        )
        let tieBeta = Macro(
            name: "beta action",
            keyboardShortcutScope: .global
        )
        let tieAlpha = Macro(
            name: "Alpha Action",
            keyboardShortcutScope: .global
        )

        let corpus = [tieBeta, tieAlpha, exact, prefix, substring, boundarySubseq, hotkeyMacro, scopeMacro]

        // Exact (200) > Prefix (150) > Word-boundary contiguous substring (22 + 5*18 = 112)
        let deployResults = QuickLauncherMatcher.match(
            query: "deploy",
            in: corpus,
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(deployResults.map(\.macro.id), [exact.id, prefix.id, substring.id])
        XCTAssertEqual(deployResults.map(\.score), [200, 150, 112])

        // Pure non-boundary substring scores 100 (subsequence score 10 + 18 + 18 = 46 < 100)
        let pureSubstringResults = QuickLauncherMatcher.match(
            query: "plo",
            in: [substring],
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(pureSubstringResults.count, 1)
        XCTAssertEqual(pureSubstringResults[0].score, 100)

        // Word-boundary subsequence across "_", "-" delimiters:
        // "d" at idx 0 (10 + 12 = 22), "e" after "_" (10 + 12 = 22), "p" after "-" (10 + 12 = 22) => 66
        let subseqResults = QuickLauncherMatcher.match(
            query: "dep",
            in: [boundarySubseq],
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(subseqResults.count, 1)
        XCTAssertEqual(subseqResults[0].score, 66)

        // Multi-scalar Unicode hotkey exact match (200)
        let hotkeyResults = QuickLauncherMatcher.match(
            query: "⌃⌥⌘D",
            in: corpus,
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(hotkeyResults.first?.macro.id, hotkeyMacro.id)
        XCTAssertEqual(hotkeyResults.first?.score, 200)

        // Scope match receives half weight (200 / 2 = 100) + context bonus (40) when website matches
        let scopeResults = QuickLauncherMatcher.match(
            query: "github.com",
            in: corpus,
            activeAppBundleID: "com.google.Chrome",
            activeWebsiteHost: "github.com"
        )
        XCTAssertEqual(scopeResults.first?.macro.id, scopeMacro.id)
        XCTAssertEqual(scopeResults.first?.score, 140)
        XCTAssertEqual(scopeResults.first?.matchesCurrentContext, true)

        // Whitespace-only query behaves identically to empty query and preserves
        // localizedCaseInsensitiveCompare tie-breaking
        let whitespaceResults = QuickLauncherMatcher.match(
            query: "   \n\t  ",
            in: [tieBeta, tieAlpha],
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        XCTAssertEqual(whitespaceResults.map(\.macro.id), [tieAlpha.id, tieBeta.id])
        XCTAssertEqual(whitespaceResults.map(\.score), [0, 0])
    }

    func testEquivalenceAgainstReferenceScorerAcrossQueryTypesAndScopes() {
        let macros: [Macro] = [
            Macro(
                name: "Insert Today's Date",
                keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Insert-Meeting_Template",
                keyboardShortcut: Keystroke(key: .m, modifiers: [.command, .shift]),
                keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
            ),
            Macro(
                name: "Format Swift File",
                keyboardShortcut: Keystroke(key: .f, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .app(bundleID: "com.apple.dt.Xcode", appName: "Xcode")
            ),
            Macro(
                name: "Create Linear Issue",
                keyboardShortcut: Keystroke(key: .l, modifiers: [.command, .option]),
                keyboardShortcutScope: .website(host: "linear.app")
            ),
            Macro(
                name: "Café Résumé Export",
                keyboardShortcut: Keystroke(key: .space, modifiers: [.command, .shift]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "alpha helper",
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Alpha Helper Copy",
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "beta helper",
                keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
            )
        ]

        let queries = [
            "",
            "   \t\n ",
            "format swift file",
            "Format",
            "Swift",
            "fsf",
            "imt",
            "⌃⌥⌘D",
            "⌃⌥⌘d",
            "⇧⌘",
            "notes",
            "linear.app",
            "café",
            "cre",
            "helper",
            "nonexistent-query-xyz"
        ]

        let contexts: [(String?, String?)] = [
            (nil, nil),
            ("com.apple.Notes", nil),
            ("com.apple.dt.Xcode", nil),
            ("com.google.Chrome", "linear.app")
        ]

        for (appBundleID, websiteHost) in contexts {
            for query in queries {
                let actual = QuickLauncherMatcher.match(
                    query: query,
                    in: macros,
                    activeAppBundleID: appBundleID,
                    activeWebsiteHost: websiteHost
                )
                let expected = Self.referenceMatch(
                    query: query,
                    in: macros,
                    activeAppBundleID: appBundleID,
                    activeWebsiteHost: websiteHost
                )
                XCTAssertEqual(
                    actual,
                    expected,
                    "Mismatch for query='\(query)', app='\(appBundleID ?? "nil")', host='\(websiteHost ?? "nil")'"
                )
            }
        }
    }

    func testClampedSelectionIndexAndCachedNavigationDoesNotRematch() {
        XCTAssertEqual(QuickLauncherMatcher.clampedSelectionIndex(0, resultCount: 0), 0)
        XCTAssertEqual(QuickLauncherMatcher.clampedSelectionIndex(5, resultCount: 0), 0)
        XCTAssertEqual(QuickLauncherMatcher.clampedSelectionIndex(-3, resultCount: 4), 0)
        XCTAssertEqual(QuickLauncherMatcher.clampedSelectionIndex(2, resultCount: 4), 2)
        XCTAssertEqual(QuickLauncherMatcher.clampedSelectionIndex(7, resultCount: 4), 3)

        // Simulate cached results lifecycle: matching runs on query/macro changes,
        // while Up/Down arrow navigation reads cachedResults without re-running matching.
        let macros = Self.makeSyntheticMacros(count: 20)
        var matchInvocationCount = 0
        var cachedResults: [QuickLauncherResult] = []
        var selectedIndex = 0

        func refresh(query: String, macros: [Macro]) {
            matchInvocationCount += 1
            cachedResults = QuickLauncherMatcher.match(
                query: query,
                in: macros,
                activeAppBundleID: "com.apple.dt.Xcode",
                activeWebsiteHost: nil
            )
            selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: cachedResults.count)
        }

        refresh(query: "", macros: macros)
        XCTAssertEqual(matchInvocationCount, 1)
        XCTAssertEqual(cachedResults.count, 20)

        // Arrow navigation (down/up wrap-around) must not re-run matching
        for _ in 0..<25 {
            selectedIndex = (selectedIndex + 1) % cachedResults.count
        }
        for _ in 0..<10 {
            selectedIndex = (selectedIndex - 1 + cachedResults.count) % cachedResults.count
        }
        XCTAssertEqual(matchInvocationCount, 1)
        XCTAssertEqual(selectedIndex, 15)

        // Shrinking cached results via macro deletion clamps selectedIndex into valid bounds
        refresh(query: "", macros: Array(macros.prefix(5)))
        XCTAssertEqual(matchInvocationCount, 2)
        XCTAssertEqual(selectedIndex, 4)

        // Query producing zero results resets selectedIndex to 0
        refresh(query: "zzzz-no-match", macros: macros)
        XCTAssertEqual(matchInvocationCount, 3)
        XCTAssertTrue(cachedResults.isEmpty)
        XCTAssertEqual(selectedIndex, 0)
    }

    func testNextSelectionIndexWrapAroundAndEmptyResults() {
        // Empty and negative counts always return 0
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .down, resultCount: 0), 0)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .up, resultCount: 0), 0)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 2, direction: .down, resultCount: -1), 0)

        // Single result stays at 0 in both directions
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .down, resultCount: 1), 0)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .up, resultCount: 1), 0)

        // Multi-item wrap-around forward and backward
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .down, resultCount: 3), 1)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 2, direction: .down, resultCount: 3), 0)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 0, direction: .up, resultCount: 3), 2)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 2, direction: .up, resultCount: 3), 1)

        // Out-of-bounds indices clamp before stepping
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: -5, direction: .down, resultCount: 3), 1)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 10, direction: .down, resultCount: 3), 0)
        XCTAssertEqual(QuickLauncherMatcher.nextSelectionIndex(from: 10, direction: .up, resultCount: 3), 1)
    }

    func testSelectionAnnouncementFormattingAndBounds() {
        let withShortcut = Macro(
            name: "Insert Today's Date",
            keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
            keyboardShortcutScope: .global
        )
        let withoutShortcut = Macro(
            name: "Insert Meeting Template",
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        let results = [
            QuickLauncherResult(macro: withShortcut, score: 200, matchesCurrentContext: false),
            QuickLauncherResult(macro: withoutShortcut, score: 150, matchesCurrentContext: true)
        ]

        XCTAssertEqual(
            QuickLauncherMatcher.selectionAnnouncement(for: results, selectedIndex: 0),
            "Insert Today's Date, 1 of 2, shortcut ⌃⌥⌘D"
        )
        XCTAssertEqual(
            QuickLauncherMatcher.selectionAnnouncement(for: results, selectedIndex: 1),
            "Insert Meeting Template, 2 of 2"
        )

        // Empty results and out-of-bounds indices return nil
        XCTAssertNil(QuickLauncherMatcher.selectionAnnouncement(for: [], selectedIndex: 0))
        XCTAssertNil(QuickLauncherMatcher.selectionAnnouncement(for: results, selectedIndex: -1))
        XCTAssertNil(QuickLauncherMatcher.selectionAnnouncement(for: results, selectedIndex: 2))
    }

    func testContextMatchKindDistinguishesAppWebsiteAndNone() {
        let globalMacro = Macro(
            name: "Global Snippet",
            keyboardShortcutScope: .global
        )
        let appMacro = Macro(
            name: "Safari Tab Action",
            keyboardShortcutScope: .app(bundleID: "com.apple.Safari", appName: "Safari")
        )
        let siteMacro = Macro(
            name: "GitHub PR Action",
            keyboardShortcutScope: .website(host: "github.com")
        )
        let all = [globalMacro, appMacro, siteMacro]

        // Matching Safari + github.com distinguishes .app vs .website vs .none
        let matched = QuickLauncherMatcher.match(
            query: "",
            in: all,
            activeAppBundleID: "com.apple.Safari",
            activeWebsiteHost: "github.com"
        )
        let byID = Dictionary(uniqueKeysWithValues: matched.map { ($0.macro.id, $0) })

        XCTAssertEqual(byID[globalMacro.id]?.contextMatchKind, QuickLauncherContextMatchKind.none)
        XCTAssertEqual(byID[globalMacro.id]?.matchesCurrentContext, false)
        XCTAssertNil(byID[globalMacro.id]?.contextMatchKind.badgeTitle)

        XCTAssertEqual(byID[appMacro.id]?.contextMatchKind, .app)
        XCTAssertEqual(byID[appMacro.id]?.matchesCurrentContext, true)
        XCTAssertEqual(byID[appMacro.id]?.contextMatchKind.badgeTitle, "CURRENT APP")

        XCTAssertEqual(byID[siteMacro.id]?.contextMatchKind, .website)
        XCTAssertEqual(byID[siteMacro.id]?.matchesCurrentContext, true)
        XCTAssertEqual(byID[siteMacro.id]?.contextMatchKind.badgeTitle, "CURRENT SITE")

        // Nil external context (e.g. Keyloo frontmost or cleared on hide) gives .none for all scopes
        let cleared = QuickLauncherMatcher.match(
            query: "",
            in: all,
            activeAppBundleID: nil,
            activeWebsiteHost: nil
        )
        for result in cleared {
            XCTAssertEqual(result.contextMatchKind, .none)
            XCTAssertFalse(result.matchesCurrentContext)
            XCTAssertNil(result.contextMatchKind.badgeTitle)
        }
    }

    func testQuickLauncherContextResolveClearsStaleSelfAndNilContext() {
        let keylooApp = AppReference(bundleID: "app.keyloo.Keyloo", name: "Keyloo")
        let safariApp = AppReference(bundleID: "com.apple.Safari", name: "Safari")

        // When frontmost app is nil, context is cleared
        XCTAssertEqual(
            QuickLauncherContext.resolve(
                frontmostApp: nil,
                selfBundleID: "app.keyloo.Keyloo",
                cachedWebsiteHost: "github.com"
            ),
            .empty
        )

        // When Keyloo itself is frontmost (case-insensitive bundle ID match), context is cleared
        XCTAssertEqual(
            QuickLauncherContext.resolve(
                frontmostApp: keylooApp,
                selfBundleID: "app.keyloo.keyloo",
                cachedWebsiteHost: "github.com"
            ),
            .empty
        )

        // When an external browser is frontmost, both app and website host are preserved
        let external = QuickLauncherContext.resolve(
            frontmostApp: safariApp,
            selfBundleID: "app.keyloo.Keyloo",
            cachedWebsiteHost: "github.com"
        )
        XCTAssertEqual(external.activeApp, safariApp)
        XCTAssertEqual(external.activeWebsiteHost, "github.com")
    }

    func testEmptyRunLogsMaintainScoringParity() {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let macro = Macro(
            name: "Deploy Release",
            keyboardShortcut: Keystroke(key: .d, modifiers: [.command, .shift]),
            keyboardShortcutScope: .global,
            runLogs: []
        )

        XCTAssertEqual(QuickLauncherMatcher.frecencyBonus(for: [], referenceDate: referenceDate), 0)

        let emptyQueryResults = QuickLauncherMatcher.match(
            query: "",
            in: [macro],
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(emptyQueryResults.first?.score, 10)

        let exactQueryResults = QuickLauncherMatcher.match(
            query: "deploy release",
            in: [macro],
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(exactQueryResults.first?.score, 200)
    }

    func testFrecencyRecentRunOutscoresStaleRun() {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let oneHourAgo = referenceDate.addingTimeInterval(-3_600)
        let thirtyDaysAgo = referenceDate.addingTimeInterval(-30 * 24 * 60 * 60)

        let staleMacro = Macro(
            name: "Alpha Stale Macro",
            keyboardShortcutScope: .global,
            runLogs: [
                MacroRunLog(startedAt: thirtyDaysAgo, durationSeconds: 0.4, succeeded: true, executedActionCount: 2)
            ]
        )
        let recentMacro = Macro(
            name: "Zeta Recent Macro",
            keyboardShortcutScope: .global,
            runLogs: [MacroRunLog(startedAt: oneHourAgo, durationSeconds: 0.4, succeeded: true, executedActionCount: 2)]
        )

        let recentBonus = QuickLauncherMatcher.frecencyBonus(for: recentMacro.runLogs, referenceDate: referenceDate)
        let staleBonus = QuickLauncherMatcher.frecencyBonus(for: staleMacro.runLogs, referenceDate: referenceDate)
        XCTAssertGreaterThan(recentBonus, staleBonus)

        let results = QuickLauncherMatcher.match(
            query: "",
            in: [staleMacro, recentMacro],
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(results.map(\.macro.id), [recentMacro.id, staleMacro.id])
    }

    func testFrecencyBreaksTiesAndStaysBelowContextBonus() {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let oneRunLogs = [
            MacroRunLog(
                startedAt: referenceDate.addingTimeInterval(-60), durationSeconds: 0.2, succeeded: true,
                executedActionCount: 1)
        ]
        let frequentLogs = (0..<25).map { idx in
            MacroRunLog(
                startedAt: referenceDate.addingTimeInterval(TimeInterval(-idx * 60)),
                durationSeconds: 0.2,
                succeeded: true,
                executedActionCount: 1
            )
        }

        let frequentBonus = QuickLauncherMatcher.frecencyBonus(for: frequentLogs, referenceDate: referenceDate)
        let singleBonus = QuickLauncherMatcher.frecencyBonus(for: oneRunLogs, referenceDate: referenceDate)
        XCTAssertGreaterThan(frequentBonus, singleBonus)
        XCTAssertLessThanOrEqual(frequentBonus, QuickLauncherMatcher.maxFrecencyBonus)
        XCTAssertLessThan(QuickLauncherMatcher.maxFrecencyBonus, 40)

        let lessFrequent = Macro(
            name: "Alpha Build",
            keyboardShortcutScope: .global,
            runLogs: oneRunLogs
        )
        let moreFrequent = Macro(
            name: "Zeta Build",
            keyboardShortcut: Keystroke(key: .b, modifiers: [.command, .shift]),
            keyboardShortcutScope: .global,
            runLogs: frequentLogs
        )
        let activeContextMacro = Macro(
            name: "Xcode Context Only",
            keyboardShortcutScope: .app(bundleID: "com.apple.dt.Xcode", appName: "Xcode")
        )

        // Breaks equal fuzzy text score ties ("build" matches both as word-boundary substring)
        let tiedText = QuickLauncherMatcher.match(
            query: "build",
            in: [lessFrequent, moreFrequent],
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(tiedText.map(\.macro.id), [moreFrequent.id, lessFrequent.id])

        // Active context (40) still outranks a frequently used global macro with a shortcut (10 + <=28)
        let emptyInXcode = QuickLauncherMatcher.match(
            query: "",
            in: [moreFrequent, activeContextMacro],
            activeAppBundleID: "com.apple.dt.Xcode",
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(emptyInXcode.first?.macro.id, activeContextMacro.id)

        // Exact text match (200) still outranks a prefix match (150) even with max frecency
        let exactNoRuns = Macro(name: "Deploy", keyboardShortcutScope: .global)
        let prefixFrequent = Macro(name: "Deploy Staging", keyboardShortcutScope: .global, runLogs: frequentLogs)
        let deployResults = QuickLauncherMatcher.match(
            query: "deploy",
            in: [prefixFrequent, exactNoRuns],
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            referenceDate: referenceDate
        )
        XCTAssertEqual(deployResults.map(\.macro.id), [exactNoRuns.id, prefixFrequent.id])
    }

    func testFrecencyClampsFutureTimestamps() {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let futureDate = referenceDate.addingTimeInterval(365 * 24 * 60 * 60)

        let nowLog = [
            MacroRunLog(startedAt: referenceDate, durationSeconds: 0.1, succeeded: true, executedActionCount: 1)
        ]
        let futureLog = [
            MacroRunLog(startedAt: futureDate, durationSeconds: 0.1, succeeded: true, executedActionCount: 1)
        ]

        let nowBonus = QuickLauncherMatcher.frecencyBonus(for: nowLog, referenceDate: referenceDate)
        let futureBonus = QuickLauncherMatcher.frecencyBonus(for: futureLog, referenceDate: referenceDate)
        XCTAssertEqual(futureBonus, nowBonus)
        XCTAssertLessThanOrEqual(futureBonus, QuickLauncherMatcher.maxFrecencyBonus)
    }

    func testScopeFiltersAllCurrentContextAndGlobal() {
        let globalMacro = Macro(name: "Global Date", keyboardShortcutScope: .global)
        let safariMacro = Macro(
            name: "Safari Reader",
            keyboardShortcutScope: .app(bundleID: "com.apple.Safari", appName: "Safari")
        )
        let githubMacro = Macro(
            name: "GitHub Review",
            keyboardShortcutScope: .website(host: "github.com")
        )
        let notesMacro = Macro(
            name: "Notes Template",
            keyboardShortcutScope: .app(bundleID: "com.apple.Notes", appName: "Notes")
        )
        let corpus = [globalMacro, safariMacro, githubMacro, notesMacro]

        let allResults = QuickLauncherMatcher.match(
            query: "",
            in: corpus,
            activeAppBundleID: "com.apple.Safari",
            activeWebsiteHost: "github.com",
            scopeFilter: .all
        )
        XCTAssertEqual(allResults.count, 4)

        let currentContextResults = QuickLauncherMatcher.match(
            query: "",
            in: corpus,
            activeAppBundleID: "com.apple.Safari",
            activeWebsiteHost: "github.com",
            scopeFilter: .currentContext
        )
        XCTAssertEqual(Set(currentContextResults.map(\.macro.id)), Set([safariMacro.id, githubMacro.id]))

        let emptyContextResults = QuickLauncherMatcher.match(
            query: "",
            in: corpus,
            activeAppBundleID: nil,
            activeWebsiteHost: nil,
            scopeFilter: .currentContext
        )
        XCTAssertTrue(emptyContextResults.isEmpty)

        let globalResults = QuickLauncherMatcher.match(
            query: "",
            in: corpus,
            activeAppBundleID: "com.apple.Safari",
            activeWebsiteHost: "github.com",
            scopeFilter: .global
        )
        XCTAssertEqual(globalResults.map(\.macro.id), [globalMacro.id])
    }

    func testMatchPerformance500Macros() {
        let macros = Self.makeSyntheticMacros(count: 500)
        measure {
            let results = QuickLauncherMatcher.match(
                query: "fmt",
                in: macros,
                activeAppBundleID: "com.apple.dt.Xcode",
                activeWebsiteHost: "linear.app"
            )
            XCTAssertFalse(results.isEmpty)
        }
    }

    func testMatchPerformance2000Macros() {
        let macros = Self.makeSyntheticMacros(count: 2_000)
        measure {
            let results = QuickLauncherMatcher.match(
                query: "fmt",
                in: macros,
                activeAppBundleID: "com.apple.dt.Xcode",
                activeWebsiteHost: "linear.app"
            )
            XCTAssertFalse(results.isEmpty)
        }
    }

    // MARK: - Helpers

    private static func makeSyntheticMacros(count: Int) -> [Macro] {
        let keys: [KeyCode] = [.a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p]
        let scopes: [ShortcutScope] = [
            .global,
            .app(bundleID: "com.apple.dt.Xcode", appName: "Xcode"),
            .app(bundleID: "com.apple.Notes", appName: "Notes"),
            .website(host: "linear.app"),
            .website(host: "github.com")
        ]
        let templates = [
            "Format Swift File",
            "Insert Meeting Template",
            "Deploy Feature Branch",
            "Open Pull Request",
            "Filter Metrics Table"
        ]

        return (0..<count).map { idx in
            let template = templates[idx % templates.count]
            let shortcut: Keystroke? =
                idx.isMultiple(of: 2)
                ? Keystroke(key: keys[idx % keys.count], modifiers: [.control, .option, .command])
                : nil
            return Macro(
                name: "\(template) #\(idx)",
                keyboardShortcut: shortcut,
                keyboardShortcutScope: scopes[idx % scopes.count]
            )
        }
    }

    /// Reference implementation mirroring the original Array(query) / Array(target) algorithm
    /// to verify zero scoring or ordering drift.
    private static func referenceMatch(
        query: String,
        in macros: [Macro],
        activeAppBundleID: String?,
        activeWebsiteHost: String?
    ) -> [QuickLauncherResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let results: [QuickLauncherResult] = macros.compactMap { macro in
            let contextMatch =
                !macro.keyboardShortcutScope.isGlobal
                && macro.keyboardShortcutScope.matchesContext(
                    activeAppBundleID: activeAppBundleID,
                    activeWebsiteHost: activeWebsiteHost
                )
            let contextBonus = contextMatch ? 40 : 0

            if trimmed.isEmpty {
                return QuickLauncherResult(
                    macro: macro,
                    score: contextBonus + (macro.keyboardShortcut != nil ? 10 : 0),
                    matchesCurrentContext: contextMatch
                )
            }

            let nameScore = referenceFuzzyScore(query: trimmed, target: macro.name.lowercased())
            let hotkeyScore =
                macro.keyboardShortcut.map {
                    referenceFuzzyScore(query: trimmed, target: $0.displayString.lowercased())
                } ?? 0
            let scopeScore =
                referenceFuzzyScore(query: trimmed, target: macro.keyboardShortcutScope.displayName.lowercased()) / 2

            let bestTextScore = max(nameScore, hotkeyScore, scopeScore)
            guard bestTextScore > 0 else { return nil }

            return QuickLauncherResult(
                macro: macro,
                score: bestTextScore + contextBonus,
                matchesCurrentContext: contextMatch
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.matchesCurrentContext != rhs.matchesCurrentContext {
                return lhs.matchesCurrentContext
            }
            return lhs.macro.name.localizedCaseInsensitiveCompare(rhs.macro.name) == .orderedAscending
        }
    }

    private static func referenceFuzzyScore(query: String, target: String) -> Int {
        guard !query.isEmpty, !target.isEmpty else { return 0 }
        if target == query { return 200 }
        if target.hasPrefix(query) { return 150 }

        var score = 0
        if target.contains(query) {
            score = 100
        }

        let qChars = Array(query)
        let tChars = Array(target)
        var qIdx = 0
        var prevMatchIdx = -2
        var subseqScore = 0

        for (tIdx, ch) in tChars.enumerated() where qIdx < qChars.count {
            if ch == qChars[qIdx] {
                subseqScore += 10
                if tIdx == prevMatchIdx + 1 {
                    subseqScore += 8
                }
                if tIdx == 0 || tChars[tIdx - 1] == " " || tChars[tIdx - 1] == "-" || tChars[tIdx - 1] == "_" {
                    subseqScore += 12
                }
                prevMatchIdx = tIdx
                qIdx += 1
            }
        }

        if qIdx == qChars.count {
            return max(score, subseqScore)
        }
        return score
    }
}
