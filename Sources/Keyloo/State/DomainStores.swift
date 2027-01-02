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

/// Filter modes for narrowing macros displayed in the sidebar.
public enum MacroScopeFilter: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case all
    case pinned
    case global
    case app
    case website
    case conflicts

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all:
            return "All"
        case .pinned:
            return "Pinned"
        case .global:
            return "Everywhere"
        case .app:
            return "App-Specific"
        case .website:
            return "Websites"
        case .conflicts:
            return "Conflicts"
        }
    }

    public var systemImage: String {
        switch self {
        case .all:
            return "line.3.horizontal.decrease.circle"
        case .pinned:
            return "pin.fill"
        case .global:
            return "globe"
        case .app:
            return "macwindow"
        case .website:
            return "safari"
        case .conflicts:
            return "exclamationmark.triangle"
        }
    }
}

/// Sort orders for macros displayed in the sidebar.
public enum MacroSortOrder: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case manual
    case nameAscending
    case recentlyRun
    case stepCount

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .manual:
            return "Manual Order"
        case .nameAscending:
            return "Name (A–Z)"
        case .recentlyRun:
            return "Recently Run"
        case .stepCount:
            return "Step Count"
        }
    }
}

/// Grouping modes for organizing macros in the sidebar.
public enum MacroGroupingMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case byScope
    case flat

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .byScope:
            return "Group by Scope"
        case .flat:
            return "Flat List"
        }
    }
}

/// Deterministic sidebar section built by `MacroSearchStore.sections(from:conflictsForMacro:)`.
public struct MacroSidebarSection: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case pinned
        case global
        case app(bundleID: String, appName: String)
        case website
        case flat
    }

    public static let pinnedID = "pinned"
    public static let globalID = "scope:global"
    public static let websiteID = "scope:website"
    public static let flatID = "flat"

    public static func appSectionID(bundleID: String) -> String {
        "scope:app:\(bundleID.lowercased())"
    }

    public let id: String
    public let title: String
    public let kind: Kind
    public let macros: [Macro]
    public let systemImage: String

    public init(
        id: String,
        title: String,
        kind: Kind,
        macros: [Macro],
        systemImage: String
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.macros = macros
        self.systemImage = systemImage
    }
}

/// Domain store for sidebar search, filtering, sorting, grouping, and section collapse state.
@MainActor
public final class MacroSearchStore: ObservableObject {
    public static let groupingModeDefaultsKey = "app.keyloo.sidebar.groupingMode.v1"
    public static let sortOrderDefaultsKey = "app.keyloo.sidebar.sortOrder.v1"
    public static let collapsedSectionIDsDefaultsKey = "app.keyloo.sidebar.collapsedSectionIDs.v1"

    private let userDefaults: UserDefaults

    /// Session-local search query (intentionally not persisted across app launches).
    @Published public var searchQuery: String = ""

    /// Session-local scope filter (intentionally not persisted across app launches).
    @Published public var scopeFilter: MacroScopeFilter = .all

    /// Persisted sidebar sort order.
    @Published public var sortOrder: MacroSortOrder {
        didSet {
            userDefaults.set(sortOrder.rawValue, forKey: Self.sortOrderDefaultsKey)
        }
    }

    /// Persisted sidebar grouping mode.
    @Published public var groupingMode: MacroGroupingMode {
        didSet {
            userDefaults.set(groupingMode.rawValue, forKey: Self.groupingModeDefaultsKey)
        }
    }

