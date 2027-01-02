import Foundation

public enum QuickLauncherContextMatchKind: Equatable, Sendable {
    case none
    case app
    case website

    public var badgeTitle: String? {
        switch self {
        case .none:
            return nil
        case .app:
            return "CURRENT APP"
        case .website:
            return "CURRENT SITE"
        }
    }
}

public struct QuickLauncherContext: Equatable, Sendable {
    public var activeApp: AppReference?
    public var activeWebsiteHost: String?

    public init(activeApp: AppReference? = nil, activeWebsiteHost: String? = nil) {
        self.activeApp = activeApp
        self.activeWebsiteHost = activeWebsiteHost
    }

    public static let empty = QuickLauncherContext(activeApp: nil, activeWebsiteHost: nil)

    /// Resolves external app and website context when a floating panel opens.
    /// Clears context to `.empty` whenever `frontmostApp` is `nil` or matches `selfBundleID`.
    public static func resolve(
        frontmostApp: AppReference?,
        selfBundleID: String?,
        cachedWebsiteHost: String?
    ) -> QuickLauncherContext {
        guard let frontmostApp = frontmostApp else {
            return .empty
        }
        if let selfBundleID = selfBundleID,
            !selfBundleID.isEmpty,
            frontmostApp.bundleID.caseInsensitiveCompare(selfBundleID) == .orderedSame
        {
            return .empty
        }
        return QuickLauncherContext(
            activeApp: frontmostApp,
            activeWebsiteHost: cachedWebsiteHost
        )
    }
}

public struct QuickLauncherResult: Identifiable, Equatable, Sendable {
    public var id: UUID { macro.id }
    public var macro: Macro
    public var score: Int
    public var contextMatchKind: QuickLauncherContextMatchKind

    public var matchesCurrentContext: Bool {
        contextMatchKind != .none
    }

    public init(macro: Macro, score: Int, contextMatchKind: QuickLauncherContextMatchKind) {
        self.macro = macro
        self.score = score
        self.contextMatchKind = contextMatchKind
    }

    public init(macro: Macro, score: Int, matchesCurrentContext: Bool) {
        self.macro = macro
        self.score = score
        if matchesCurrentContext {
            switch macro.keyboardShortcutScope {
            case .app:
                self.contextMatchKind = .app
            case .website:
                self.contextMatchKind = .website
            case .global:
                self.contextMatchKind = .none
            }
        } else {
            self.contextMatchKind = .none
        }
    }
}

public enum QuickLauncherMatcher {
    public static func match(
        query: String,
        in macros: [Macro],
        activeAppBundleID: String?,
        activeWebsiteHost: String?
    ) -> [QuickLauncherResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queryChars: [Character] = trimmed.isEmpty ? [] : Array(trimmed)

        let results: [QuickLauncherResult] = macros.compactMap { macro in
            let contextMatchKind: QuickLauncherContextMatchKind
            if !macro.keyboardShortcutScope.isGlobal
                && macro.keyboardShortcutScope.matchesContext(
                    activeAppBundleID: activeAppBundleID,
                    activeWebsiteHost: activeWebsiteHost
                )
            {
                switch macro.keyboardShortcutScope {
                case .app:
                    contextMatchKind = .app
                case .website:
                    contextMatchKind = .website
                case .global:
                    contextMatchKind = .none
                }
            } else {
                contextMatchKind = .none
            }
            let contextBonus = contextMatchKind != .none ? 40 : 0

            if trimmed.isEmpty {
                return QuickLauncherResult(
                    macro: macro,
                    score: contextBonus + (macro.keyboardShortcut != nil ? 10 : 0),
                    contextMatchKind: contextMatchKind
                )
            }

            let nameScore = fuzzyScore(query: trimmed, queryChars: queryChars, target: macro.name.lowercased())
            let hotkeyScore =
                macro.keyboardShortcut.map {
                    fuzzyScore(query: trimmed, queryChars: queryChars, target: $0.displayString.lowercased())
                } ?? 0
            let scopeScore =
                fuzzyScore(
                    query: trimmed, queryChars: queryChars, target: macro.keyboardShortcutScope.displayName.lowercased()
                ) / 2

            let bestTextScore = max(nameScore, hotkeyScore, scopeScore)
            guard bestTextScore > 0 else { return nil }

            return QuickLauncherResult(
                macro: macro,
                score: bestTextScore + contextBonus,
                contextMatchKind: contextMatchKind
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

    public enum SelectionDirection: Equatable, Sendable {
        case up
        case down
    }

    /// Clamps a selection index to valid bounds for the given result count (or `0` when empty).
    public static func clampedSelectionIndex(_ index: Int, resultCount: Int) -> Int {
        guard resultCount > 0 else { return 0 }
        return min(max(index, 0), resultCount - 1)
    }

    /// Advances the selection index up or down with wrap-around, returning `0` when there are no results.
    public static func nextSelectionIndex(
        from currentIndex: Int,
        direction: SelectionDirection,
        resultCount: Int
    ) -> Int {
        guard resultCount > 0 else { return 0 }
        let clamped = clampedSelectionIndex(currentIndex, resultCount: resultCount)
        switch direction {
        case .down:
            return (clamped + 1) % resultCount
        case .up:
            return (clamped - 1 + resultCount) % resultCount
        }
    }

    /// Formats a VoiceOver announcement describing the selected result's name, list position, and optional shortcut.
    public static func selectionAnnouncement(
        for results: [QuickLauncherResult],
        selectedIndex: Int
    ) -> String? {
        guard selectedIndex >= 0, selectedIndex < results.count else { return nil }
        let macro = results[selectedIndex].macro
        let position = "\(selectedIndex + 1) of \(results.count)"
        if let shortcut = macro.keyboardShortcut {
            return "\(macro.name), \(position), shortcut \(shortcut.displayString)"
        }
        return "\(macro.name), \(position)"
    }

    /// Formats a VoiceOver announcement summarizing the filtered search result count or empty state.
    public static func searchResultsAnnouncement(
        resultCount: Int,
        totalMacroCount: Int
    ) -> String {
        if resultCount <= 0 {
            return totalMacroCount == 0 ? "No macros yet" : "No matching macros"
        }
        if resultCount == 1 {
            return "1 matching macro"
        }
        return "\(resultCount) matching macros"
    }

    /// Simple prefix + substring + word-boundary + subsequence fuzzy scorer.
    private static func fuzzyScore(query: String, queryChars: [Character], target: String) -> Int {
        guard !queryChars.isEmpty, !target.isEmpty else { return 0 }
        if target == query { return 200 }
        if target.hasPrefix(query) { return 150 }

        var score = 0
        if target.contains(query) {
            score = 100
        }

        // Subsequence match with word-boundary & adjacency bonuses
        var qIdx = 0
        var prevMatchIdx = -2
        var subseqScore = 0
        var tIdx = 0
        var prevChar: Character?

        for ch in target {
            if ch == queryChars[qIdx] {
                subseqScore += 10
                if tIdx == prevMatchIdx + 1 {
                    subseqScore += 8
                }
                if tIdx == 0 || prevChar == " " || prevChar == "-" || prevChar == "_" {
                    subseqScore += 12
                }
                prevMatchIdx = tIdx
                qIdx += 1
                if qIdx == queryChars.count {
                    break
                }
            }
            prevChar = ch
            tIdx += 1
        }

        if qIdx == queryChars.count {
            return max(score, subseqScore)
        }
        return score
    }
}
