import CryptoKit
import Foundation

public enum MacroSyncError: LocalizedError, Equatable {
    case invalidSyncFolder(String)
    case syncFolderNotWritable(String)
    case unsupportedSyncFileType(String)
    case unsupportedSchemaVersion(Int)
    case corruptedRemoteEnvelope(String)
    case corruptedLocalSyncState(detail: String, quarantineBackupURL: URL?)
    case coordinationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSyncFolder(let path):
            return "Sync folder is invalid or does not exist: \(path)"
        case .syncFolderNotWritable(let path):
            return "Sync folder is not writable: \(path)"
        case .unsupportedSyncFileType(let path):
            return "Sync file must be a regular file (symlinks, directories, and special files are not supported): "
                + path
        case .unsupportedSchemaVersion(let version):
            return "Synced library uses unsupported schema version \(version)."
        case .corruptedRemoteEnvelope(let detail):
            return "Synced library file is corrupted and was not overwritten: \(detail)"
        case .corruptedLocalSyncState(let detail, let quarantineBackupURL):
            if let quarantineBackupURL {
                return "Local sync state was corrupted and quarantined to \(quarantineBackupURL.lastPathComponent). "
                    + "Sync was halted to prevent resurrecting deleted macros: \(detail)"
            }
            return "Local sync state was corrupted. Sync was halted to prevent resurrecting deleted macros: \(detail)"
        case .coordinationFailed(let detail):
            return "File coordination failed: \(detail)"
        }
    }
}

public struct MacroSyncMetadata: Codable, Equatable, Hashable, Sendable {
    public var modifiedAt: Date
    public var modifiedByDeviceID: String
    public var contentHash: String

    public init(modifiedAt: Date = Date(), modifiedByDeviceID: String = "", contentHash: String = "") {
        self.modifiedAt = modifiedAt
        self.modifiedByDeviceID = modifiedByDeviceID
        self.contentHash = contentHash
    }
}

public struct MacroSyncTombstone: Codable, Equatable, Hashable, Sendable {
    public var macroID: UUID
    public var deletedAt: Date
    public var deletedByDeviceID: String

    public init(macroID: UUID, deletedAt: Date = Date(), deletedByDeviceID: String = "") {
        self.macroID = macroID
        self.deletedAt = deletedAt
        self.deletedByDeviceID = deletedByDeviceID
    }
}

public struct MacroSyncRecord: Codable, Equatable, Sendable {
    public var macro: Macro
    public var modifiedAt: Date
    public var modifiedByDeviceID: String

    public init(macro: Macro, modifiedAt: Date = Date(), modifiedByDeviceID: String = "") {
        self.macro = macro
        self.modifiedAt = modifiedAt
        self.modifiedByDeviceID = modifiedByDeviceID
    }
}

public struct MacroSyncEnvelope: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var updatedAt: Date
    public var deviceID: String
    public var records: [MacroSyncRecord]
    public var tombstones: [MacroSyncTombstone]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        updatedAt: Date = Date(),
        deviceID: String,
        records: [MacroSyncRecord],
        tombstones: [MacroSyncTombstone] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deviceID = deviceID
        self.records = records
        self.tombstones = tombstones
    }
}

public struct MacroLocalSyncState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var deviceID: String
    public var macroMetadata: [UUID: MacroSyncMetadata]
    public var lastSyncedHashes: [UUID: String]
    public var tombstones: [UUID: MacroSyncTombstone]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        deviceID: String = UUID().uuidString.lowercased(),
        macroMetadata: [UUID: MacroSyncMetadata] = [:],
        lastSyncedHashes: [UUID: String] = [:],
        tombstones: [UUID: MacroSyncTombstone] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.deviceID = deviceID
        self.macroMetadata = macroMetadata
        self.lastSyncedHashes = lastSyncedHashes
        self.tombstones = tombstones
    }
}

public struct MacroSyncMergeResult: Equatable, Sendable {
    public var mergedMacros: [Macro]
    public var updatedState: MacroLocalSyncState
    public var mergedEnvelope: MacroSyncEnvelope
    public var conflictCopies: [Macro]
    public var didChangeLocalMacros: Bool
    public var shouldWriteRemoteEnvelope: Bool

