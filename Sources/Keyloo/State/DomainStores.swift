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
    @Published public var repeatTargetMacroID: UUID?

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
        [
            ("Quick Launcher", preferences.quickLauncherHotkey),
            ("Quick Record", preferences.quickRecordHotkey),
            ("Run Last Recorded", preferences.runLastRecordedHotkey),
            ("Repeat Last Recorded", preferences.repeatLastRecordedHotkey),
            ("Continue Cyborg Wait", preferences.cyborgContinueHotkey)
        ]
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

/// Domain store for transient status toasts and modal alerts.
@MainActor
public final class FeedbackStore: ObservableObject {
    @Published public var statusMessage: String?
    @Published public var alertTitle: String?
    @Published public var alertMessage: String?
    @Published public var alertPrimaryAction: AlertRecoveryAction?
    @Published public var alertSecondaryAction: AlertRecoveryAction?

    public init() {}

    public func clearAlert() {
        alertTitle = nil
        alertMessage = nil
        alertPrimaryAction = nil
        alertSecondaryAction = nil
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
