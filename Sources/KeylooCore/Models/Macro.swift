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
    public let errorKind: MacroRunErrorKind
    public let message: String
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        macroID: UUID,
        macroName: String,
        failedActionID: UUID? = nil,
        failedStepIndex: Int? = nil,
        errorKind: MacroRunErrorKind,
        message: String,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.macroID = macroID
        self.macroName = macroName
        self.failedActionID = failedActionID
        self.failedStepIndex = failedStepIndex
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

public struct MacroImportPlan: Equatable, Sendable {
    public var importedMacros: [Macro]
    public var idMapping: [UUID: UUID]
    public var hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)]
    public var missingAppBundleIDs: [String]
    public var securityWarnings: [MacroImportSecurityWarning]
    public var strippedHotkeys: [StrippedImportHotkey]

    public init(
        importedMacros: [Macro],
        idMapping: [UUID: UUID],
        hotkeyConflicts: [(macroName: String, conflict: HotkeyConflict)],
        missingAppBundleIDs: [String],
        securityWarnings: [MacroImportSecurityWarning] = [],
        strippedHotkeys: [StrippedImportHotkey] = []
    ) {
        self.importedMacros = importedMacros
        self.idMapping = idMapping
        self.hotkeyConflicts = hotkeyConflicts
        self.missingAppBundleIDs = missingAppBundleIDs
        self.securityWarnings = securityWarnings
        self.strippedHotkeys = strippedHotkeys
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

    public static func == (lhs: MacroImportPlan, rhs: MacroImportPlan) -> Bool {
        lhs.importedMacros == rhs.importedMacros
            && lhs.idMapping == rhs.idMapping
            && lhs.missingAppBundleIDs == rhs.missingAppBundleIDs
            && lhs.securityWarnings == rhs.securityWarnings
            && lhs.strippedHotkeys == rhs.strippedHotkeys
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

    /// Remaps all macro & action UUIDs (guaranteeing unique UUIDs even for malformed bundles with duplicate IDs,
    /// while preserving internal `executeMacro` references), clamps unbounded parameters, inspects high-risk actions
    /// and `.openURL` targets, propagates privileged flags transitively across `.executeMacro` chains, strips unsafe
    /// or conflicting hotkeys, and collects missing app bundle IDs.
    public static func prepareImport(
        bundle: MacroExportBundle,
        existingMacros: [Macro],
        installedBundleIDs: Set<String>,
        globalActions: [(name: String, keystroke: Keystroke)] = [],
        allowedBrowserBundleIDs: Set<String>? = nil
    ) -> MacroImportPlan {
        var usedIDs = Set(existingMacros.map(\.id))
        var idMap: [UUID: UUID] = [:]
        var assignedIDs: [UUID] = []
        assignedIDs.reserveCapacity(bundle.macros.count)

        for macro in bundle.macros {
            var freshID = UUID()
            while usedIDs.contains(freshID) {
                freshID = UUID()
            }
            usedIDs.insert(freshID)
            assignedIDs.append(freshID)
            // Keep first-seen mapping for deterministic internal executeMacro resolution.
            if idMap[macro.id] == nil {
                idMap[macro.id] = freshID
            }
        }

        let importedIDSet = Set(assignedIDs)
        var existingByID: [UUID: Macro] = [:]
        var directPrivilegesByID: [UUID: PrivilegeFlags] = [:]
        var edgesByID: [UUID: [UUID]] = [:]

        for existing in existingMacros where existingByID[existing.id] == nil {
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

        var remapped: [Macro] = []
        remapped.reserveCapacity(bundle.macros.count)
        var conflicts: [(macroName: String, conflict: HotkeyConflict)] = []
        var missingApps = Set<String>()
        var securityWarnings: [MacroImportSecurityWarning] = []
        var strippedHotkeys: [StrippedImportHotkey] = []

        // Pass 1: remap IDs, sanitize actions, collect direct warnings and call-graph edges.
        for (index, original) in bundle.macros.enumerated() {
            var copy = original
            copy.id = assignedIDs[index]
            copy.repeatCount = MacroLimits.clampRepeatCount(original.repeatCount)
            copy.allowURLTrigger = false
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
            remapped.append(copy)
        }

        // Pass 2: compute transitive privilege & external-call reachability and validate/strip hotkeys.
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

        for index in remapped.indices {
            var copy = remapped[index]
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

            remapped[index] = copy
        }

        return MacroImportPlan(
            importedMacros: remapped,
            idMapping: idMap,
            hotkeyConflicts: conflicts,
            missingAppBundleIDs: missingApps.sorted(),
            securityWarnings: securityWarnings,
            strippedHotkeys: strippedHotkeys
        )
    }
}