    public init(
        mergedMacros: [Macro],
        updatedState: MacroLocalSyncState,
        mergedEnvelope: MacroSyncEnvelope,
        conflictCopies: [Macro],
        didChangeLocalMacros: Bool,
        shouldWriteRemoteEnvelope: Bool
    ) {
        self.mergedMacros = mergedMacros
        self.updatedState = updatedState
        self.mergedEnvelope = mergedEnvelope
        self.conflictCopies = conflictCopies
        self.didChangeLocalMacros = didChangeLocalMacros
        self.shouldWriteRemoteEnvelope = shouldWriteRemoteEnvelope
    }
}

public enum MacroSyncCodec {
    public static func makeEncoder(prettyPrinted: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.formatISO8601(date))
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = Self.parseISO8601(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date string: \(string)"
            )
        }
        return decoder
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func parseISO8601(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
}

public enum MacroSyncMerger {
    /// Default retention window for soft-delete tombstones (90 days).
    public static let defaultTombstoneRetentionSeconds: TimeInterval = 90 * 24 * 60 * 60

    /// Produces a copy of `macro` safe for shared sync storage:
    /// runs `MacroStorePersistence.sanitizeForPersistence`, strips `runLogs`, and disables `allowURLTrigger`.
    public static func stripDeviceLocalState(_ macro: Macro) -> Macro {
        var sanitized = MacroStorePersistence.sanitizeForPersistence([macro]).first ?? macro
        sanitized.runLogs = []
        sanitized.allowURLTrigger = false
        return sanitized
    }

    /// Computes a deterministic SHA-256 content hash over the synced fields of a macro
    /// (excluding `runLogs` and `allowURLTrigger`).
    public static func syncContentHash(for macro: Macro) -> String {
        let stripped = stripDeviceLocalState(macro)
        let encoder = MacroSyncCodec.makeEncoder(prettyPrinted: false)
        guard let data = try? encoder.encode(stripped) else {
            return stripped.id.uuidString.lowercased()
        }
        return MacroSyncCodec.sha256Hex(of: data)
    }

    /// Reconciles `localMacros` into `state`, updating `modifiedAt` only for macros whose synced content
    /// actually changed, and recording soft-delete tombstones for removed macro UUIDs.
    public static func reconcileLocalMacros(
        _ localMacros: [Macro],
        state: inout MacroLocalSyncState,
        now: Date = Date()
    ) {
        let deduplicated = MacroStorePersistence.deduplicateIDs(localMacros)
        var currentIDs = Set<UUID>()

        for macro in deduplicated {
            currentIDs.insert(macro.id)
            let hash = syncContentHash(for: macro)
            if let existing = state.macroMetadata[macro.id], existing.contentHash == hash {
                continue
            }
            state.macroMetadata[macro.id] = MacroSyncMetadata(
                modifiedAt: now,
                modifiedByDeviceID: state.deviceID,
                contentHash: hash
            )
            state.tombstones.removeValue(forKey: macro.id)
        }

        let removedIDs = Set(state.macroMetadata.keys).subtracting(currentIDs)
        for removedID in removedIDs {
            state.macroMetadata.removeValue(forKey: removedID)
            state.tombstones[removedID] = MacroSyncTombstone(
                macroID: removedID,
                deletedAt: now,
                deletedByDeviceID: state.deviceID
            )
        }
    }

