import Foundation

public enum MacroRunErrorKind: String, Codable, Hashable, Sendable {
    case accessibilityPermissionMissing
    case elementNotFound
    case menuItemNotFound
    case dockItemNotFound
    case appNotFound
    case invalidURL
    case invalidBrowser
    case macroNotFound
    case recursiveMacroCycle
    case executionLimitExceeded
    case scriptError
    case unknown
}

public struct MacroRunFailure: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let macroID: UUID
    public let macroName: String
    public let failedActionID: UUID?
    public let failedStepIndex: Int?
    public let totalSteps: Int?
    public let failedActionSummary: String?
    public let errorKind: MacroRunErrorKind
    public let message: String
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        macroID: UUID,
        macroName: String,
        failedActionID: UUID? = nil,
        failedStepIndex: Int? = nil,
        totalSteps: Int? = nil,
        failedActionSummary: String? = nil,
        errorKind: MacroRunErrorKind,
        message: String,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.macroID = macroID
        self.macroName = macroName
        self.failedActionID = failedActionID
        self.failedStepIndex = failedStepIndex
        self.totalSteps = totalSteps
        self.failedActionSummary = failedActionSummary
        self.errorKind = errorKind
        self.message = message
        self.occurredAt = occurredAt
    }
}

public struct MacroRunLog: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var durationSeconds: Double
    public var succeeded: Bool
    public var aborted: Bool
    public var errorMessage: String?
    public var executedActionCount: Int
    public var failedActionID: UUID?
    public var failedStepIndex: Int?
    public var failedActionSummary: String?
    public var errorKind: MacroRunErrorKind?

    private enum CodingKeys: String, CodingKey {
        case id
        case startedAt
        case durationSeconds
        case succeeded
        case aborted
        case errorMessage
        case executedActionCount
        case failedActionID
        case failedStepIndex
        case failedActionSummary
        case errorKind
    }

    public init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        durationSeconds: Double,
        succeeded: Bool,
        aborted: Bool = false,
        errorMessage: String? = nil,
        executedActionCount: Int,
        failedActionID: UUID? = nil,
        failedStepIndex: Int? = nil,
        failedActionSummary: String? = nil,
        errorKind: MacroRunErrorKind? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.succeeded = succeeded
        self.aborted = aborted
        self.errorMessage = errorMessage
        self.executedActionCount = executedActionCount
        self.failedActionID = failedActionID
        self.failedStepIndex = failedStepIndex
        self.failedActionSummary = failedActionSummary
        self.errorKind = errorKind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.startedAt = try container.decode(Date.self, forKey: .startedAt)
        self.durationSeconds = try container.decode(Double.self, forKey: .durationSeconds)
        self.succeeded = try container.decode(Bool.self, forKey: .succeeded)
        self.aborted = try container.decodeIfPresent(Bool.self, forKey: .aborted) ?? false
        self.errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        self.executedActionCount = try container.decode(Int.self, forKey: .executedActionCount)
        self.failedActionID = try container.decodeIfPresent(UUID.self, forKey: .failedActionID)
        self.failedStepIndex = try container.decodeIfPresent(Int.self, forKey: .failedStepIndex)
        self.failedActionSummary = try container.decodeIfPresent(String.self, forKey: .failedActionSummary)
        if let rawKind = try container.decodeIfPresent(String.self, forKey: .errorKind) {
            self.errorKind = MacroRunErrorKind(rawValue: rawKind) ?? .unknown
        } else {
            self.errorKind = nil
        }
    }
}

public enum MacroLimits {
    public static let maxRepeatCount: Int = 1_000
    public static let maxWaitSeconds: Double = 3_600.0
    public static let maxBundleFileSizeBytes: Int = 10 * 1024 * 1024  // 10 MiB
    public static let maxMacrosPerBundle: Int = 500
    public static let maxNestingDepth: Int = 16
    public static let maxTotalExecutedActions: Int = 10_000

    public static func clampRepeatCount(_ value: Int) -> Int {
        max(1, min(value, maxRepeatCount))
    }

    public static func clampWaitSeconds(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 0 }
        return min(value, maxWaitSeconds)
    }
}

