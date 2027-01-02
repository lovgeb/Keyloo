import CoreGraphics
import Foundation

public struct ModifierFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let control = ModifierFlags(rawValue: 1 << 0)
    public static let option = ModifierFlags(rawValue: 1 << 1)
    public static let shift = ModifierFlags(rawValue: 1 << 2)
    public static let command = ModifierFlags(rawValue: 1 << 3)
    public static let function = ModifierFlags(rawValue: 1 << 4)

    public init(cgEventFlags flags: CGEventFlags) {
        var result: ModifierFlags = []
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskSecondaryFn) { result.insert(.function) }
        self = result
    }

    public var cgEventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.command) { flags.insert(.maskCommand) }
        if contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    /// Standard macOS modifier ordering: ⌃⌥⇧⌘ (plus fn if set).
    public var displaySymbols: String {
        var s = ""
        if contains(.function) { s += "fn" }
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }

    /// Flags relevant to hotkey matching (ignores fn on arrows/function keys unless explicit).
    public var hotkeyComparable: ModifierFlags {
        self.intersection([.control, .option, .shift, .command])
    }

    public var hasNonShiftModifier: Bool {
        contains(.command) || contains(.option) || contains(.control)
    }
}

public struct NormalizedKeystroke: Hashable, Sendable {
    public let key: KeyCode
    public let modifiers: ModifierFlags

    public init(_ keystroke: Keystroke) {
        self.key = keystroke.key
        self.modifiers = keystroke.modifiers.hotkeyComparable
    }

    public init(key: KeyCode, modifiers: ModifierFlags = []) {
        self.key = key
        self.modifiers = modifiers.hotkeyComparable
    }
}

public struct Keystroke: Codable, Hashable, Sendable {
    public var key: KeyCode
    public var modifiers: ModifierFlags

    public init(key: KeyCode, modifiers: ModifierFlags = []) {
        self.key = key
        self.modifiers = modifiers
    }

    public var displayString: String {
        modifiers.displaySymbols + key.displaySymbol
    }

    public var normalized: NormalizedKeystroke {
        NormalizedKeystroke(self)
    }

    public func matches(_ other: Keystroke) -> Bool {
        key == other.key && modifiers.hotkeyComparable == other.modifiers.hotkeyComparable
    }
}

/// Capture behavior mode for `HotkeyRecorderView` and `HotkeyCaptureAction`.
public enum HotkeyRecorderMode: Equatable, Sendable {
    /// Optional shortcut binding: shows Clear button when set; unmodified Escape cancels and unmodified Delete clears.
    case clearableShortcut
    /// Required keystroke binding (e.g. Press Key steps): hides Clear button and records unmodified Escape and Delete.
    case requiredKeystroke
}

/// Pure decision helper mapping a keyDown event during hotkey capture to a recorder action.
public enum HotkeyCaptureAction: Equatable, Sendable {
    /// Cancel capture and pass the event through to AppKit (e.g., Tab / Shift+Tab focus navigation).
    case cancelAndPassThrough
    /// Cancel capture and consume the event (e.g., unmodified Escape).
    case cancel
    /// Clear the bound hotkey, stop capture, and consume the event (e.g., unmodified Delete).
    case clear
    /// Record the captured keystroke, stop capture, and consume the event.
    case record(Keystroke)
    /// Ignore an unrecognized key code while remaining in capture mode.
    case ignore

    public static func evaluate(
        keyCode: UInt16,
        modifiers: ModifierFlags,
        allowsClear: Bool = true
    ) -> HotkeyCaptureAction {
        if keyCode == KeyCode.tab.virtualKeyCode && !modifiers.hasNonShiftModifier {
            return .cancelAndPassThrough
        }
        if keyCode == KeyCode.escape.virtualKeyCode && modifiers.hotkeyComparable.isEmpty {
            return .cancel
        }
        if allowsClear && keyCode == KeyCode.delete.virtualKeyCode && modifiers.hotkeyComparable.isEmpty {
            return .clear
        }
        if let key = KeyCode(keyCode: keyCode) {
            return .record(Keystroke(key: key, modifiers: modifiers))
        }
        return .ignore
    }