    /// Builds a sanitized `MacroSyncEnvelope` from local macros and reconciled state.
    public static func makeEnvelope(
        from localMacros: [Macro],
        state: MacroLocalSyncState,
        now: Date = Date()
    ) -> MacroSyncEnvelope {
        let deduplicated = MacroStorePersistence.deduplicateIDs(localMacros)
        let records: [MacroSyncRecord] = deduplicated.map { macro in
            let meta = state.macroMetadata[macro.id]
            return MacroSyncRecord(
                macro: stripDeviceLocalState(macro),
                modifiedAt: meta?.modifiedAt ?? now,
                modifiedByDeviceID: meta?.modifiedByDeviceID ?? state.deviceID
            )
        }
        let sortedTombstones = state.tombstones.values.sorted { lhs, rhs in
            if lhs.deletedAt != rhs.deletedAt {
                return lhs.deletedAt > rhs.deletedAt
            }
            return lhs.macroID.uuidString < rhs.macroID.uuidString
        }
        return MacroSyncEnvelope(
            schemaVersion: MacroSyncEnvelope.currentSchemaVersion,
            updatedAt: now,
            deviceID: state.deviceID,
            records: records,
            tombstones: sortedTombstones
        )
    }

    /// Deterministically merges local macros & local sync state with a remote `MacroSyncEnvelope`.
    /// - Preserves local `runLogs` and local `allowURLTrigger` for existing local macros.
    /// - Forces `allowURLTrigger = false` and `runLogs = []` for newly received remote macros.
    /// - Preserves displaced revisions on concurrent same-macro edits as named conflict copies.
    /// - Resolves soft-delete tombstones by timestamp so deletions propagate and newer edits win.
    public static func merge(
        localMacros: [Macro],
        localState: MacroLocalSyncState,
        remoteEnvelope: MacroSyncEnvelope,
        now: Date = Date(),
        tombstoneRetentionSeconds: TimeInterval = defaultTombstoneRetentionSeconds
    ) -> MacroSyncMergeResult {
        var nextState = localState
        let deduplicatedLocal = MacroStorePersistence.deduplicateIDs(localMacros)
        reconcileLocalMacros(deduplicatedLocal, state: &nextState, now: now)

        let localByID = Dictionary(uniqueKeysWithValues: deduplicatedLocal.map { ($0.id, $0) })
        var remoteRecordByID: [UUID: MacroSyncRecord] = [:]
        var remoteOrder: [UUID] = []
        for record in remoteEnvelope.records {
            if let existing = remoteRecordByID[record.macro.id] {
                if isNewer(
                    candidateDate: record.modifiedAt,
                    candidateDevice: record.modifiedByDeviceID,
                    thanDate: existing.modifiedAt,
                    thanDevice: existing.modifiedByDeviceID
                ) {
                    remoteRecordByID[record.macro.id] = record
                }
            } else {
                remoteRecordByID[record.macro.id] = record
                remoteOrder.append(record.macro.id)
            }
        }

        var remoteTombstoneByID: [UUID: MacroSyncTombstone] = [:]
        for tombstone in remoteEnvelope.tombstones {
            if let existing = remoteTombstoneByID[tombstone.macroID] {
                if tombstone.deletedAt > existing.deletedAt {
                    remoteTombstoneByID[tombstone.macroID] = tombstone
                }
            } else {
                remoteTombstoneByID[tombstone.macroID] = tombstone
            }
        }

        // Preserve local ordering first, then append new remote IDs in remote order.
        var orderedIDs: [UUID] = []
        var seenIDs = Set<UUID>()
        for macro in deduplicatedLocal where seenIDs.insert(macro.id).inserted {
            orderedIDs.append(macro.id)
        }
        for remoteID in remoteOrder where seenIDs.insert(remoteID).inserted {
            orderedIDs.append(remoteID)
        }

        var mergedMacros: [Macro] = []
        var nextMetadata: [UUID: MacroSyncMetadata] = [:]
        var nextLastSyncedHashes: [UUID: String] = [:]
        var nextTombstones: [UUID: MacroSyncTombstone] = [:]
        var conflictCopies: [Macro] = []
        var shouldWriteRemote = false

        for id in orderedIDs {
            let localMacro = localByID[id]
            let remoteRecord = remoteRecordByID[id]

            switch (localMacro, remoteRecord) {
            case (let local?, let remote?):
                let localMeta =
                    nextState.macroMetadata[id]
                    ?? MacroSyncMetadata(
                        modifiedAt: now,
                        modifiedByDeviceID: nextState.deviceID,
                        contentHash: syncContentHash(for: local)
                    )
                let remoteSanitized = stripDeviceLocalState(remote.macro)
                let remoteHash = syncContentHash(for: remoteSanitized)
                let localHash = localMeta.contentHash

                if localHash == remoteHash {
                    let chosenDate = max(localMeta.modifiedAt, remote.modifiedAt)
                    let chosenDevice =
                        remote.modifiedAt > localMeta.modifiedAt
                        ? remote.modifiedByDeviceID
                        : localMeta.modifiedByDeviceID
                    mergedMacros.append(local)
                    nextMetadata[id] = MacroSyncMetadata(
                        modifiedAt: chosenDate,
                        modifiedByDeviceID: chosenDevice,
                        contentHash: localHash
                    )
                    nextLastSyncedHashes[id] = localHash
                } else {
                    let baseHash = nextState.lastSyncedHashes[id]
                    if let baseHash, baseHash == localHash {
                        // Only remote changed since last sync.
                        var applied = remoteSanitized
                        applied.runLogs = local.runLogs
                        applied.allowURLTrigger = local.allowURLTrigger
                        mergedMacros.append(applied)
                        nextMetadata[id] = MacroSyncMetadata(
                            modifiedAt: remote.modifiedAt,
                            modifiedByDeviceID: remote.modifiedByDeviceID,
                            contentHash: remoteHash
                        )
                        nextLastSyncedHashes[id] = remoteHash
                    } else if let baseHash, baseHash == remoteHash {
                        // Only local changed since last sync.
                        mergedMacros.append(local)
                        nextMetadata[id] = localMeta
                        nextLastSyncedHashes[id] = localHash
                        shouldWriteRemote = true
                    } else {
                        // Concurrent edit conflict: keep newer revision, save displaced as conflict copy.
                        let localWins = isNewer(
                            candidateDate: localMeta.modifiedAt,
                            candidateDevice: localMeta.modifiedByDeviceID,
                            thanDate: remote.modifiedAt,
                            thanDevice: remote.modifiedByDeviceID
                        )
                        if localWins {
                            mergedMacros.append(local)
                            nextMetadata[id] = localMeta
                            nextLastSyncedHashes[id] = localHash
                            let copy = makeConflictCopy(from: remoteSanitized, at: now)
                            conflictCopies.append(copy)
                        } else {
                            var winner = remoteSanitized
                            winner.runLogs = local.runLogs
                            winner.allowURLTrigger = local.allowURLTrigger
                            mergedMacros.append(winner)
                            nextMetadata[id] = MacroSyncMetadata(
                                modifiedAt: remote.modifiedAt,
                                modifiedByDeviceID: remote.modifiedByDeviceID,
                                contentHash: remoteHash
                            )
                            nextLastSyncedHashes[id] = remoteHash
                            let copy = makeConflictCopy(from: stripDeviceLocalState(local), at: now)
                            conflictCopies.append(copy)
                        }
                        shouldWriteRemote = true
                    }
                }

            case (nil, let remote?):
                let remoteSanitized = stripDeviceLocalState(remote.macro)
                let remoteHash = syncContentHash(for: remoteSanitized)
                if let localTombstone = nextState.tombstones[id],
                    localTombstone.deletedAt >= remote.modifiedAt
                {
                    // Local deletion is newer than or equal to remote revision.
                    nextTombstones[id] = localTombstone
                    shouldWriteRemote = true
                } else {
                    // Brand-new remote macro or remote edit newer than local tombstone.
                    // Device-local state is always clean (runLogs = [], allowURLTrigger = false).
                    mergedMacros.append(remoteSanitized)
                    nextMetadata[id] = MacroSyncMetadata(
                        modifiedAt: remote.modifiedAt,
                        modifiedByDeviceID: remote.modifiedByDeviceID,
                        contentHash: remoteHash
                    )
                    nextLastSyncedHashes[id] = remoteHash
                }

            case (let local?, nil):
                let localMeta =
                    nextState.macroMetadata[id]
                    ?? MacroSyncMetadata(
                        modifiedAt: now,
                        modifiedByDeviceID: nextState.deviceID,
                        contentHash: syncContentHash(for: local)
                    )
                if let remoteTombstone = remoteTombstoneByID[id],
                    remoteTombstone.deletedAt >= localMeta.modifiedAt
                {
                    // Remote deletion is newer than or equal to local revision.
                    nextTombstones[id] = remoteTombstone
                } else {
                    // Brand-new local macro or local edit newer than remote tombstone.
                    mergedMacros.append(local)
                    nextMetadata[id] = localMeta
                    nextLastSyncedHashes[id] = localMeta.contentHash
                    shouldWriteRemote = true
                }

            case (nil, nil):
                break
            }
        }

        // Append conflict copies and register their sync metadata.
        for copy in conflictCopies {
            let copyHash = syncContentHash(for: copy)
            mergedMacros.append(copy)
            nextMetadata[copy.id] = MacroSyncMetadata(
                modifiedAt: now,
                modifiedByDeviceID: nextState.deviceID,
                contentHash: copyHash
            )
            nextLastSyncedHashes[copy.id] = copyHash
        }

        // Merge remaining tombstones for IDs not present in mergedMacros.
        let activeIDs = Set(mergedMacros.map(\.id))
        let allTombstoneIDs = Set(nextState.tombstones.keys).union(remoteTombstoneByID.keys)
        let cutoff = now.addingTimeInterval(-max(0, tombstoneRetentionSeconds))

        for tombstoneID in allTombstoneIDs where !activeIDs.contains(tombstoneID) {
            let localTombstone = nextState.tombstones[tombstoneID]
            let remoteTombstone = remoteTombstoneByID[tombstoneID]
            let chosen: MacroSyncTombstone?
            switch (localTombstone, remoteTombstone) {
            case (let local?, let remote?):
                chosen = local.deletedAt >= remote.deletedAt ? local : remote
            case (let local?, nil):
                chosen = local
                shouldWriteRemote = true
            case (nil, let remote?):
                chosen = remote
            case (nil, nil):
                chosen = nil
            }
            if let chosen, chosen.deletedAt >= cutoff {
                nextTombstones[tombstoneID] = chosen
            }
        }

        nextState.macroMetadata = nextMetadata
        nextState.lastSyncedHashes = nextLastSyncedHashes
        nextState.tombstones = nextTombstones

        let mergedEnvelope = makeEnvelope(from: mergedMacros, state: nextState, now: now)
        let didChangeLocalMacros = mergedMacros != deduplicatedLocal

        return MacroSyncMergeResult(
            mergedMacros: mergedMacros,
            updatedState: nextState,
            mergedEnvelope: mergedEnvelope,
            conflictCopies: conflictCopies,
            didChangeLocalMacros: didChangeLocalMacros,
            shouldWriteRemoteEnvelope: shouldWriteRemote
        )
    }

