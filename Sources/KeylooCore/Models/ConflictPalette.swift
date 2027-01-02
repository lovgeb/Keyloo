import Foundation

/// An item displayed in the floating Conflict Palette when multiple macros share a triggered hotkey.
public struct ConflictPaletteEntry: Identifiable, Equatable, Sendable {
    public var id: UUID { macro.id }
    public let macro: Macro
    /// Unique single-character uppercase trigger key (`"A"`–`"Z"` or `"1"`–`"9"`), or `nil` if exhausted.
    public let triggerKey: String?
    /// 0-based character offset in `macro.name` matching `triggerKey`, when derived from the macro's name.
    public let highlightedCharacterOffset: Int?

    public init(macro: Macro, triggerKey: String?, highlightedCharacterOffset: Int? = nil) {
        self.macro = macro
        self.triggerKey = triggerKey
        self.highlightedCharacterOffset = highlightedCharacterOffset
    }
}

/// Deterministically assigns unique single-character trigger keys to tied macros
/// (case-insensitive first distinguishing letter from each macro's name, with `1`–`9` numeric fallbacks).
public enum ConflictPaletteAllocator {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let numericFallbacks = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]

    public static func assignTriggerKeys(to macros: [Macro]) -> [ConflictPaletteEntry] {
        var usedKeys = Set<String>()
        var entries: [ConflictPaletteEntry] = []
        entries.reserveCapacity(macros.count)

        for macro in macros {
            let assignment = allocateKey(for: macro.name, usedKeys: &usedKeys)
            entries.append(
                ConflictPaletteEntry(
                    macro: macro,
                    triggerKey: assignment?.key,
                    highlightedCharacterOffset: assignment?.offset
                )
            )
        }

        return entries
    }

    /// Resolves the typed character for a Conflict Palette key press, preferring the active
    /// keyboard layout's `charactersIgnoringModifiers` and falling back to the physical ANSI
    /// keycode mapping only when `charactersIgnoringModifiers` is `nil` or empty.
    public static func resolvedCharacter(
        charactersIgnoringModifiers: String?,
        keyCode: UInt16
    ) -> String? {
        if let charactersIgnoringModifiers, !charactersIgnoringModifiers.isEmpty {
            return charactersIgnoringModifiers
        }
        return KeyCode(keyCode: keyCode)?.character(withShift: false)
    }

    /// Resolves a single typed character (letter or digit `1`–`9`) to a matching entry.
    /// Matches an entry's assigned `triggerKey` first (case-insensitive), then falls back
    /// to 1-based positional lookup for digits `1`–`9` when no entry owns that digit trigger.
    public static func entry(
        matchingCharacter rawCharacter: String,
        in entries: [ConflictPaletteEntry]
    ) -> ConflictPaletteEntry? {
        let normalized =
            rawCharacter
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: posixLocale)
            .uppercased()
        guard normalized.count == 1 else { return nil }

        if let direct = entries.first(where: { $0.triggerKey == normalized }) {
            return direct
        }

        if let digit = Int(normalized), digit >= 1, digit <= 9 {
            let index = digit - 1
            if index < entries.count {
                return entries[index]
            }
        }

        return nil
    }

    private static func allocateKey(
        for name: String,
        usedKeys: inout Set<String>
    ) -> (key: String, offset: Int?)? {
        let characters = Array(name)

        // Pass 1: Prefer word-initial distinguishing letters (e.g. "Format Bold" / "Format Italic" -> F, I).
        for (offset, ch) in characters.enumerated() {
            let isWordStart = offset == 0 || isWordBoundary(characters[offset - 1])
            guard isWordStart,
                let letter = normalizedASCIILetter(from: ch),
                !usedKeys.contains(letter)
            else {
                continue
            }
            usedKeys.insert(letter)
            return (letter, offset)
        }

        // Pass 2: Any remaining unused ASCII letter in the macro name in left-to-right order.
        for (offset, ch) in characters.enumerated() {
            guard let letter = normalizedASCIILetter(from: ch),
                !usedKeys.contains(letter)
            else {
                continue
            }
            usedKeys.insert(letter)
            return (letter, offset)
        }

        // Pass 3: Numeric fallback 1 through 9.
        for digit in numericFallbacks where !usedKeys.contains(digit) {
            usedKeys.insert(digit)
            return (digit, nil)
        }

        return nil
    }

    private static func isWordBoundary(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        return character == "-" || character == "_" || character == "/" || character == "." || character == ":"
    }

    private static func normalizedASCIILetter(from character: Character) -> String? {
        let folded = String(character)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: posixLocale)
            .uppercased()
        for scalar in folded.unicodeScalars {
            if scalar.value >= 65 && scalar.value <= 90 {  // 'A'...'Z'
                return String(scalar)
            }
        }
        return nil
    }
}

/// Pure decision helper mapping a keyDown event in the Conflict Palette to a UI action.
public enum ConflictPaletteKeyAction: Equatable, Sendable {
    case dismiss
    case moveSelectionDown
    case moveSelectionUp
    case runSelected
    case runEntry(ConflictPaletteEntry)
    /// Consume the key event without performing an action (prevents AppKit system beeps).
    case consume
    /// Leave the key event unhandled so AppKit processes focus navigation or system shortcuts.
    case passThrough

    public static func evaluate(
        keyCode: UInt16,
        modifiers: ModifierFlags,
        charactersIgnoringModifiers: String?,
        isARepeat: Bool = false,
        triggeredKeystroke: Keystroke?,
        entries: [ConflictPaletteEntry]
    ) -> ConflictPaletteKeyAction {
        if keyCode == KeyCode.escape.virtualKeyCode {
            return .dismiss
        }

        if let triggeredKeystroke,
            let pressedKey = KeyCode(keyCode: keyCode),
            triggeredKeystroke.matches(Keystroke(key: pressedKey, modifiers: modifiers))
        {
            return isARepeat ? .consume : .dismiss
        }

        if keyCode == KeyCode.tab.virtualKeyCode {
            return .passThrough
        }

        guard !modifiers.hasNonShiftModifier else {
            return .passThrough
        }

        switch keyCode {
        case KeyCode.downArrow.virtualKeyCode:
            return .moveSelectionDown
        case KeyCode.upArrow.virtualKeyCode:
            return .moveSelectionUp
        case KeyCode.return.virtualKeyCode, KeyCode.keypadEnter.virtualKeyCode, KeyCode.space.virtualKeyCode:
            return .runSelected
        default:
            let character = ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: charactersIgnoringModifiers,
                keyCode: keyCode
            )
            if let character,
                !character.isEmpty,
                let matched = ConflictPaletteAllocator.entry(matchingCharacter: character, in: entries)
            {
                return .runEntry(matched)
            }
            return .consume
        }
    }
}
