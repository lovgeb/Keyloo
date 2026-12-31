import Foundation

public struct QuickLauncherResult: Identifiable, Equatable, Sendable {
    public var id: UUID { macro.id }
    public var macro: Macro
    public var score: Int
    public var matchesCurrentContext: Bool

    public init(macro: Macro, score: Int, matchesCurrentContext: Bool) {
        self.macro = macro
        self.score = score
        self.matchesCurrentContext = matchesCurrentContext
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
            let contextMatch = !macro.keyboardShortcutScope.isGlobal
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

            let nameScore = fuzzyScore(query: trimmed, queryChars: queryChars, target: macro.name.lowercased())
            let hotkeyScore = macro.keyboardShortcut.map {
                fuzzyScore(query: trimmed, queryChars: queryChars, target: $0.displayString.lowercased())
            } ?? 0
            let scopeScore = fuzzyScore(query: trimmed, queryChars: queryChars, target: macro.keyboardShortcutScope.displayName.lowercased()) / 2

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

    /// Clamps a selection index to valid bounds for the given result count (or `0` when empty).
    public static func clampedSelectionIndex(_ index: Int, resultCount: Int) -> Int {
        guard resultCount > 0 else { return 0 }
        return min(max(index, 0), resultCount - 1)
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
        var prevChar: Character? = nil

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