    /// Reconciles local edits, additions, and deletions made while an async sync pass was in flight
    /// against the `mergedMacros` produced from `snapshot`, ensuring in-flight local edits survive
    /// sync completion while still incorporating remote additions and edits to untouched macros.
    public static func reconcileInFlightLocalEdits(
        snapshot: [Macro],
        currentLocalMacros: [Macro],
        mergedMacros: [Macro]
    ) -> [Macro] {
        let dedupSnapshot = MacroStorePersistence.deduplicateIDs(snapshot)
        let dedupCurrent = MacroStorePersistence.deduplicateIDs(currentLocalMacros)
        let dedupMerged = MacroStorePersistence.deduplicateIDs(mergedMacros)

        let snapshotByID = Dictionary(uniqueKeysWithValues: dedupSnapshot.map { ($0.id, $0) })
        let currentByID = Dictionary(uniqueKeysWithValues: dedupCurrent.map { ($0.id, $0) })
        let mergedByID = Dictionary(uniqueKeysWithValues: dedupMerged.map { ($0.id, $0) })

        var result: [Macro] = []
        result.reserveCapacity(max(dedupCurrent.count, dedupMerged.count))

        for current in dedupCurrent {
            if let snap = snapshotByID[current.id] {
                if current != snap {
                    // Edited locally while sync was in flight: preserve the in-flight edit.
                    result.append(current)
                } else if let merged = mergedByID[current.id] {
                    // Untouched locally: accept the merged revision.
                    result.append(merged)
                }
                // Otherwise, untouched locally and deleted remotely via tombstone: omit.
            } else {
                // Added locally while sync was in flight: preserve it.
                result.append(current)
            }
        }

        // Append brand-new remote macros and conflict copies that were not in the pre-sync snapshot.
        for merged in dedupMerged where snapshotByID[merged.id] == nil && currentByID[merged.id] == nil {
            result.append(merged)
        }

        return result
    }

