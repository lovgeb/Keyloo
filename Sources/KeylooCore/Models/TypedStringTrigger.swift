import Foundation

/// Configuration for triggering a macro by typing a short text abbreviation.
public struct TypedStringTrigger: Codable, Hashable, Sendable {
    public static let minNonWhitespaceLength: Int = 2
    public static let maxLength: Int = 64

    public var keyword: String
    public var scope: ShortcutScope
    public var isCaseSensitive: Bool
    public var autoDelete: Bool

    private enum CodingKeys: String, CodingKey {
        case keyword
        case scope
        case isCaseSensitive
        case autoDelete
    }

    public init(
        keyword: String,
        scope: ShortcutScope = .global,
        isCaseSensitive: Bool = false,
        autoDelete: Bool = true
    ) {
        self.keyword = keyword
        self.scope = scope
        self.isCaseSensitive = isCaseSensitive
        self.autoDelete = autoDelete
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.keyword = try container.decode(String.self, forKey: .keyword)
        self.scope = try container.decodeIfPresent(ShortcutScope.self, forKey: .scope) ?? .global
        self.isCaseSensitive = try container.decodeIfPresent(Bool.self, forKey: .isCaseSensitive) ?? false
        self.autoDelete = try container.decodeIfPresent(Bool.self, forKey: .autoDelete) ?? true
    }

    /// Number of non-whitespace characters in `keyword`.
    public var nonWhitespaceCount: Int {
        keyword.reduce(0) { count, character in
            character.isWhitespace ? count : count + 1
        }
    }

    /// Whether `keyword` meets length and character requirements to be actively matched.
    public var isValid: Bool {
        nonWhitespaceCount >= Self.minNonWhitespaceLength
            && keyword.count <= Self.maxLength
            && !keyword.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Keyword normalized according to `isCaseSensitive`.
    public var normalizedKeyword: String {
        isCaseSensitive ? keyword : keyword.lowercased()
    }

    /// Number of characters to erase via synthetic backspaces when `autoDelete` is enabled.
    public var deletionCount: Int {
        keyword.count
    }
}

/// Validation and conflict diagnostics for a `TypedStringTrigger`.
public enum TypedStringTriggerConflict: Equatable, Sendable {
    case tooShort(minimumNonWhitespace: Int)
    case tooLong(maximumLength: Int)
    case duplicateMacro(macroName: String, scopeName: String)
    case suffixConflict(macroName: String, otherKeyword: String, scopeName: String)
    case prefixConflict(macroName: String, otherKeyword: String, scopeName: String)

    public var message: String {
        switch self {
        case .tooShort(let minimum):
            return "Typed string trigger must include at least \(minimum) non-whitespace characters."
        case .tooLong(let maximum):
            return "Typed string trigger cannot exceed \(maximum) characters."
        case .duplicateMacro(let macroName, let scopeName):
            return "Already used by \"\(macroName)\" (\(scopeName))."
        case .suffixConflict(let macroName, let otherKeyword, let scopeName):
            return "Suffix overlaps with \"\(otherKeyword)\" on \"\(macroName)\" (\(scopeName))."
        case .prefixConflict(let macroName, let otherKeyword, let scopeName):
            return "Prefix overlaps with \"\(otherKeyword)\" on \"\(macroName)\" (\(scopeName))."
        }
    }

    public var isSevere: Bool {
        switch self {
        case .tooShort, .tooLong, .duplicateMacro:
            return true
        case .suffixConflict, .prefixConflict:
            return false
        }
    }
}

/// Validates typed string trigger keywords and detects duplicates, suffix overlaps, and prefix overlaps
/// within the same `ShortcutScope` bucket.
public enum TypedStringTriggerValidator {
    public static func validate(
        _ trigger: TypedStringTrigger,
        forMacroID macroID: UUID?,
        against macros: [Macro]
    ) -> [TypedStringTriggerConflict] {
        var conflicts: [TypedStringTriggerConflict] = []

        if trigger.nonWhitespaceCount < TypedStringTrigger.minNonWhitespaceLength {
            conflicts.append(.tooShort(minimumNonWhitespace: TypedStringTrigger.minNonWhitespaceLength))
        }
        if trigger.keyword.count > TypedStringTrigger.maxLength {
            conflicts.append(.tooLong(maximumLength: TypedStringTrigger.maxLength))
        }

        guard trigger.isValid else {
            return conflicts
        }

        let targetBucket = trigger.scope.bucketKey

        for macro in macros {
            if let macroID, macro.id == macroID { continue }
            guard let existing = macro.typedStringTrigger, existing.isValid else { continue }
            guard existing.scope.bucketKey == targetBucket else { continue }

            let bothCaseSensitive = trigger.isCaseSensitive && existing.isCaseSensitive
            let lhs = bothCaseSensitive ? trigger.keyword : trigger.keyword.lowercased()
            let rhs = bothCaseSensitive ? existing.keyword : existing.keyword.lowercased()

            if lhs == rhs {
                conflicts.append(
                    .duplicateMacro(
                        macroName: macro.name,
                        scopeName: existing.scope.displayName
                    )
                )
            } else {
                if lhs.hasSuffix(rhs) || rhs.hasSuffix(lhs) {
                    conflicts.append(
                        .suffixConflict(
                            macroName: macro.name,
                            otherKeyword: existing.keyword,
                            scopeName: existing.scope.displayName
                        )
                    )
                }
                if lhs.hasPrefix(rhs) || rhs.hasPrefix(lhs) {
                    conflicts.append(
                        .prefixConflict(
                            macroName: macro.name,
                            otherKeyword: existing.keyword,
                            scopeName: existing.scope.displayName
                        )
                    )
                }
            }
        }

        return conflicts
    }
}
