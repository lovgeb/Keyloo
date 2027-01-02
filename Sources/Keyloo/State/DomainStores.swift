import Combine
import Foundation
import KeylooCore

/// Domain store for macro library data, persistence/recovery status, import plans, and available shortcuts.
@MainActor
public final class MacroLibraryStore: ObservableObject {
    @Published public var macros: [Macro] = []
    @Published public var lastRecordedMacroID: UUID?
    @Published public var availableShortcuts: [String] = []

    @Published public var pendingImportPlan: MacroImportPlan?
    @Published public var pendingImportSourceName: String?

    @Published public var isPersistenceBlocked: Bool = false
    @Published public var storeCorruptionBackupURL: URL?
    @Published public var storeSkippedEntryCount: Int = 0
    @Published public var persistenceErrorMessage: String?

    /// Monotonically incremented whenever macro shortcut metadata relevant to conflict validation
    /// changes (shortcut, scope, name of a shortcut-bearing macro, or bulk reload/undo/redo).
    public private(set) var shortcutRevision: UInt64 = 0

    public init() {}

    public func incrementShortcutRevision() {
        shortcutRevision &+= 1
    }
}

/// Domain store for the active macro selection and repeat-sheet presentation state.
@MainActor
public final class MacroSelectionStore: ObservableObject {
    @Published public var selectedMacroID: UUID?
    @Published public var focusedActionID: UUID?
    @Published public var highlightedActionID: UUID?
    @Published public private(set) var highlightRevision: UInt64 = 0
    @Published public var isRepeatSheetVisible: Bool = false

    public init() {}

    public func highlightAction(_ actionID: UUID) {
        highlightedActionID = actionID
        highlightRevision &+= 1
    }

    public func clearHighlightedAction() {
        highlightedActionID = nil
    }
}

/// Domain store for the sidebar search query so typing only invalidates the sidebar.
@MainActor
public final class MacroSearchStore: ObservableObject {
    @Published public var searchQuery: String = ""

    public init() {}

    public func filteredMacros(from macros: [Macro]) -> [Macro] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return macros }
        return macros.filter { macro in
            macro.name.localizedCaseInsensitiveContains(q)
                || (macro.keyboardShortcut?.displayString.localizedCaseInsensitiveContains(q) ?? false)
                || macro.keyboardShortcutScope.displayName.localizedCaseInsensitiveContains(q)
        }
    }
}

/// User preferences persisted in UserDefaults.
public struct KeylooPreferences: Codable, Equatable {
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true
    public var hideMainWindowOnClose: Bool = true
    public var enableMouseWiggleAbort: Bool = true
    public var insertWaitThresholdEnabled: Bool = false
    public var insertWaitThresholdSeconds: Double = 2.0

    public var enableURLTriggers: Bool = false
    public var confirmURLTriggers: Bool = true

    public static let defaultActionableHUDAutoDismissSeconds: TimeInterval = 8.0
    public static let minActionableHUDAutoDismissSeconds: TimeInterval = 8.0
    public static let maxActionableHUDAutoDismissSeconds: TimeInterval = 80.0

    public var autoDismissActionableHUD: Bool = true
    public var actionableHUDAutoDismissSeconds: Double = KeylooPreferences.defaultActionableHUDAutoDismissSeconds

    public static let defaultQuickLauncherHotkey = Keystroke(key: .space, modifiers: [.option, .command])
    public static let defaultQuickRecordHotkey = Keystroke(key: .r, modifiers: [.control, .option, .command])
    public static let defaultRunLastRecordedHotkey = Keystroke(key: .l, modifiers: [.control, .option, .command])
    public static let defaultRepeatLastRecordedHotkey = Keystroke(key: .p, modifiers: [.control, .option, .command])
    public static let defaultFocusHUDHotkey = Keystroke(key: .h, modifiers: [.control, .option, .command])
    public static let defaultCyborgContinueHotkey = Keystroke(key: .return, modifiers: [.control, .option])

    public var quickLauncherHotkey: Keystroke? = KeylooPreferences.defaultQuickLauncherHotkey
    public var quickRecordHotkey: Keystroke? = KeylooPreferences.defaultQuickRecordHotkey
    public var runLastRecordedHotkey: Keystroke? = KeylooPreferences.defaultRunLastRecordedHotkey
    public var repeatLastRecordedHotkey: Keystroke? = KeylooPreferences.defaultRepeatLastRecordedHotkey
    public var focusHUDHotkey: Keystroke? = KeylooPreferences.defaultFocusHUDHotkey
    public var cyborgContinueHotkey: Keystroke = KeylooPreferences.defaultCyborgContinueHotkey