    /// Persisted set of collapsed sidebar section IDs.
    @Published public var collapsedSectionIDs: Set<String> {
        didSet {
            userDefaults.set(collapsedSectionIDs.sorted(), forKey: Self.collapsedSectionIDsDefaultsKey)
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let rawGrouping = userDefaults.string(forKey: Self.groupingModeDefaultsKey),
            let savedGrouping = MacroGroupingMode(rawValue: rawGrouping)
        {
            self.groupingMode = savedGrouping
        } else {
            self.groupingMode = .byScope
        }

        if let rawSort = userDefaults.string(forKey: Self.sortOrderDefaultsKey),
            let savedSort = MacroSortOrder(rawValue: rawSort)
        {
            self.sortOrder = savedSort
        } else {
            self.sortOrder = .manual
        }

        if let savedCollapsed = userDefaults.stringArray(forKey: Self.collapsedSectionIDsDefaultsKey) {
            self.collapsedSectionIDs = Set(savedCollapsed)
        } else {
            self.collapsedSectionIDs = []
        }
    }

    public var hasActiveFilters: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || scopeFilter != .all
    }

    public var canManuallyReorderMacros: Bool {
        searchQuery.isEmpty && scopeFilter == .all && sortOrder == .manual
    }

    public func clearFilters() {
        searchQuery = ""
        scopeFilter = .all
    }

    public func isSectionCollapsed(_ sectionID: String) -> Bool {
        collapsedSectionIDs.contains(sectionID)
    }

    public func toggleSectionCollapsed(_ sectionID: String) {
        if collapsedSectionIDs.contains(sectionID) {
            collapsedSectionIDs.remove(sectionID)
        } else {
            collapsedSectionIDs.insert(sectionID)
        }
    }

