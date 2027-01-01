import Foundation
import KeylooCore

public struct KeylooPreferences: Codable, Equatable {
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true
    public var hideMainWindowOnClose: Bool = true
    public var enableMouseWiggleAbort: Bool = true
    public var insertWaitThresholdEnabled: Bool = false
    public var insertWaitThresholdSeconds: Double = 2.0

    public var enableURLTriggers: Bool = false
    public var confirmURLTriggers: Bool = true

    public static let defaultQuickLauncherHotkey = Keystroke(key: .space, modifiers: [.option, .command])
    public static let defaultQuickRecordHotkey = Keystroke(key: .r, modifiers: [.control, .option, .command])
    public static let defaultRunLastRecordedHotkey = Keystroke(key: .l, modifiers: [.control, .option, .command])
    public static let defaultRepeatLastRecordedHotkey = Keystroke(key: .p, modifiers: [.control, .option, .command])
    public static let defaultCyborgContinueHotkey = Keystroke(key: .return, modifiers: [.control, .option])

    public var quickLauncherHotkey: Keystroke? = KeylooPreferences.defaultQuickLauncherHotkey
    public var quickRecordHotkey: Keystroke? = KeylooPreferences.defaultQuickRecordHotkey
    public var runLastRecordedHotkey: Keystroke? = KeylooPreferences.defaultRunLastRecordedHotkey
    public var repeatLastRecordedHotkey: Keystroke? = KeylooPreferences.defaultRepeatLastRecordedHotkey
    public var cyborgContinueHotkey: Keystroke = KeylooPreferences.defaultCyborgContinueHotkey

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case showMenuBarIcon
        case hideMainWindowOnClose
        case enableMouseWiggleAbort
        case insertWaitThresholdEnabled
        case insertWaitThresholdSeconds
        case enableURLTriggers
        case confirmURLTriggers
        case quickLauncherHotkey
        case quickRecordHotkey
        case runLastRecordedHotkey
        case repeatLastRecordedHotkey
        case cyborgContinueHotkey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        self.hideMainWindowOnClose = try container.decodeIfPresent(Bool.self, forKey: .hideMainWindowOnClose) ?? true
        self.enableMouseWiggleAbort = try container.decodeIfPresent(Bool.self, forKey: .enableMouseWiggleAbort) ?? true
        self.insertWaitThresholdEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .insertWaitThresholdEnabled) ?? false
        self.insertWaitThresholdSeconds =
            try container.decodeIfPresent(Double.self, forKey: .insertWaitThresholdSeconds) ?? 2.0
        self.enableURLTriggers = try container.decodeIfPresent(Bool.self, forKey: .enableURLTriggers) ?? false
        self.confirmURLTriggers = try container.decodeIfPresent(Bool.self, forKey: .confirmURLTriggers) ?? true
        self.quickLauncherHotkey =
            container.contains(.quickLauncherHotkey)
            ? try container.decodeIfPresent(Keystroke.self, forKey: .quickLauncherHotkey)
            : Self.defaultQuickLauncherHotkey
        self.quickRecordHotkey =
            container.contains(.quickRecordHotkey)
            ? try container.decodeIfPresent(Keystroke.self, forKey: .quickRecordHotkey)
            : Self.defaultQuickRecordHotkey
        self.runLastRecordedHotkey =
            container.contains(.runLastRecordedHotkey)
            ? try container.decodeIfPresent(Keystroke.self, forKey: .runLastRecordedHotkey)
            : Self.defaultRunLastRecordedHotkey
        self.repeatLastRecordedHotkey =
            container.contains(.repeatLastRecordedHotkey)
            ? try container.decodeIfPresent(Keystroke.self, forKey: .repeatLastRecordedHotkey)
            : Self.defaultRepeatLastRecordedHotkey
        self.cyborgContinueHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .cyborgContinueHotkey)
            ?? Self.defaultCyborgContinueHotkey
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try container.encode(hideMainWindowOnClose, forKey: .hideMainWindowOnClose)
        try container.encode(enableMouseWiggleAbort, forKey: .enableMouseWiggleAbort)
        try container.encode(insertWaitThresholdEnabled, forKey: .insertWaitThresholdEnabled)
        try container.encode(insertWaitThresholdSeconds, forKey: .insertWaitThresholdSeconds)
        try container.encode(enableURLTriggers, forKey: .enableURLTriggers)
        try container.encode(confirmURLTriggers, forKey: .confirmURLTriggers)
        try container.encode(quickLauncherHotkey, forKey: .quickLauncherHotkey)
        try container.encode(quickRecordHotkey, forKey: .quickRecordHotkey)
        try container.encode(runLastRecordedHotkey, forKey: .runLastRecordedHotkey)
        try container.encode(repeatLastRecordedHotkey, forKey: .repeatLastRecordedHotkey)
        try container.encode(cyborgContinueHotkey, forKey: .cyborgContinueHotkey)
    }

    public func hasDifferentGlobalHotkeys(from other: KeylooPreferences) -> Bool {
        quickLauncherHotkey != other.quickLauncherHotkey
            || quickRecordHotkey != other.quickRecordHotkey
            || runLastRecordedHotkey != other.runLastRecordedHotkey
            || repeatLastRecordedHotkey != other.repeatLastRecordedHotkey
            || cyborgContinueHotkey != other.cyborgContinueHotkey
    }
}