    public static func evaluate(
        keyCode: UInt16,
        modifiers: ModifierFlags,
        mode: HotkeyRecorderMode
    ) -> HotkeyCaptureAction {
        switch mode {
        case .clearableShortcut:
            if keyCode == KeyCode.tab.virtualKeyCode && !modifiers.hasNonShiftModifier {
                return .cancelAndPassThrough
            }
            if keyCode == KeyCode.escape.virtualKeyCode && modifiers.hotkeyComparable.isEmpty {
                return .cancel
            }
            if keyCode == KeyCode.delete.virtualKeyCode && modifiers.hotkeyComparable.isEmpty {
                return .clear
            }
        case .requiredKeystroke:
            break
        }
        if let key = KeyCode(keyCode: keyCode) {
            return .record(Keystroke(key: key, modifiers: modifiers))
        }
        return .ignore
    }
}

public enum WebsiteHostValidationError: Error, Equatable, Sendable {
    case empty
    case containsWhitespace
    case schemeOnly
    case containsPort
    case invalidHost

    public var message: String {
        switch self {
        case .empty:
            return "Enter a website host such as github.com."
        case .containsWhitespace:
            return "Website hosts cannot contain spaces."
        case .schemeOnly:
            return "Enter a domain after the scheme, such as https://github.com."
        case .containsPort:
            return "Remove the port number (for example, use github.com instead of github.com:8080)."
        case .invalidHost:
            return "Enter a valid website host such as github.com."
        }
    }
}

public enum ShortcutScope: Codable, Hashable, Sendable {
    case global
    case app(bundleID: String, appName: String)
    case website(host: String)

    public var displayName: String {
        switch self {
        case .global:
            return "Everywhere"
        case .app(_, let appName):
            return appName
        case .website(let host):
            return Self.normalizeHost(host)
        }
    }

    public var isGlobal: Bool {
        if case .global = self { return true }
        return false
    }

    public static func normalizeHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let withoutScheme: String
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            withoutScheme = host
        } else {
            withoutScheme = trimmed.components(separatedBy: "/").first ?? trimmed
        }
        return withoutScheme.hasPrefix("www.") ? String(withoutScheme.dropFirst(4)) : withoutScheme
    }

    /// Validates and normalizes user-entered website host or URL input for `.website` scopes.
    /// Rejects empty results, whitespace, scheme-only strings, port numbers, and malformed hosts.
    public static func validateWebsiteHost(_ raw: String) -> Result<String, WebsiteHostValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.empty)
        }
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return .failure(.containsWhitespace)
        }

        let lowered = trimmed.lowercased()
        let extractedHost: String

        if lowered.contains("://") {
            guard let components = URLComponents(string: lowered) else {
                return .failure(authorityContainsPort(in: lowered) ? .containsPort : .invalidHost)
            }
            if components.port != nil {
                return .failure(.containsPort)
            }
            if components.user != nil || components.password != nil {
                return .failure(.invalidHost)
            }
            guard let host = components.host, !host.isEmpty else {
                return .failure(.schemeOnly)
            }
            extractedHost = host
        } else {
            if lowered.hasPrefix("/") {
                return .failure(.empty)
            }
            let authority = lowered.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            if authority.contains(":") {
                if authority.hasSuffix(":") && !authority.contains(".") {
                    return .failure(.schemeOnly)
                }
                return .failure(.containsPort)
            }
            guard let components = URLComponents(string: "https://\(lowered)") else {
                return .failure(.invalidHost)
            }
            if components.port != nil {
                return .failure(.containsPort)
            }
            if components.user != nil || components.password != nil {
                return .failure(.invalidHost)
            }
            guard let host = components.host, !host.isEmpty else {
                return .failure(.empty)
            }
            extractedHost = host
        }

        let normalized = extractedHost.hasPrefix("www.") ? String(extractedHost.dropFirst(4)) : extractedHost
        guard !normalized.isEmpty else {
            return .failure(.empty)
        }
        guard isValidHostLabelSequence(normalized) else {
            return .failure(.invalidHost)
        }
        return .success(normalized)
    }

    private static func authorityContainsPort(in loweredURL: String) -> Bool {
        guard let schemeRange = loweredURL.range(of: "://") else {
            return false
        }
        let remainder = loweredURL[schemeRange.upperBound...]
        let authority = remainder.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        return authority.contains(":")
    }

    private static func isValidHostLabelSequence(_ host: String) -> Bool {
        guard !host.isEmpty,
            host.count <= 253,
            !host.hasPrefix("."),
            !host.hasSuffix("."),
            !host.contains("..")
        else {
            return false
        }

        let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        for label in labels {
            guard !label.isEmpty,
                label.count <= 63,
                !label.hasPrefix("-"),
                !label.hasSuffix("-"),
                label.unicodeScalars.allSatisfy({ allowedChars.contains($0) })
            else {
                return false
            }
        }
        return true
    }

    /// Precedence rank: website (2) > app (1) > global (0).
    public var specificity: Int {
        switch self {
        case .global: return 0
        case .app: return 1
        case .website: return 2
        }
    }

    public func matchesContext(
        activeAppBundleID: String?,
        activeWebsiteHost: String?,
        isActiveWebsiteHostNormalized: Bool = false,
        normalizedTargetHost: String? = nil
    ) -> Bool {
        switch self {
        case .global:
            return true
        case .app(let bundleID, _):
            guard let active = activeAppBundleID else { return false }
            return active.caseInsensitiveCompare(bundleID) == .orderedSame
        case .website(let host):
            guard let activeHost = activeWebsiteHost, !activeHost.isEmpty else { return false }
            let target = normalizedTargetHost ?? Self.normalizeHost(host)
            let current = isActiveWebsiteHostNormalized ? activeHost : Self.normalizeHost(activeHost)
            guard !target.isEmpty, !current.isEmpty else { return false }
            return current == target || current.hasSuffix("." + target)
        }
    }

    /// Canonical bucket key matching `isSameBucket(as:)` for O(1) dictionary indexing.
    public var bucketKey: ShortcutScopeBucketKey {
        ShortcutScopeBucketKey(self)
    }

    /// True if two scopes overlap directly as identical conflict buckets.
    public func isSameBucket(as other: ShortcutScope) -> Bool {
        switch (self, other) {
        case (.global, .global):
            return true
        case (.app(let a, _), .app(let b, _)):
            return a.caseInsensitiveCompare(b) == .orderedSame
        case (.website(let a), .website(let b)):
            return Self.normalizeHost(a) == Self.normalizeHost(b)
        default:
            return false
        }
    }
}