    public static func clampedActionableHUDAutoDismissSeconds(_ value: Double) -> Double {
        guard value.isFinite else { return defaultActionableHUDAutoDismissSeconds }
        return min(max(value, minActionableHUDAutoDismissSeconds), maxActionableHUDAutoDismissSeconds)
    }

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
        case autoDismissActionableHUD
        case actionableHUDAutoDismissSeconds
        case quickLauncherHotkey
        case quickRecordHotkey
        case runLastRecordedHotkey
        case repeatLastRecordedHotkey
        case focusHUDHotkey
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
        self.autoDismissActionableHUD =
            try container.decodeIfPresent(Bool.self, forKey: .autoDismissActionableHUD) ?? true
        let decodedHUDDismissSeconds =
            try container.decodeIfPresent(Double.self, forKey: .actionableHUDAutoDismissSeconds)
            ?? Self.defaultActionableHUDAutoDismissSeconds
        self.actionableHUDAutoDismissSeconds = Self.clampedActionableHUDAutoDismissSeconds(decodedHUDDismissSeconds)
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
        self.focusHUDHotkey =
            container.contains(.focusHUDHotkey)
            ? try container.decodeIfPresent(Keystroke.self, forKey: .focusHUDHotkey)
            : Self.defaultFocusHUDHotkey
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
        try container.encode(autoDismissActionableHUD, forKey: .autoDismissActionableHUD)
        try container.encode(
            Self.clampedActionableHUDAutoDismissSeconds(actionableHUDAutoDismissSeconds),
            forKey: .actionableHUDAutoDismissSeconds
        )
        try container.encode(quickLauncherHotkey, forKey: .quickLauncherHotkey)
        try container.encode(quickRecordHotkey, forKey: .quickRecordHotkey)
        try container.encode(runLastRecordedHotkey, forKey: .runLastRecordedHotkey)
        try container.encode(repeatLastRecordedHotkey, forKey: .repeatLastRecordedHotkey)
        try container.encode(focusHUDHotkey, forKey: .focusHUDHotkey)
        try container.encode(cyborgContinueHotkey, forKey: .cyborgContinueHotkey)
    }

    public func hasDifferentGlobalHotkeys(from other: KeylooPreferences) -> Bool {
        quickLauncherHotkey != other.quickLauncherHotkey
            || quickRecordHotkey != other.quickRecordHotkey
            || runLastRecordedHotkey != other.runLastRecordedHotkey
            || repeatLastRecordedHotkey != other.repeatLastRecordedHotkey
            || focusHUDHotkey != other.focusHUDHotkey
            || cyborgContinueHotkey != other.cyborgContinueHotkey
    }
}

/// Domain store for user preferences and derived global hotkey definitions.
@MainActor
public final class PreferencesStore: ObservableObject {
    @Published public var preferences: KeylooPreferences = KeylooPreferences() {
        willSet {
            if newValue.hasDifferentGlobalHotkeys(from: preferences) {
                globalHotkeyRevision &+= 1
            }
        }
    }
    @Published public var loginItemState: LoginItemState = .disabled

    /// Monotonically incremented whenever any global hotkey preference changes.
    public private(set) var globalHotkeyRevision: UInt64 = 0

    public init() {}

    public var globalActionDefinitions: [(name: String, keystroke: Keystroke)] {
        var definitions: [(name: String, keystroke: Keystroke)] = []
        if let quickLauncherHotkey = preferences.quickLauncherHotkey {
            definitions.append(("Quick Launcher", quickLauncherHotkey))
        }
        if let quickRecordHotkey = preferences.quickRecordHotkey {
            definitions.append(("Quick Record", quickRecordHotkey))
        }
        if let runLastRecordedHotkey = preferences.runLastRecordedHotkey {
            definitions.append(("Run Last Recorded", runLastRecordedHotkey))
        }
        if let repeatLastRecordedHotkey = preferences.repeatLastRecordedHotkey {
            definitions.append(("Repeat Last Recorded", repeatLastRecordedHotkey))
        }
        if let focusHUDHotkey = preferences.focusHUDHotkey {
            definitions.append(("Focus Active HUD Notice", focusHUDHotkey))
        }
        definitions.append(("Continue Cyborg Wait", preferences.cyborgContinueHotkey))
        return definitions
    }
}

/// Action button displayed on a modal alert for inline recovery (e.g. Open Settings, Grant Access).
public struct AlertRecoveryAction {
    public let title: String
    public let handler: @MainActor () -> Void

    public init(title: String, handler: @escaping @MainActor () -> Void) {
        self.title = title
        self.handler = handler
    }
}

/// Structured alert payload including optional recovery action buttons.
public struct AlertPresentation {
    public let title: String
    public let message: String
    public let primaryAction: AlertRecoveryAction?
    public let secondaryAction: AlertRecoveryAction?

    public init(
        title: String,
        message: String,
        primaryAction: AlertRecoveryAction? = nil,
        secondaryAction: AlertRecoveryAction? = nil
    ) {
        self.title = title
        self.message = message
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
    }
}

/// Transient actionable HUD notice shown when a website-scoped hotkey cannot evaluate the active browser tab.
public struct BrowserScopeNotice: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case automationDenied(bundleID: String)
        case unsupportedBrowser(bundleID: String)
    }

    public let id: UUID
    public let kind: Kind
    public let title: String
    public let message: String
    public let showsOpenSettingsButton: Bool

    public init(
        id: UUID = UUID(),
        kind: Kind,
        title: String,
        message: String,
        showsOpenSettingsButton: Bool
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
        self.showsOpenSettingsButton = showsOpenSettingsButton
    }
}