public struct Macro: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var actions: [MacroAction]
    public var repeatCount: Int
    public var startingAppBundleID: String?
    public var startedRecordingAt: Date?
    public var stoppedRecordingAt: Date?
    public var keyboardShortcut: Keystroke?
    public var keyboardShortcutScope: ShortcutScope
    public var shouldResizeWindowsBeforeActions: Bool
    public var shouldConvertAllClicksToCoordinate: Bool
    public var allowURLTrigger: Bool
    public var runLogs: [MacroRunLog]

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case actions
        case repeatCount
        case startingAppBundleID
        case startedRecordingAt
        case stoppedRecordingAt
        case keyboardShortcut
        case keyboardShortcutScope
        case shouldResizeWindowsBeforeActions
        case shouldConvertAllClicksToCoordinate
        case allowURLTrigger
        case runLogs
    }

    public init(
        id: UUID = UUID(),
        name: String,
        actions: [MacroAction] = [],
        repeatCount: Int = 1,
        startingAppBundleID: String? = nil,
        startedRecordingAt: Date? = nil,
        stoppedRecordingAt: Date? = nil,
        keyboardShortcut: Keystroke? = nil,
        keyboardShortcutScope: ShortcutScope = .global,
        shouldResizeWindowsBeforeActions: Bool = false,
        shouldConvertAllClicksToCoordinate: Bool = false,
        allowURLTrigger: Bool = false,
        runLogs: [MacroRunLog] = []
    ) {
        self.id = id
        self.name = name
        self.actions = actions
        self.repeatCount = MacroLimits.clampRepeatCount(repeatCount)
        self.startingAppBundleID = startingAppBundleID
        self.startedRecordingAt = startedRecordingAt
        self.stoppedRecordingAt = stoppedRecordingAt
        self.keyboardShortcut = keyboardShortcut
        self.keyboardShortcutScope = keyboardShortcutScope
        self.shouldResizeWindowsBeforeActions = shouldResizeWindowsBeforeActions
        self.shouldConvertAllClicksToCoordinate = shouldConvertAllClicksToCoordinate
        self.allowURLTrigger = allowURLTrigger
        self.runLogs = runLogs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.actions = try container.decode([MacroAction].self, forKey: .actions)
        let rawRepeat = try container.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1
        self.repeatCount = MacroLimits.clampRepeatCount(rawRepeat)
        self.startingAppBundleID = try container.decodeIfPresent(String.self, forKey: .startingAppBundleID)
        self.startedRecordingAt = try container.decodeIfPresent(Date.self, forKey: .startedRecordingAt)
        self.stoppedRecordingAt = try container.decodeIfPresent(Date.self, forKey: .stoppedRecordingAt)
        self.keyboardShortcut = try container.decodeIfPresent(Keystroke.self, forKey: .keyboardShortcut)
        self.keyboardShortcutScope =
            try container.decodeIfPresent(ShortcutScope.self, forKey: .keyboardShortcutScope) ?? .global
        self.shouldResizeWindowsBeforeActions =
            try container.decodeIfPresent(Bool.self, forKey: .shouldResizeWindowsBeforeActions) ?? false
        self.shouldConvertAllClicksToCoordinate =
            try container.decodeIfPresent(Bool.self, forKey: .shouldConvertAllClicksToCoordinate) ?? false
        self.allowURLTrigger = try container.decodeIfPresent(Bool.self, forKey: .allowURLTrigger) ?? false
        self.runLogs = try container.decodeIfPresent([MacroRunLog].self, forKey: .runLogs) ?? []
    }

    public mutating func appendRunLog(_ log: MacroRunLog, maxCount: Int = 25) {
        runLogs.insert(log, at: 0)
        if runLogs.count > maxCount {
            runLogs.removeLast(runLogs.count - maxCount)
        }
    }

    public var referencedAppBundleIDs: Set<String> {
        var ids = Set<String>()
        if let start = startingAppBundleID, !start.isEmpty { ids.insert(start) }
        if case .app(let bundleID, _) = keyboardShortcutScope { ids.insert(bundleID) }
        for action in actions {
            if let bundleID = action.appScope?.bundleID, !bundleID.isEmpty {
                ids.insert(bundleID)
            }
            if case .activateApp(let app, _) = action.kind {
                ids.insert(app.bundleID)
            }
            if case .dockItemClick(_, let bundleID?) = action.kind, !bundleID.isEmpty {
                ids.insert(bundleID)
            }
            if case .openURL(_, let browserID?) = action.kind, !browserID.isEmpty {
                ids.insert(browserID)
            }
        }
        return ids
    }

    /// Maps referenced app bundle identifiers to any known human-readable display names
    /// captured in shortcut scopes or actions.
    public var referencedAppNamesByBundleID: [String: String] {
        var names: [String: String] = [:]

        func record(_ rawName: String, for rawBundleID: String) {
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty, names[bundleID] == nil else { return }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.caseInsensitiveCompare(bundleID) != .orderedSame else { return }
            names[bundleID] = name
        }

        if case .app(let bundleID, let appName) = keyboardShortcutScope {
            record(appName, for: bundleID)
        }
        for action in actions {
            if let appScope = action.appScope {
                record(appScope.name, for: appScope.bundleID)
            }
            if case .activateApp(let app, _) = action.kind {
                record(app.name, for: app.bundleID)
            }
            if case .dockItemClick(let itemName, let bundleID?) = action.kind {
                record(itemName, for: bundleID)
            }
        }
        return names
    }

    /// Derives a friendly display name from a reverse-DNS bundle identifier when no app display name is recorded.
    public static func fallbackAppDisplayName(for bundleID: String) -> String {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Unknown App" }

        let components = trimmed.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        guard !components.isEmpty else { return "Unknown App" }

        let genericSuffixes: Set<String> = ["app", "desktop", "mac", "macos"]
        let rawSegment: String
        if components.count >= 3,
            let last = components.last,
            genericSuffixes.contains(last.lowercased())
        {
            rawSegment = components[components.count - 2]
        } else {
            rawSegment = components.last ?? trimmed
        }

        let spaced =
            rawSegment
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spaced.isEmpty else { return "Unknown App" }

        if spaced == spaced.lowercased() {
            return spaced.localizedCapitalized
        }
        return spaced
    }
}