/// Canonical `Hashable` scope bucket key matching `ShortcutScope.isSameBucket(as:)`.
public enum ShortcutScopeBucketKey: Hashable, Sendable {
    case global
    case app(normalizedBundleID: String)
    case website(normalizedHost: String)

    public init(_ scope: ShortcutScope) {
        switch scope {
        case .global:
            self = .global
        case .app(let bundleID, _):
            self = .app(normalizedBundleID: bundleID.lowercased())
        case .website(let host):
            self = .website(normalizedHost: ShortcutScope.normalizeHost(host))
        }
    }
}

/// Canonical `Hashable` conflict bucket combining a normalized keystroke with a scope bucket.
public struct HotkeyBucketKey: Hashable, Sendable {
    public let keystroke: NormalizedKeystroke
    public let scope: ShortcutScopeBucketKey

    public init(keystroke: Keystroke, scope: ShortcutScope) {
        self.keystroke = keystroke.normalized
        self.scope = scope.bucketKey
    }

    public init(keystroke: NormalizedKeystroke, scope: ShortcutScopeBucketKey) {
        self.keystroke = keystroke
        self.scope = scope
    }
}

public enum HotkeyConflict: Equatable, Sendable {
    case missingModifiers(character: String)
    case duplicateMacro(macroName: String, scopeName: String, macroID: UUID? = nil)
    case reservedGlobalAction(actionName: String)

    public var message: String {
        switch self {
        case .missingModifiers(let character):
            return "Heads up: this hotkey won't let you type \"\(character)\" while active."
        case .duplicateMacro(let macroName, let scopeName, _):
            return "Already used by \"\(macroName)\" (\(scopeName))."
        case .reservedGlobalAction(let actionName):
            return "Already assigned to \(actionName)."
        }
    }

    public var isSevere: Bool {
        switch self {
        case .missingModifiers: return false
        case .duplicateMacro, .reservedGlobalAction: return true
        }
    }
}

public enum HotkeyValidator {
    internal static func missingModifierConflict(for keystroke: Keystroke) -> HotkeyConflict? {
        guard !keystroke.modifiers.hasNonShiftModifier,
            let char = keystroke.key.character(withShift: keystroke.modifiers.contains(.shift))
        else {
            return nil
        }
        let trimmed = char == " " ? "Space" : char
        return .missingModifiers(character: trimmed)
    }

