import Foundation

public struct MacroRunLog: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var durationSeconds: Double
    public var succeeded: Bool
    public var aborted: Bool
    public var errorMessage: String?
    public var executedActionCount: Int

    public init(
        id: UUID = UUID(),
        startedAt: Date = Date(),
        durationSeconds: Double,
        succeeded: Bool,
        aborted: Bool = false,
        errorMessage: String? = nil,
        executedActionCount: Int
    ) {
        self.id = id
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.succeeded = succeeded
        self.aborted = aborted
        self.errorMessage = errorMessage
        self.executedActionCount = executedActionCount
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
    public var runLogs: [MacroRunLog]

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
        runLogs: [MacroRunLog] = []
    ) {
        self.id = id
        self.name = name
        self.actions = actions
        self.repeatCount = max(1, repeatCount)
        self.startingAppBundleID = startingAppBundleID
        self.startedRecordingAt = startedRecordingAt
        self.stoppedRecordingAt = stoppedRecordingAt
        self.keyboardShortcut = keyboardShortcut
        self.keyboardShortcutScope = keyboardShortcutScope
        self.shouldResizeWindowsBeforeActions = shouldResizeWindowsBeforeActions
        self.shouldConvertAllClicksToCoordinate = shouldConvertAllClicksToCoordinate
        self.runLogs = runLogs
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

public struct MacroImportPlan: Equatable, Sendable {
    public var importedMacros: [Macro]
    public var idMapping: [UUID: UUID]
    public var hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)]
    public var missingAppBundleIDs: [String]

    public init(
        importedMacros: [Macro],
        idMapping: [UUID: UUID],
        hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)],
        missingAppBundleIDs: [String]
    ) {
        self.importedMacros = importedMacros
        self.idMapping = idMapping
        self.hotkeyConflicts = hotkeyConflicts
        self.missingAppBundleIDs = missingAppBundleIDs
    }

    public static func == (lhs: MacroImportPlan, rhs: MacroImportPlan) -> Bool {
        lhs.importedMacros == rhs.importedMacros
            && lhs.idMapping == rhs.idMapping
            && lhs.missingAppBundleIDs == rhs.missingAppBundleIDs
            && lhs.hotkeyConflicts.count == rhs.hotkeyConflicts.count
            && zip(lhs.hotkeyConflicts, rhs.hotkeyConflicts).allSatisfy {
                $0.macroName == $1.macroName && $0.conflict == $1.conflict
            }
    }
}

public enum MacroImporter {
    /// Remaps all macro & action UUIDs (preserving internal `executeMacro` references),
    /// detects hotkey conflicts against existing macros, and collects missing app bundle IDs.
    public static func prepareImport(
        bundle: MacroExportBundle,
        existingMacros: [Macro],
        installedBundleIDs: Set<String>,
        globalActions: [(name: String, keystroke: Keystroke)] = []
    ) -> MacroImportPlan {
        var idMap: [UUID: UUID] = [:]
        for macro in bundle.macros {
            idMap[macro.id] = UUID()
        }

        var remapped: [Macro] = []
        var conflicts: [(macroName: String, conflict: HotkeyConflict)] = []
        var missingApps = Set<String>()
        var combinedExisting = existingMacros

        for original in bundle.macros {
            var copy = original
            copy.id = idMap[original.id] ?? UUID()
            copy.runLogs = []
            copy.actions = original.actions.map { action in
                var actionCopy = action
                actionCopy.id = UUID()
                if case .executeMacro(let targetID) = actionCopy.kind,
                   let mappedTarget = idMap[targetID] {
                    actionCopy.kind = .executeMacro(macroID: mappedTarget)
                }
                return actionCopy
            }

            if let shortcut = copy.keyboardShortcut {
                let found = HotkeyValidator.validate(
                    shortcut,
                    scope: copy.keyboardShortcutScope,
                    forMacroID: copy.id,
                    against: combinedExisting,
                    globalActions: globalActions
                )
                for c in found {
                    conflicts.append((macroName: copy.name, conflict: c))
                }
            }

            for bundleID in copy.referencedAppBundleIDs where !installedBundleIDs.contains(bundleID) {
                missingApps.insert(bundleID)
            }

            remapped.append(copy)
            combinedExisting.append(copy)
        }

        return MacroImportPlan(
            importedMacros: remapped,
            idMapping: idMap,
            hotkeyConflicts: conflicts,
            missingAppBundleIDs: missingApps.sorted()
        )
    }
}