public struct MacroExportBundle: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var exportedAt: Date
    public var macros: [Macro]

    public init(schemaVersion: Int = Self.currentSchemaVersion, exportedAt: Date = Date(), macros: [Macro]) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.macros = macros
    }
}

public struct MacroImportSecurityWarning: Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case appleScript
        case appleShortcut
        case openURL
        case invalidURL
        case unverifiedBrowser
    }

    public var id: String { "\(macroName)|\(kind.rawValue)|\(detail)" }
    public var macroName: String
    public var kind: Kind
    public var detail: String

    public init(macroName: String, kind: Kind, detail: String) {
        self.macroName = macroName
        self.kind = kind
        self.detail = detail
    }
}

public struct StrippedImportHotkey: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(macroName)|\(hotkeyDisplay)|\(reason)" }
    public var macroName: String
    public var hotkeyDisplay: String
    public var reason: String

    public init(macroName: String, hotkeyDisplay: String, reason: String) {
        self.macroName = macroName
        self.hotkeyDisplay = hotkeyDisplay
        self.reason = reason
    }
}

public enum MacroImportSourceFormat: String, Codable, Equatable, Hashable, Sendable {
    case keyloo
    case keysmith

    public var displayName: String {
        switch self {
        case .keyloo: return "Keyloo Bundle"
        case .keysmith: return "Keysmith Library"
        }
    }
}

public enum MacroImportMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case importAsCopies
    case restoreBackup

    public var displayName: String {
        switch self {
        case .importAsCopies: return "Import as Copies"
        case .restoreBackup: return "Restore Backup"
        }
    }
}

public enum MacroDuplicateResolution: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case skip
    case replaceExisting
    case keepBoth

    public var displayName: String {
        switch self {
        case .skip: return "Skip"
        case .replaceExisting: return "Replace Existing"
        case .keepBoth: return "Keep Both"
        }
    }
}

public enum MacroDuplicateMatchReason: String, Codable, Equatable, Hashable, Sendable {
    case matchingID
    case matchingNameAndActionCount

    public var displayName: String {
        switch self {
        case .matchingID: return "Same macro"
        case .matchingNameAndActionCount: return "Same name & step count"
        }
    }
}

public struct MacroImportDuplicateMatch: Equatable, Hashable, Sendable {
    public var existingMacroID: UUID
    public var existingMacroName: String
    public var reason: MacroDuplicateMatchReason

    public init(
        existingMacroID: UUID,
        existingMacroName: String,
        reason: MacroDuplicateMatchReason
    ) {
        self.existingMacroID = existingMacroID
        self.existingMacroName = existingMacroName
        self.reason = reason
    }
}

public struct MacroImportUnsupportedActionWarning: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(sourceMacroIndex.map(String.init) ?? "")|\(macroName)|\(actionType)|\(detail)" }
    public var sourceMacroIndex: Int?
    public var macroName: String
    public var actionType: String
    public var detail: String

    public init(
        sourceMacroIndex: Int? = nil,
        macroName: String,
        actionType: String,
        detail: String
    ) {
        self.sourceMacroIndex = sourceMacroIndex
        self.macroName = macroName
        self.actionType = actionType
        self.detail = detail
    }
}

public struct MacroImportItem: Identifiable, Equatable, Sendable {
    /// Original 0-based index of this macro in the source bundle.
    public var index: Int
    public var id: Int { index }
    public var originalMacroID: UUID
    public var macro: Macro
    public var originalAllowURLTrigger: Bool
    public var duplicateMatch: MacroImportDuplicateMatch?
    public var resolution: MacroDuplicateResolution

    public init(
        index: Int,
        originalMacroID: UUID,
        macro: Macro,
        originalAllowURLTrigger: Bool = false,
        duplicateMatch: MacroImportDuplicateMatch? = nil,
        resolution: MacroDuplicateResolution = .keepBoth
    ) {
        self.index = index
        self.originalMacroID = originalMacroID
        self.macro = macro
        self.originalAllowURLTrigger = originalAllowURLTrigger
        self.duplicateMatch = duplicateMatch
        self.resolution = resolution
    }
}