    private static func isNewer(
        candidateDate: Date,
        candidateDevice: String,
        thanDate: Date,
        thanDevice: String
    ) -> Bool {
        if candidateDate != thanDate {
            return candidateDate > thanDate
        }
        return candidateDevice >= thanDevice
    }

    private static func makeConflictCopy(from macro: Macro, at date: Date) -> Macro {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stamp = formatter.string(from: date)

        var copy = stripDeviceLocalState(macro)
        copy.id = UUID()
        copy.name = "\(macro.name) (Conflict Copy \(stamp))"
        copy.keyboardShortcut = nil
        copy.allowURLTrigger = false
        copy.runLogs = []
        copy.actions = copy.actions.map { action in
            var duplicated = action
            duplicated.id = UUID()
            return duplicated
        }
        return copy
    }
}

public struct MacroSyncStateStore: Sendable {
    private static let storeDirectoryPermissionsMode = 0o700
    private static let storeFilePermissionsMode = 0o600

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultStateURL(for storeFileURL: URL) -> URL {
        storeFileURL.deletingLastPathComponent().appendingPathComponent("sync-state.json")
    }

    public func load() throws -> MacroLocalSyncState {
        let data: Data
        do {
            guard let rawData = try MacroStorePersistence.readRegularFileData(at: fileURL) else {
                return MacroLocalSyncState()
            }
            data = rawData
        } catch {
            let backupURL = quarantineCorruptedState(from: nil)
            throw MacroSyncError.corruptedLocalSyncState(
                detail: error.localizedDescription,
                quarantineBackupURL: backupURL
            )
        }

        do {
            return try MacroSyncCodec.makeDecoder().decode(MacroLocalSyncState.self, from: data)
        } catch {
            let backupURL = quarantineCorruptedState(from: data)
            throw MacroSyncError.corruptedLocalSyncState(
                detail: error.localizedDescription,
                quarantineBackupURL: backupURL
            )
        }
    }

