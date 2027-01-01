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

    public var quickLauncherHotkey: Keystroke = Keystroke(key: .space, modifiers: [.option, .command])
    public var quickRecordHotkey: Keystroke = Keystroke(key: .r, modifiers: [.control, .option, .command])
    public var runLastRecordedHotkey: Keystroke = Keystroke(key: .l, modifiers: [.control, .option, .command])
    public var repeatLastRecordedHotkey: Keystroke = Keystroke(key: .p, modifiers: [.control, .option, .command])
    public var cyborgContinueHotkey: Keystroke = Keystroke(key: .return, modifiers: [.control, .option])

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
            try container.decodeIfPresent(Keystroke.self, forKey: .quickLauncherHotkey)
            ?? Keystroke(key: .space, modifiers: [.option, .command])
        self.quickRecordHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .quickRecordHotkey)
            ?? Keystroke(key: .r, modifiers: [.control, .option, .command])
        self.runLastRecordedHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .runLastRecordedHotkey)
            ?? Keystroke(key: .l, modifiers: [.control, .option, .command])
        self.repeatLastRecordedHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .repeatLastRecordedHotkey)
            ?? Keystroke(key: .p, modifiers: [.control, .option, .command])
        self.cyborgContinueHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .cyborgContinueHotkey)
            ?? Keystroke(key: .return, modifiers: [.control, .option])
    }

    public func hasDifferentGlobalHotkeys(from other: KeylooPreferences) -> Bool {
        quickLauncherHotkey != other.quickLauncherHotkey
            || quickRecordHotkey != other.quickRecordHotkey
            || runLastRecordedHotkey != other.runLastRecordedHotkey
            || repeatLastRecordedHotkey != other.repeatLastRecordedHotkey
            || cyborgContinueHotkey != other.cyborgContinueHotkey
    }
}