    public func filteredMacros(
        from macros: [Macro],
        conflictsForMacro: (Macro) -> [HotkeyConflict] = { _ in [] }
    ) -> [Macro] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = macros.filter { macro in
            matchesScopeFilter(macro, conflictsForMacro: conflictsForMacro)
                && matchesSearchQuery(macro, trimmedQuery: query)
        }
        return sortedMacros(matched)
    }

    public func sections(
        from macros: [Macro],
        conflictsForMacro: (Macro) -> [HotkeyConflict] = { _ in [] }
    ) -> [MacroSidebarSection] {
        let sorted = filteredMacros(from: macros, conflictsForMacro: conflictsForMacro)
        guard !sorted.isEmpty else { return [] }

        let pinnedMacros = sorted.filter(\.isPinned)
        let unpinnedMacros = sorted.filter { !$0.isPinned }

        var result: [MacroSidebarSection] = []
        if !pinnedMacros.isEmpty {
            result.append(
                MacroSidebarSection(
                    id: MacroSidebarSection.pinnedID,
                    title: "Pinned",
                    kind: .pinned,
                    macros: pinnedMacros,
                    systemImage: "pin.fill"
                )
            )
        }

        switch groupingMode {
        case .flat:
            if !unpinnedMacros.isEmpty {
                result.append(
                    MacroSidebarSection(
                        id: MacroSidebarSection.flatID,
                        title: pinnedMacros.isEmpty ? "All Macros" : "Macros",
                        kind: .flat,
                        macros: unpinnedMacros,
                        systemImage: "bolt.fill"
                    )
                )
            }
        case .byScope:
            var globalMacros: [Macro] = []
            var appBuckets: [String: (bundleID: String, appName: String, macros: [Macro])] = [:]
            var websiteMacros: [Macro] = []

            for macro in unpinnedMacros {
                switch macro.keyboardShortcutScope {
                case .global:
                    globalMacros.append(macro)
                case .app(let bundleID, let appName):
                    let key = bundleID.lowercased()
                    if var existing = appBuckets[key] {
                        existing.macros.append(macro)
                        if existing.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        {
                            existing.appName = appName
                        }
                        appBuckets[key] = existing
                    } else {
                        appBuckets[key] = (bundleID: bundleID, appName: appName, macros: [macro])
                    }
                case .website:
                    websiteMacros.append(macro)
                }
            }

            if !globalMacros.isEmpty {
                result.append(
                    MacroSidebarSection(
                        id: MacroSidebarSection.globalID,
                        title: "Everywhere",
                        kind: .global,
                        macros: globalMacros,
                        systemImage: "globe"
                    )
                )
            }

            let sortedAppBuckets = appBuckets.values.sorted { lhs, rhs in
                let lhsName = Self.resolvedAppSectionName(appName: lhs.appName, bundleID: lhs.bundleID)
                let rhsName = Self.resolvedAppSectionName(appName: rhs.appName, bundleID: rhs.bundleID)
                let nameOrder = lhsName.localizedCaseInsensitiveCompare(rhsName)
                if nameOrder != .orderedSame {
                    return nameOrder == .orderedAscending
                }
                return lhs.bundleID.localizedCaseInsensitiveCompare(rhs.bundleID) == .orderedAscending
            }

            for bucket in sortedAppBuckets {
                let displayName = Self.resolvedAppSectionName(appName: bucket.appName, bundleID: bucket.bundleID)
                result.append(
                    MacroSidebarSection(
                        id: MacroSidebarSection.appSectionID(bundleID: bucket.bundleID),
                        title: displayName,
                        kind: .app(bundleID: bucket.bundleID, appName: displayName),
                        macros: bucket.macros,
                        systemImage: "macwindow"
                    )
                )
            }

            if !websiteMacros.isEmpty {
                result.append(
                    MacroSidebarSection(
                        id: MacroSidebarSection.websiteID,
                        title: "Websites",
                        kind: .website,
                        macros: websiteMacros,
                        systemImage: "safari"
                    )
                )
            }
        }

        return result
    }

    private func matchesScopeFilter(
        _ macro: Macro,
        conflictsForMacro: (Macro) -> [HotkeyConflict]
    ) -> Bool {
        switch scopeFilter {
        case .all:
            return true
        case .pinned:
            return macro.isPinned
        case .global:
            return macro.keyboardShortcutScope.isGlobal
        case .app:
            if case .app = macro.keyboardShortcutScope {
                return true
            }
            return false
        case .website:
            if case .website = macro.keyboardShortcutScope {
                return true
            }
            return false
        case .conflicts:
            return macro.keyboardShortcut != nil && !conflictsForMacro(macro).isEmpty
        }
    }

    private func matchesSearchQuery(_ macro: Macro, trimmedQuery: String) -> Bool {
        if trimmedQuery.isEmpty {
            return true
        }
        return macro.name.localizedCaseInsensitiveContains(trimmedQuery)
            || (macro.keyboardShortcut?.displayString.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
            || macro.keyboardShortcutScope.displayName.localizedCaseInsensitiveContains(trimmedQuery)
    }

    private func sortedMacros(_ macros: [Macro]) -> [Macro] {
        switch sortOrder {
        case .manual:
            return macros
        case .nameAscending:
            return macros.sorted { lhs, rhs in
                Self.compareNamesDeterministically(lhs, rhs)
            }
        case .recentlyRun:
            return macros.sorted { lhs, rhs in
                let lhsDate = Self.mostRecentRunDate(for: lhs)
                let rhsDate = Self.mostRecentRunDate(for: rhs)
                switch (lhsDate, rhsDate) {
                case (let lDate?, let rDate?) where lDate != rDate:
                    return lDate > rDate
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return Self.compareNamesDeterministically(lhs, rhs)
                }
            }
        case .stepCount:
            return macros.sorted { lhs, rhs in
                if lhs.actions.count != rhs.actions.count {
                    return lhs.actions.count > rhs.actions.count
                }
                return Self.compareNamesDeterministically(lhs, rhs)
            }
        }
    }

    private static func mostRecentRunDate(for macro: Macro) -> Date? {
        macro.runLogs.map(\.startedAt).max()
    }

    private static func compareNamesDeterministically(_ lhs: Macro, _ rhs: Macro) -> Bool {
        let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if nameOrder != .orderedSame {
            return nameOrder == .orderedAscending
        }
        if lhs.name != rhs.name {
            return lhs.name < rhs.name
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func resolvedAppSectionName(appName: String, bundleID: String) -> String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? bundleID : trimmed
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