public struct MacroImportPlan: Equatable, Sendable {
    public var importedMacros: [Macro]
    public var idMapping: [UUID: UUID]
    public var hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)]
    public var missingAppBundleIDs: [String]
    public var securityWarnings: [MacroImportSecurityWarning]
    public var strippedHotkeys: [StrippedImportHotkey]
    public var mode: MacroImportMode
    public var sourceFormat: MacroImportSourceFormat
    public var restoreURLTriggerFlags: Bool
    public var items: [MacroImportItem]
    public var unsupportedActionWarnings: [MacroImportUnsupportedActionWarning]

    public init(
        importedMacros: [Macro],
        idMapping: [UUID: UUID],
        hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)],
        missingAppBundleIDs: [String],
        securityWarnings: [MacroImportSecurityWarning] = [],
        strippedHotkeys: [StrippedImportHotkey] = [],
        mode: MacroImportMode = .importAsCopies,
        sourceFormat: MacroImportSourceFormat = .keyloo,
        restoreURLTriggerFlags: Bool = false,
        items: [MacroImportItem] = [],
        unsupportedActionWarnings: [MacroImportUnsupportedActionWarning] = []
    ) {
        self.importedMacros = importedMacros
        self.idMapping = idMapping
        self.hotkeyConflicts = hotkeyConflicts
        self.missingAppBundleIDs = missingAppBundleIDs
        self.securityWarnings = securityWarnings
        self.strippedHotkeys = strippedHotkeys
        self.mode = mode
        self.sourceFormat = sourceFormat
        self.restoreURLTriggerFlags = restoreURLTriggerFlags
        self.items = items
        self.unsupportedActionWarnings = unsupportedActionWarnings
    }

    public var hasHighRiskActions: Bool {
        securityWarnings.contains { warning in
            switch warning.kind {
            case .appleScript, .appleShortcut, .invalidURL, .unverifiedBrowser:
                return true
            case .openURL:
                return false
            }
        }
    }

    public var duplicateCount: Int {
        items.filter { $0.duplicateMatch != nil }.count
    }

    public var restorableURLTriggerCount: Int {
        items.filter { $0.resolution != .skip && $0.originalAllowURLTrigger }.count
    }

    public var activeImportCount: Int {
        items.isEmpty ? importedMacros.count : items.filter { $0.resolution != .skip }.count
    }

    public var replaceCount: Int {
        items.filter { $0.resolution == .replaceExisting && $0.duplicateMatch != nil }.count
    }

    public var skipCount: Int {
        items.filter { $0.resolution == .skip }.count
    }

    public var missingAppDisplayNames: [String] {
        guard !missingAppBundleIDs.isEmpty else { return [] }
        var namesByBundleID: [String: String] = [:]
        let activeMacros: [Macro] =
            items.isEmpty
            ? importedMacros
            : items.filter { $0.resolution != .skip }.map(\.macro)
        for macro in activeMacros {
            for (bundleID, name) in macro.referencedAppNamesByBundleID where namesByBundleID[bundleID] == nil {
                namesByBundleID[bundleID] = name
            }
        }

        var seen = Set<String>()
        var displayNames: [String] = []
        for bundleID in missingAppBundleIDs {
            let resolved = namesByBundleID[bundleID] ?? Macro.fallbackAppDisplayName(for: bundleID)
            if seen.insert(resolved.lowercased()).inserted {
                displayNames.append(resolved)
            }
        }
        return displayNames.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public static func == (lhs: MacroImportPlan, rhs: MacroImportPlan) -> Bool {
        lhs.importedMacros == rhs.importedMacros
            && lhs.idMapping == rhs.idMapping
            && lhs.missingAppBundleIDs == rhs.missingAppBundleIDs
            && lhs.securityWarnings == rhs.securityWarnings
            && lhs.strippedHotkeys == rhs.strippedHotkeys
            && lhs.mode == rhs.mode
            && lhs.sourceFormat == rhs.sourceFormat
            && lhs.restoreURLTriggerFlags == rhs.restoreURLTriggerFlags
            && lhs.items == rhs.items
            && lhs.unsupportedActionWarnings == rhs.unsupportedActionWarnings
            && lhs.hotkeyConflicts.count == rhs.hotkeyConflicts.count
            && zip(lhs.hotkeyConflicts, rhs.hotkeyConflicts).allSatisfy {
                $0.macroName == $1.macroName && $0.conflict == $1.conflict
            }
    }
}

public enum MacroImporter {
    private struct PrivilegeFlags {
        var appleScript = false
        var appleShortcut = false

        var isPrivileged: Bool { appleScript || appleShortcut }
    }

    private static func buildHotkeyConflictLookup(
        existingMacros: [Macro],
        globalActions: [(name: String, keystroke: Keystroke)]
    ) -> (
        globalActionsByKeystroke: [NormalizedKeystroke: [String]],
        macrosByHotkeyBucket: [HotkeyBucketKey: [(id: UUID, name: String, scopeDisplayName: String)]]
    ) {
        var globalActionsByKeystroke: [NormalizedKeystroke: [String]] = [:]
        globalActionsByKeystroke.reserveCapacity(globalActions.count)
        for reserved in globalActions {
            globalActionsByKeystroke[reserved.keystroke.normalized, default: []].append(reserved.name)
        }

        var macrosByHotkeyBucket: [HotkeyBucketKey: [(id: UUID, name: String, scopeDisplayName: String)]] = [:]
        macrosByHotkeyBucket.reserveCapacity(existingMacros.count)
        for existing in existingMacros {
            guard let shortcut = existing.keyboardShortcut else { continue }
            let bucketKey = HotkeyBucketKey(keystroke: shortcut, scope: existing.keyboardShortcutScope)
            macrosByHotkeyBucket[bucketKey, default: []].append(
                (id: existing.id, name: existing.name, scopeDisplayName: existing.keyboardShortcutScope.displayName)
            )
        }
        return (globalActionsByKeystroke, macrosByHotkeyBucket)
    }