    public static func validate(
        _ keystroke: Keystroke,
        scope: ShortcutScope,
        forMacroID macroID: UUID?,
        against macros: [Macro],
        globalActions: [(name: String, keystroke: Keystroke)]
    ) -> [HotkeyConflict] {
        var conflicts: [HotkeyConflict] = []

        if let missingModifier = missingModifierConflict(for: keystroke) {
            conflicts.append(missingModifier)
        }

        for reserved in globalActions where reserved.keystroke.matches(keystroke) {
            conflicts.append(.reservedGlobalAction(actionName: reserved.name))
        }

        for macro in macros {
            if let macroID = macroID, macro.id == macroID { continue }
            guard let existing = macro.keyboardShortcut else { continue }
            if existing.matches(keystroke) && macro.keyboardShortcutScope.isSameBucket(as: scope) {
                conflicts.append(
                    .duplicateMacro(
                        macroName: macro.name,
                        scopeName: macro.keyboardShortcutScope.displayName,
                        macroID: macro.id
                    )
                )
            }
        }

        return conflicts
    }

    /// Validates a global Keyloo action hotkey against missing modifiers, other global actions,
    /// and all user macros (across global, app, and website scopes) that it would shadow.
    public static func validateGlobalAction(
        _ keystroke: Keystroke,
        actionName: String,
        against macros: [Macro],
        globalActions: [(name: String, keystroke: Keystroke)]
    ) -> [HotkeyConflict] {
        var conflicts: [HotkeyConflict] = []

        if let missingModifier = missingModifierConflict(for: keystroke) {
            conflicts.append(missingModifier)
        }

        for reserved in globalActions where reserved.name != actionName && reserved.keystroke.matches(keystroke) {
            conflicts.append(.reservedGlobalAction(actionName: reserved.name))
        }

        for macro in macros {
            guard let existing = macro.keyboardShortcut, existing.matches(keystroke) else { continue }
            conflicts.append(
                .duplicateMacro(
                    macroName: macro.name,
                    scopeName: macro.keyboardShortcutScope.displayName,
                    macroID: macro.id
                )
            )
        }

        return conflicts
    }

    /// Resolves all macros tied at the highest matching scope specificity for a keystroke
    /// in the current context, preserving insertion order.
    public static func resolveMacros(
        for keystroke: Keystroke,
        in macros: [Macro],
        activeAppBundleID: String?,
        activeWebsiteHost: String?
    ) -> [Macro] {
        let normalizedKey = keystroke.normalized
        var cachedNormalizedActiveHost: String?
        var hasNormalizedActiveHost = false
        var bestMatches: [Macro] = []
        var bestSpecificity = -1

        for macro in macros {
            guard let shortcut = macro.keyboardShortcut,
                shortcut.normalized == normalizedKey
            else {
                continue
            }

            let specificity = macro.keyboardShortcutScope.specificity
            if specificity < bestSpecificity {
                continue
            }

            let matches: Bool
            if case .website = macro.keyboardShortcutScope {
                if !hasNormalizedActiveHost {
                    if let activeWebsiteHost, !activeWebsiteHost.isEmpty {
                        cachedNormalizedActiveHost = ShortcutScope.normalizeHost(activeWebsiteHost)
                    }
                    hasNormalizedActiveHost = true
                }
                matches = macro.keyboardShortcutScope.matchesContext(
                    activeAppBundleID: activeAppBundleID,
                    activeWebsiteHost: cachedNormalizedActiveHost,
                    isActiveWebsiteHostNormalized: true
                )
            } else {
                matches = macro.keyboardShortcutScope.matchesContext(
                    activeAppBundleID: activeAppBundleID,
                    activeWebsiteHost: nil,
                    isActiveWebsiteHostNormalized: true
                )
            }

            if matches {
                if specificity > bestSpecificity {
                    bestMatches = [macro]
                    bestSpecificity = specificity
                } else {
                    bestMatches.append(macro)
                }
            }
        }

        return bestMatches
    }

    /// Resolves the highest-precedence macro matching a keystroke in the current context.
    public static func resolveMacro(
        for keystroke: Keystroke,
        in macros: [Macro],
        activeAppBundleID: String?,
        activeWebsiteHost: String?
    ) -> Macro? {
        resolveMacros(
            for: keystroke,
            in: macros,
            activeAppBundleID: activeAppBundleID,
            activeWebsiteHost: activeWebsiteHost
        ).first
    }
}