/// Domain store for transient status toasts and actionable browser scope notices.
@MainActor
public final class FeedbackStore: ObservableObject {
    public static let defaultToastDurationSeconds: TimeInterval = 2.6
    public static let actionToastDurationSeconds: TimeInterval = 6.0

    @Published public var statusMessage: String?
    @Published public var statusActionTitle: String?
    public var statusAction: (@MainActor () -> Void)?
    @Published public var browserScopeNotice: BrowserScopeNotice?
    @Published public var isActionableHUDHovering: Bool = false
    @Published public var isActionableHUDFocused: Bool = false
    @Published public var isActionableHUDPinned: Bool = false

    private var toastTask: Task<Void, Never>?

    public init() {}

    public func presentToast(
        _ message: String,
        duration: TimeInterval? = nil,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil,
        onVisibilityChanged: (@MainActor () -> Void)? = nil
    ) {
        toastTask?.cancel()
        statusMessage = message
        statusActionTitle = action != nil ? actionTitle : nil
        statusAction = action
        onVisibilityChanged?()
        let effectiveDuration =
            duration ?? (action != nil ? Self.actionToastDurationSeconds : Self.defaultToastDurationSeconds)
        let delayNanoseconds = UInt64(max(0.1, effectiveDuration) * 1_000_000_000)
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.dismissToast(onVisibilityChanged: onVisibilityChanged)
        }
    }

    public func dismissToast(onVisibilityChanged: (@MainActor () -> Void)? = nil) {
        toastTask?.cancel()
        toastTask = nil
        statusMessage = nil
        statusActionTitle = nil
        statusAction = nil
        onVisibilityChanged?()
    }
}

/// Domain store for Quick Launcher visibility and active app/website context.
@MainActor
public final class LauncherStore: ObservableObject {
    @Published public var isQuickLauncherVisible: Bool = false
    @Published public var activeAppWhenLauncherOpened: AppReference?
    @Published public var activeWebsiteWhenLauncherOpened: String?

    public init() {}
}

/// Domain store for the floating Conflict Palette when multiple macros share a triggered hotkey.
@MainActor
public final class ConflictPaletteStore: ObservableObject {
    @Published public var isVisible: Bool = false
    @Published public var triggeredKeystroke: Keystroke?
    @Published public var entries: [ConflictPaletteEntry] = []
    @Published public var activeAppWhenOpened: AppReference?

    public init() {}
}

/// Identifies where an active recording session will save its captured steps.
public enum RecordingTarget: Equatable, Sendable {
    case newMacro
    case appendToMacro(UUID)
}

/// Domain store for active recording target state so recording buttons reflect ownership.
@MainActor
public final class RecordingStore: ObservableObject {
    @Published public var activeTarget: RecordingTarget?

    public init() {}
}

/// Caches `HotkeyValidator.validate` results keyed by monotonic library and global-hotkey
/// revision counters so repeated conflict lookups on cache hits run in O(1) time with zero allocations.
@MainActor
public final class HotkeyConflictCache {
    public struct RevisionKey: Equatable {
        public let libraryRevision: UInt64
        public let globalHotkeyRevision: UInt64

        public init(libraryRevision: UInt64, globalHotkeyRevision: UInt64) {
            self.libraryRevision = libraryRevision
            self.globalHotkeyRevision = globalHotkeyRevision
        }
    }

    private struct CachedEntry {
        let shortcut: Keystroke
        let scope: ShortcutScope
        let conflicts: [HotkeyConflict]
    }

    private var cachedRevision: RevisionKey?
    private var conflictsByMacroID: [UUID: CachedEntry] = [:]

    /// Count of cache hits for diagnostics and testing.
    public private(set) var hitCount: Int = 0
    /// Count of cache misses (`HotkeyValidator.validate` evaluations) for diagnostics and testing.
    public private(set) var missCount: Int = 0

    public init() {}

    public func conflicts(
        for macro: Macro,
        in macros: [Macro],
        globalActions: @autoclosure () -> [(name: String, keystroke: Keystroke)],
        libraryRevision: UInt64,
        globalHotkeyRevision: UInt64
    ) -> [HotkeyConflict] {
        guard let shortcut = macro.keyboardShortcut else {
            return []
        }

        let revision = RevisionKey(
            libraryRevision: libraryRevision,
            globalHotkeyRevision: globalHotkeyRevision
        )

        if revision != cachedRevision {
            cachedRevision = revision
            conflictsByMacroID.removeAll(keepingCapacity: true)
        }

        if let cached = conflictsByMacroID[macro.id],
            cached.shortcut == shortcut,
            cached.scope == macro.keyboardShortcutScope
        {
            hitCount += 1
            return cached.conflicts
        }

        missCount += 1
        let computed = HotkeyValidator.validate(
            shortcut,
            scope: macro.keyboardShortcutScope,
            forMacroID: macro.id,
            against: macros,
            globalActions: globalActions()
        )
        conflictsByMacroID[macro.id] = CachedEntry(
            shortcut: shortcut,
            scope: macro.keyboardShortcutScope,
            conflicts: computed
        )
        return computed
    }
}