    private static func resolveDuplicateActions(
        bundle: MacroExportBundle,
        existingMacros: [Macro],
        mode: MacroImportMode,
        duplicateResolutions: [Int: MacroDuplicateResolution]
    ) -> (
        duplicateMatches: [MacroImportDuplicateMatch?],
        resolvedActions: [MacroDuplicateResolution],
        claimedReplaceTargets: Set<UUID>
    ) {
        var duplicateMatches: [MacroImportDuplicateMatch?] = []
        duplicateMatches.reserveCapacity(bundle.macros.count)
        var resolvedActions: [MacroDuplicateResolution] = []
        resolvedActions.reserveCapacity(bundle.macros.count)
        var claimedReplaceTargets = Set<UUID>()

        for (index, incoming) in bundle.macros.enumerated() {
            let match = findDuplicateMatch(for: incoming, in: existingMacros)
            duplicateMatches.append(match)

            let requestedResolution: MacroDuplicateResolution
            if let explicit = duplicateResolutions[index] {
                requestedResolution = explicit
            } else if match != nil {
                requestedResolution = (mode == .restoreBackup) ? .replaceExisting : .keepBoth
            } else {
                requestedResolution = .keepBoth
            }

            let effectiveResolution: MacroDuplicateResolution
            switch requestedResolution {
            case .skip:
                effectiveResolution = .skip
            case .replaceExisting:
                if let match, claimedReplaceTargets.insert(match.existingMacroID).inserted {
                    effectiveResolution = .replaceExisting
                } else {
                    effectiveResolution = .keepBoth
                }
            case .keepBoth:
                effectiveResolution = .keepBoth
            }
            resolvedActions.append(effectiveResolution)
        }

        return (duplicateMatches, resolvedActions, claimedReplaceTargets)
    }

    private static func remapIncomingMacros(
        bundle: MacroExportBundle,
        assignedIDs: [UUID?],
        idMap: [UUID: UUID],
        allowedBrowserBundleIDs: Set<String>?,
        effectiveRestoreURLTriggers: Bool,
        directPrivilegesByID: inout [UUID: PrivilegeFlags],
        edgesByID: inout [UUID: [UUID]],
        securityWarnings: inout [MacroImportSecurityWarning]
    ) -> [Macro?] {
        var remappedByBundleIndex: [Macro?] = Array(repeating: nil, count: bundle.macros.count)
        // Pass 1: remap IDs, sanitize actions, collect direct warnings and call-graph edges for non-skipped macros.
        for (index, original) in bundle.macros.enumerated() {
            guard let assignedID = assignedIDs[index] else { continue }

            var copy = original
            copy.id = assignedID
            copy.repeatCount = MacroLimits.clampRepeatCount(original.repeatCount)
            copy.allowURLTrigger = effectiveRestoreURLTriggers ? original.allowURLTrigger : false
            copy.runLogs = []

            var directFlags = PrivilegeFlags()
            var calledIDs: [UUID] = []

            copy.actions = original.actions.map { action in
                var actionCopy = action
                actionCopy.id = UUID()
                actionCopy.waitBeforeSeconds = MacroLimits.clampWaitSeconds(action.waitBeforeSeconds)
                actionCopy.kind = action.kind.sanitized()

                switch actionCopy.kind {
                case .executeMacro(let targetID):
                    if let mappedTarget = idMap[targetID] {
                        actionCopy.kind = .executeMacro(macroID: mappedTarget)
                        calledIDs.append(mappedTarget)
                    } else {
                        calledIDs.append(targetID)
                    }
                case .pasteText(_, .currentClipboard):
                    actionCopy.kind = .pasteText(text: "", strategy: .currentClipboard)
                case .executeAppleScript(let script):
                    directFlags.appleScript = true
                    securityWarnings.append(
                        MacroImportSecurityWarning(
                            macroName: copy.name,
                            kind: .appleScript,
                            detail: script
                        )
                    )
                case .executeAppleShortcut(let shortcutName):
                    directFlags.appleShortcut = true
                    securityWarnings.append(
                        MacroImportSecurityWarning(
                            macroName: copy.name,
                            kind: .appleShortcut,
                            detail: shortcutName
                        )
                    )
                case .openURL(let urlString, let browserBundleID):
                    if !OpenURLValidator.isValidWebURL(urlString) {
                        securityWarnings.append(
                            MacroImportSecurityWarning(
                                macroName: copy.name,
                                kind: .invalidURL,
                                detail: urlString
                            )
                        )
                    } else {
                        let detail: String
                        if let browserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
                            !browserID.isEmpty
                        {
                            detail = "\(urlString) (\(browserID))"
                        } else {
                            detail = urlString
                        }
                        securityWarnings.append(
                            MacroImportSecurityWarning(
                                macroName: copy.name,
                                kind: .openURL,
                                detail: detail
                            )
                        )
                    }
                    if let allowedBrowsers = allowedBrowserBundleIDs,
                        let browserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
                        !browserID.isEmpty,
                        !OpenURLValidator.isAllowedBrowserBundleID(browserID, allowedBrowserBundleIDs: allowedBrowsers)
                    {
                        securityWarnings.append(
                            MacroImportSecurityWarning(
                                macroName: copy.name,
                                kind: .unverifiedBrowser,
                                detail: browserID
                            )
                        )
                        actionCopy.kind = .openURL(urlString: urlString, browserBundleID: nil)
                    }
                default:
                    break
                }
                return actionCopy
            }

            directPrivilegesByID[copy.id] = directFlags
            edgesByID[copy.id] = calledIDs
            remappedByBundleIndex[index] = copy
        }

        return remappedByBundleIndex
    }