    public func save(_ state: MacroLocalSyncState) throws {
        let directory = fileURL.deletingLastPathComponent()
        try MacroStorePersistence.ensureStoreDirectory(at: directory)
        let data = try MacroSyncCodec.makeEncoder(prettyPrinted: false).encode(state)
        try MacroStorePersistence.writeAtomicallyProtected(data, to: fileURL)
    }

    private func quarantineCorruptedState(from data: Data?) -> URL? {
        let directory = fileURL.deletingLastPathComponent()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let timestamp = formatter.string(from: Date())
        let baseName = fileURL.deletingPathExtension().lastPathComponent
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let backupURL = directory.appendingPathComponent("\(baseName).corrupted-\(timestamp)-\(suffix).json")

        do {
            try MacroStorePersistence.ensureStoreDirectory(at: directory)
            if let data {
                try MacroStorePersistence.writeAtomicallyProtected(data, to: backupURL)
                return backupURL
            }
            if !MacroStorePersistence.isSymbolicLink(at: fileURL) {
                try FileManager.default.copyItem(at: fileURL, to: backupURL)
                try FileManager.default.setAttributes(
                    [.posixPermissions: Self.storeFilePermissionsMode],
                    ofItemAtPath: backupURL.path
                )
                return backupURL
            }
            return nil
        } catch {
            return nil
        }
    }
}