    /// Prepares an import plan from a decoded bundle.
    ///
    /// - In `.importAsCopies` mode (default), all macro UUIDs are freshly minted and
    ///   `allowURLTrigger` is always reset to `false`.
    /// - In `.restoreBackup` mode, original macro UUIDs are preserved for non-colliding
    ///   and replaced macros, internal `executeMacro` references remain intact, hotkeys are
    ///   revalidated against the post-merge macro list (excluding replaced macros), and
    ///   `allowURLTrigger` is only restored when `restoreURLTriggerFlags == true` for `.keyloo` bundles.
    public static func prepareImport(
        bundle: MacroExportBundle,
        existingMacros: [Macro],
        installedBundleIDs: Set<String>,
        globalActions: [(name: String, keystroke: Keystroke)] = [],
        allowedBrowserBundleIDs: Set<String>? = nil,
        mode: MacroImportMode = .importAsCopies,
        sourceFormat: MacroImportSourceFormat = .keyloo,
        duplicateResolutions: [Int: MacroDuplicateResolution] = [:],
        restoreURLTriggerFlags: Bool = false,
        unsupportedActionWarnings: [MacroImportUnsupportedActionWarning] = []
    ) -> MacroImportPlan {
        let effectiveRestoreURLTriggers = (mode == .restoreBackup && sourceFormat == .keyloo && restoreURLTriggerFlags)

        let duplicateResolution = resolveDuplicateActions(
            bundle: bundle,
            existingMacros: existingMacros,
            mode: mode,
            duplicateResolutions: duplicateResolutions
        )
        let duplicateMatches = duplicateResolution.duplicateMatches
        let resolvedActions = duplicateResolution.resolvedActions
        let claimedReplaceTargets = duplicateResolution.claimedReplaceTargets

        // Step 1: Compute surviving existing macros (excluding any existing macros being replaced)
        // and assign deterministic UUIDs for every incoming macro.
        let survivingExistingMacros = existingMacros.filter { !claimedReplaceTargets.contains($0.id) }
        var usedIDs = Set(survivingExistingMacros.map(\.id))
        var idMap: [UUID: UUID] = [:]
        var assignedIDs: [UUID?] = Array(repeating: nil, count: bundle.macros.count)

        for (index, macro) in bundle.macros.enumerated() {
            let resolution = resolvedActions[index]
            let match = duplicateMatches[index]

            switch resolution {
            case .skip:
                if let match, idMap[macro.id] == nil {
                    idMap[macro.id] = match.existingMacroID
                }
                assignedIDs[index] = nil

            case .replaceExisting:
                let preferredID: UUID
                if mode == .restoreBackup {
                    preferredID = macro.id
                } else {
                    preferredID = match?.existingMacroID ?? macro.id
                }
                let finalID: UUID
                if !usedIDs.contains(preferredID) {
                    finalID = preferredID
                } else {
                    finalID = nextFreshUUID(avoiding: usedIDs)
                }
                usedIDs.insert(finalID)
                assignedIDs[index] = finalID
                if idMap[macro.id] == nil {
                    idMap[macro.id] = finalID
                }

            case .keepBoth:
                let finalID: UUID
                if mode == .restoreBackup && match == nil && !usedIDs.contains(macro.id) {
                    finalID = macro.id
                } else {
                    finalID = nextFreshUUID(avoiding: usedIDs)
                }
                usedIDs.insert(finalID)
                assignedIDs[index] = finalID
                if idMap[macro.id] == nil {
                    idMap[macro.id] = finalID
                }
            }
        }

        let importedIDSet = Set(assignedIDs.compactMap { $0 })
        var existingByID: [UUID: Macro] = [:]
        var directPrivilegesByID: [UUID: PrivilegeFlags] = [:]
        var edgesByID: [UUID: [UUID]] = [:]

        for existing in survivingExistingMacros where existingByID[existing.id] == nil {
            existingByID[existing.id] = existing
            var flags = PrivilegeFlags()
            var edges: [UUID] = []
            for action in existing.actions {
                switch action.kind {
                case .executeAppleScript:
                    flags.appleScript = true
                case .executeAppleShortcut:
                    flags.appleShortcut = true
                case .executeMacro(let targetID):
                    edges.append(targetID)
                default:
                    break
                }
            }
            directPrivilegesByID[existing.id] = flags
            edgesByID[existing.id] = edges
        }

        var conflicts: [(macroName: String, conflict: HotkeyConflict)] = []
        var missingApps = Set<String>()
        var securityWarnings: [MacroImportSecurityWarning] = []
        var strippedHotkeys: [StrippedImportHotkey] = []

        let remappedByBundleIndex = remapIncomingMacros(
            bundle: bundle,
            assignedIDs: assignedIDs,
            idMap: idMap,
            allowedBrowserBundleIDs: allowedBrowserBundleIDs,
            effectiveRestoreURLTriggers: effectiveRestoreURLTriggers,
            directPrivilegesByID: &directPrivilegesByID,
            edgesByID: &edgesByID,
            securityWarnings: &securityWarnings
        )

        // Pass 2: compute transitive privilege & external-call reachability and validate/strip hotkeys
        // against the post-merge macro list (surviving existing macros + already-validated imported macros).
        let hotkeyLookup = buildHotkeyConflictLookup(
            existingMacros: survivingExistingMacros,
            globalActions: globalActions
        )
        let globalActionsByKeystroke = hotkeyLookup.globalActionsByKeystroke
        var macrosByHotkeyBucket = hotkeyLookup.macrosByHotkeyBucket

        var importedMacros: [Macro] = []
        importedMacros.reserveCapacity(bundle.macros.count)
        var items: [MacroImportItem] = []
        items.reserveCapacity(bundle.macros.count)

        for (index, original) in bundle.macros.enumerated() {
            let resolution = resolvedActions[index]
            let match = duplicateMatches[index]

            guard var copy = remappedByBundleIndex[index] else {
                var skippedPreview = original
                skippedPreview.allowURLTrigger = false
                items.append(
                    MacroImportItem(
                        index: index,
                        originalMacroID: original.id,
                        macro: skippedPreview,
                        originalAllowURLTrigger: original.allowURLTrigger,
                        duplicateMatch: match,
                        resolution: .skip
                    )
                )
                continue
            }

            let directFlags = directPrivilegesByID[copy.id] ?? PrivilegeFlags()

            var visited = Set<UUID>([copy.id])
            var queue: [UUID] = [copy.id]
            var queueIndex = 0
            var reachablePrivileges = directFlags
            var reachesExternalMacro = false
            var reachesUnknownExternalMacro = false
            var externalAppleScriptTargetName: String?
            var externalAppleShortcutTargetName: String?

            while queueIndex < queue.count {
                let currentID = queue[queueIndex]
                queueIndex += 1

                if let flags = directPrivilegesByID[currentID] {
                    if flags.appleScript {
                        reachablePrivileges.appleScript = true
                        if externalAppleScriptTargetName == nil, let existing = existingByID[currentID] {
                            externalAppleScriptTargetName = existing.name
                        }
                    }
                    if flags.appleShortcut {
                        reachablePrivileges.appleShortcut = true
                        if externalAppleShortcutTargetName == nil, let existing = existingByID[currentID] {
                            externalAppleShortcutTargetName = existing.name
                        }
                    }
                }

                for nextID in edgesByID[currentID] ?? [] {
                    if !importedIDSet.contains(nextID) {
                        reachesExternalMacro = true
                        if existingByID[nextID] == nil {
                            reachesUnknownExternalMacro = true
                        }
                    }
                    if visited.insert(nextID).inserted {
                        queue.append(nextID)
                    }
                }
            }

            if let targetName = externalAppleScriptTargetName {
                securityWarnings.append(
                    MacroImportSecurityWarning(
                        macroName: copy.name,
                        kind: .appleScript,
                        detail: "Calls existing macro \"\(targetName)\" which runs AppleScript."
                    )
                )
            }
            if let targetName = externalAppleShortcutTargetName {
                securityWarnings.append(
                    MacroImportSecurityWarning(
                        macroName: copy.name,
                        kind: .appleShortcut,
                        detail: "Calls existing macro \"\(targetName)\" which runs Apple Shortcuts."
                    )
                )
            }

            if let shortcut = copy.keyboardShortcut {
                let normalizedShortcut = shortcut.normalized
                let bucketKey = HotkeyBucketKey(
                    keystroke: normalizedShortcut,
                    scope: copy.keyboardShortcutScope.bucketKey
                )

                var found: [HotkeyConflict] = []
                if let missingModifier = HotkeyValidator.missingModifierConflict(for: shortcut) {
                    found.append(missingModifier)
                }
                if let reservedNames = globalActionsByKeystroke[normalizedShortcut] {
                    for actionName in reservedNames {
                        found.append(.reservedGlobalAction(actionName: actionName))
                    }
                }
                if let existingEntries = macrosByHotkeyBucket[bucketKey] {
                    for entry in existingEntries where entry.id != copy.id {
                        found.append(
                            .duplicateMacro(
                                macroName: entry.name,
                                scopeName: entry.scopeDisplayName
                            )
                        )
                    }
                }

                for c in found {
                    conflicts.append((macroName: copy.name, conflict: c))
                }
                if !found.isEmpty {
                    let reasons = found.map(\.message).joined(separator: " ")
                    strippedHotkeys.append(
                        StrippedImportHotkey(
                            macroName: copy.name,
                            hotkeyDisplay: shortcut.displayString,
                            reason: reasons
                        )
                    )
                    copy.keyboardShortcut = nil
                } else if reachablePrivileges.isPrivileged {
                    let reason =
                        directFlags.isPrivileged
                        ? "Disabled automatically because this macro runs AppleScript or Apple Shortcuts."
                        : "Disabled automatically because this macro transitively runs AppleScript or Apple Shortcuts."
                    strippedHotkeys.append(
                        StrippedImportHotkey(
                            macroName: copy.name,
                            hotkeyDisplay: shortcut.displayString,
                            reason: reason
                        )
                    )
                    copy.keyboardShortcut = nil
                } else if reachesExternalMacro {
                    let reason =
                        reachesUnknownExternalMacro
                        ? "Disabled automatically because this macro references "
                            + "an unknown external macro outside this bundle."
                        : "Disabled automatically because this macro references an external macro outside this bundle."
                    strippedHotkeys.append(
                        StrippedImportHotkey(
                            macroName: copy.name,
                            hotkeyDisplay: shortcut.displayString,
                            reason: reason
                        )
                    )
                    copy.keyboardShortcut = nil
                } else {
                    macrosByHotkeyBucket[bucketKey, default: []].append(
                        (id: copy.id, name: copy.name, scopeDisplayName: copy.keyboardShortcutScope.displayName)
                    )
                }
            }

            for bundleID in copy.referencedAppBundleIDs where !installedBundleIDs.contains(bundleID) {
                missingApps.insert(bundleID)
            }

            importedMacros.append(copy)
            items.append(
                MacroImportItem(
                    index: index,
                    originalMacroID: original.id,
                    macro: copy,
                    originalAllowURLTrigger: original.allowURLTrigger,
                    duplicateMatch: match,
                    resolution: resolution
                )
            )
        }

        let skippedIndices = Set(items.filter { $0.resolution == .skip }.map(\.index))
        let filteredUnsupportedWarnings = unsupportedActionWarnings.filter { warning in
            guard let sourceIndex = warning.sourceMacroIndex else { return true }
            return !skippedIndices.contains(sourceIndex)
        }

        return MacroImportPlan(
            importedMacros: importedMacros,
            idMapping: idMap,
            hotkeyConflicts: conflicts,
            missingAppBundleIDs: missingApps.sorted(),
            securityWarnings: securityWarnings,
            strippedHotkeys: strippedHotkeys,
            mode: mode,
            sourceFormat: sourceFormat,
            restoreURLTriggerFlags: effectiveRestoreURLTriggers,
            items: items,
            unsupportedActionWarnings: filteredUnsupportedWarnings
        )
    }

    /// Applies a prepared `MacroImportPlan` to an existing macro library atomically.
    /// - Skipped items are omitted.
    /// - Replaced items overwrite their matched existing macro in place.
    /// - Newly added / kept-both items are prepended at index 0.
    public static func applyImportPlan(
        _ plan: MacroImportPlan,
        to existingMacros: [Macro],
        keepSafeHotkeys: Bool = true
    ) -> [Macro] {
        // Fallback for plans constructed manually without `items`.
        if plan.items.isEmpty {
            let additions = plan.importedMacros.map { macro -> Macro in
                var copy = macro
                if !keepSafeHotkeys {
                    copy.keyboardShortcut = nil
                }
                return copy
            }
            guard !additions.isEmpty else { return existingMacros }
            var next = existingMacros
            next.insert(contentsOf: additions, at: 0)
            return MacroStorePersistence.deduplicateIDs(next)
        }

        var next = existingMacros
        var additions: [Macro] = []

        for item in plan.items {
            switch item.resolution {
            case .skip:
                continue
            case .replaceExisting:
                var macro = item.macro
                if !keepSafeHotkeys {
                    macro.keyboardShortcut = nil
                }
                if let match = item.duplicateMatch,
                    let existingIndex = next.firstIndex(where: { $0.id == match.existingMacroID })
                {
                    next[existingIndex] = macro
                } else {
                    additions.append(macro)
                }
            case .keepBoth:
                var macro = item.macro
                if !keepSafeHotkeys {
                    macro.keyboardShortcut = nil
                }
                additions.append(macro)
            }
        }

        if !additions.isEmpty {
            next.insert(contentsOf: additions, at: 0)
        }
        return MacroStorePersistence.deduplicateIDs(next)
    }

    private static func findDuplicateMatch(
        for incoming: Macro,
        in existingMacros: [Macro]
    ) -> MacroImportDuplicateMatch? {
        if let exactIDMatch = existingMacros.first(where: { $0.id == incoming.id }) {
            return MacroImportDuplicateMatch(
                existingMacroID: exactIDMatch.id,
                existingMacroName: exactIDMatch.name,
                reason: .matchingID
            )
        }

        let normalizedIncomingName = incoming.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedIncomingName.isEmpty else { return nil }

        if let nameAndCountMatch = existingMacros.first(where: { existing in
            existing.actions.count == incoming.actions.count
                && existing.name
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(normalizedIncomingName) == .orderedSame
        }) {
            return MacroImportDuplicateMatch(
                existingMacroID: nameAndCountMatch.id,
                existingMacroName: nameAndCountMatch.name,
                reason: .matchingNameAndActionCount
            )
        }

        return nil
    }

    private static func nextFreshUUID(avoiding usedIDs: Set<UUID>) -> UUID {
        var freshID = UUID()
        while usedIDs.contains(freshID) {
            freshID = UUID()
        }
        return freshID
    }
}
