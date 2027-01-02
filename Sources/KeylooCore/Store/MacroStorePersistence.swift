import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

public enum MacroStoreError: LocalizedError, Equatable {
    case bundleTooLarge(sizeBytes: Int, maxBytes: Int)
    case tooManyMacrosInBundle(count: Int, maxCount: Int)
    case unsupportedBundleFileType
    case invalidBundleFormat(reason: String)
    case unreadableBundleFile(reason: String)

    public var errorDescription: String? {
        switch self {
        case .bundleTooLarge(let sizeBytes, let maxBytes):
            let actualSize = Self.formatMegabyteSize(sizeBytes)
            let maxSize = Self.formatMegabyteSize(maxBytes)
            return "This macro bundle is too large (\(actualSize); maximum allowed is \(maxSize)). "
                + "Export fewer macros per file and try again."
        case .tooManyMacrosInBundle(let count, let maxCount):
            return "This macro bundle contains \(count) macros (maximum allowed is \(maxCount)). "
                + "Split your macros into smaller bundles and try again."
        case .unsupportedBundleFileType:
            return "This item cannot be imported because it is not a regular file. "
                + "Choose a saved .keyloo, .keysmith, or .json file."
        case .invalidBundleFormat(let reason):
            return "\(reason) Export a fresh .keyloo or .keysmith bundle and try importing again."
        case .unreadableBundleFile(let reason):
            return "\(reason) Check that the file exists and you have permission to read it, then try again."
        }
    }

    private static func formatMegabyteSize(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(max(0, bytes)))
    }
}

public struct MacroStoreLoadResult: Equatable, Sendable {
    public var macros: [Macro]
    public var skippedEntryCount: Int
    public var quarantineBackupURL: URL?
    public var loadErrorMessage: String?

    public init(
        macros: [Macro],
        skippedEntryCount: Int = 0,
        quarantineBackupURL: URL? = nil,
        loadErrorMessage: String? = nil
    ) {
        self.macros = macros
        self.skippedEntryCount = skippedEntryCount
        self.quarantineBackupURL = quarantineBackupURL
        self.loadErrorMessage = loadErrorMessage
    }

    public var hadCorruption: Bool {
        loadErrorMessage != nil || skippedEntryCount > 0 || quarantineBackupURL != nil
    }
}

public struct LoadedMacroBundle: Equatable, Sendable {
    public var bundle: MacroExportBundle
    public var sourceFormat: MacroImportSourceFormat
    public var unsupportedActionWarnings: [MacroImportUnsupportedActionWarning]

    public init(
        bundle: MacroExportBundle,
        sourceFormat: MacroImportSourceFormat,
        unsupportedActionWarnings: [MacroImportUnsupportedActionWarning] = []
    ) {
        self.bundle = bundle
        self.sourceFormat = sourceFormat
        self.unsupportedActionWarnings = unsupportedActionWarnings
    }
}

public struct MacroStorePersistence: Sendable {
    private static let storeDirectoryPermissionsMode = 0o700
    private static let storeFilePermissionsMode = 0o600
    private static let bundleReadChunkSize = 64 * 1024

    public var fileURL: URL

    public init(fileURL: URL = Self.defaultStoreURL()) {
        self.fileURL = fileURL
    }

    public static func defaultStoreURL() -> URL {
        let appSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return
            appSupport
            .appendingPathComponent("Keyloo", isDirectory: true)
            .appendingPathComponent("macros.json")
    }

    public var rollingBackupURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("macros.backup.json")
    }

    public func load() throws -> [Macro] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return StarterMacros.defaults()
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = Self.makeDecoder()
        let decoded = try decoder.decode([Macro].self, from: data)
        return Self.deduplicateIDs(decoded)
    }

    /// Loads the macro store, quarantining the original file to a timestamped backup and attempting
    /// per-entry recovery if full JSON decoding fails.
    public func loadWithRecovery() -> MacroStoreLoadResult {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return MacroStoreLoadResult(macros: StarterMacros.defaults())
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            let backupURL = createQuarantineBackup(from: nil)
            return MacroStoreLoadResult(
                macros: StarterMacros.defaults(),
                skippedEntryCount: 0,
                quarantineBackupURL: backupURL,
                loadErrorMessage: error.localizedDescription
            )
        }

        let decoder = Self.makeDecoder()
        do {
            let decoded = try decoder.decode([Macro].self, from: data)
            return MacroStoreLoadResult(macros: Self.deduplicateIDs(decoded))
        } catch let decodeError {
            let backupURL = createQuarantineBackup(from: data)

            // Attempt per-entry recovery when the top-level JSON is an array.
            var recovered: [Macro] = []
            var skippedCount = 0
            if let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
                for element in rawArray {
                    guard JSONSerialization.isValidJSONObject(element),
                        let itemData = try? JSONSerialization.data(withJSONObject: element),
                        let macro = try? decoder.decode(Macro.self, from: itemData)
                    else {
                        skippedCount += 1
                        continue
                    }
                    recovered.append(macro)
                }
            }

            let finalMacros = recovered.isEmpty ? StarterMacros.defaults() : Self.deduplicateIDs(recovered)
            return MacroStoreLoadResult(
                macros: finalMacros,
                skippedEntryCount: skippedCount,
                quarantineBackupURL: backupURL,
                loadErrorMessage: decodeError.localizedDescription
            )
        }
    }

    public func save(_ macros: [Macro]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try Self.ensureStoreDirectory(at: directory)

        let sanitized = Self.sanitizeForPersistence(macros)
        let encoder = Self.makeEncoder(outputFormatting: [])
        let data = try encoder.encode(sanitized)

        let stagedURL = directory.appendingPathComponent(".\(fileURL.lastPathComponent).tmp-\(UUID().uuidString)")
        var stagedMoved = false
        defer {
            if !stagedMoved {
                try? FileManager.default.removeItem(at: stagedURL)
            }
        }

        try Self.writeStagedProtectedData(data, to: stagedURL)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            Self.rotateRollingBackup(from: fileURL, to: rollingBackupURL)
        }

        try Self.posixRename(from: stagedURL, to: fileURL)
        stagedMoved = true
    }

    public func exportBundle(_ bundle: MacroExportBundle, to url: URL) throws {
        var sanitizedBundle = bundle
        sanitizedBundle.macros = Self.sanitizeForPersistence(bundle.macros)
        let encoder = Self.makeEncoder(outputFormatting: [.prettyPrinted, .sortedKeys])
        let data = try encoder.encode(sanitizedBundle)
        try data.write(to: url, options: [.atomic])
    }

    public func loadBundle(from url: URL) throws -> MacroExportBundle {
        let data = try Self.readBoundedBundleData(from: url)
        let decoder = Self.makeDecoder()
        let bundle = try decoder.decode(MacroExportBundle.self, from: data)
        if bundle.macros.count > MacroLimits.maxMacrosPerBundle {
            throw MacroStoreError.tooManyMacrosInBundle(
                count: bundle.macros.count,
                maxCount: MacroLimits.maxMacrosPerBundle
            )
        }
        return bundle
    }

    /// Loads either a native `.keyloo` bundle or a `.keysmith` macro library, enforcing regular-file,
    /// bundle size (`MacroLimits.maxBundleFileSizeBytes`), and macro count (`MacroLimits.maxMacrosPerBundle`) limits.
    public func loadImportBundle(from url: URL) throws -> LoadedMacroBundle {
        let data: Data
        do {
            data = try Self.readBoundedBundleData(from: url)
        } catch let storeError as MacroStoreError {
            throw storeError
        } catch {
            throw Self.mapImportReadError(error)
        }

        let ext = url.pathExtension.lowercased()

        if ext == "keysmith" {
            let result = try KeysmithImportAdapter.decode(data: data)
            return LoadedMacroBundle(
                bundle: result.bundle,
                sourceFormat: .keysmith,
                unsupportedActionWarnings: result.unsupportedActionWarnings
            )
        }

        let decoder = Self.makeDecoder()
        do {
            let bundle = try decoder.decode(MacroExportBundle.self, from: data)
            if bundle.macros.count > MacroLimits.maxMacrosPerBundle {
                throw MacroStoreError.tooManyMacrosInBundle(
                    count: bundle.macros.count,
                    maxCount: MacroLimits.maxMacrosPerBundle
                )
            }
            return LoadedMacroBundle(
                bundle: bundle,
                sourceFormat: .keyloo,
                unsupportedActionWarnings: []
            )
        } catch let keylooError {
            if let storeError = keylooError as? MacroStoreError {
                throw storeError
            }
            if ext == "json", let keysmithResult = try? KeysmithImportAdapter.decode(data: data) {
                return LoadedMacroBundle(
                    bundle: keysmithResult.bundle,
                    sourceFormat: .keysmith,
                    unsupportedActionWarnings: keysmithResult.unsupportedActionWarnings
                )
            }
            throw Self.mapImportDecodeError(keylooError)
        }
    }

    private static func mapImportReadError(_ error: Error) -> MacroStoreError {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case ENOENT:
                return .unreadableBundleFile(reason: "The selected macro file could not be found.")
            case EACCES, EPERM:
                return .unreadableBundleFile(reason: "Keyloo does not have permission to read the selected file.")
            default:
                break
            }
        }
        return .unreadableBundleFile(reason: "Keyloo could not read the selected macro file.")
    }

    private static func mapImportDecodeError(_ error: Error) -> MacroStoreError {
        guard let decodingError = error as? DecodingError else {
            return .invalidBundleFormat(reason: "This file is not a valid Keyloo macro bundle.")
        }
        switch decodingError {
        case .dataCorrupted:
            return .invalidBundleFormat(reason: "This file is damaged or not valid JSON.")
        case .keyNotFound(let key, _):
            return .invalidBundleFormat(
                reason: "This file is missing required macro data (\"\(key.stringValue)\") "
                    + "and is not a valid Keyloo bundle."
            )
        case .typeMismatch:
            return .invalidBundleFormat(
                reason: "This file has an unexpected structure and is not a valid Keyloo bundle."
            )
        case .valueNotFound:
            return .invalidBundleFormat(
                reason: "This file is missing required values and is not a valid Keyloo bundle."
            )
        @unknown default:
            return .invalidBundleFormat(reason: "This file is not a valid Keyloo macro bundle.")
        }
    }

    /// Scrubs hidden clipboard text from `.currentClipboard` paste actions and `AXElementTarget.valuePreview`
    /// from `.systemClick` actions before writing to disk or exporting.
    public static func sanitizeForPersistence(_ macros: [Macro]) -> [Macro] {
        guard macros.contains(where: macroNeedsSanitization) else {
            return macros
        }

        var sanitizedMacros = macros
        for macroIndex in sanitizedMacros.indices {
            guard macroNeedsSanitization(sanitizedMacros[macroIndex]) else {
                continue
            }
            var actions = sanitizedMacros[macroIndex].actions
            for actionIndex in actions.indices {
                guard actionNeedsSanitization(actions[actionIndex]) else {
                    continue
                }
                actions[actionIndex] = sanitizeAction(actions[actionIndex])
            }
            sanitizedMacros[macroIndex].actions = actions
        }
        return sanitizedMacros
    }

    private static func macroNeedsSanitization(_ macro: Macro) -> Bool {
        macro.actions.contains(where: actionNeedsSanitization)
    }

    private static func actionNeedsSanitization(_ action: MacroAction) -> Bool {
        switch action.kind {
        case .pasteText(let text, .currentClipboard):
            return !text.isEmpty
        case .systemClick(_, _, _, _, let elementTarget, _, _, _):
            return elementTarget?.valuePreview != nil
        default:
            return false
        }
    }

    private static func sanitizeAction(_ action: MacroAction) -> MacroAction {
        var actionCopy = action
        switch actionCopy.kind {
        case .pasteText(_, .currentClipboard):
            actionCopy.kind = .pasteText(text: "", strategy: .currentClipboard)
        case .systemClick(
            let button,
            let clickCount,
            let modifiers,
            let strategy,
            let elementTarget,
            let windowRelative,
            let screenPoint,
            let originalWindowSize
        ):
            var sanitizedTarget = elementTarget
            sanitizedTarget?.valuePreview = nil
            actionCopy.kind = .systemClick(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: strategy,
                elementTarget: sanitizedTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize
            )
        default:
            break
        }
        return actionCopy
    }

    /// Ensures every macro in the array has a distinct UUID.
    public static func deduplicateIDs(_ macros: [Macro]) -> [Macro] {
        var seen = Set<UUID>()
        return macros.map { macro in
            if seen.insert(macro.id).inserted {
                return macro
            }
            var copy = macro
            var freshID = UUID()
            while !seen.insert(freshID).inserted {
                freshID = UUID()
            }
            copy.id = freshID
            return copy
        }
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func makeEncoder(
        outputFormatting: JSONEncoder.OutputFormatting = [.prettyPrinted, .sortedKeys]
    ) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = outputFormatting
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func validateBundleSize(_ sizeBytes: Int) throws {
        if sizeBytes > MacroLimits.maxBundleFileSizeBytes {
            throw MacroStoreError.bundleTooLarge(
                sizeBytes: sizeBytes,
                maxBytes: MacroLimits.maxBundleFileSizeBytes
            )
        }
    }

    private static func readBoundedBundleData(from url: URL) throws -> Data {
        guard url.isFileURL else {
            throw MacroStoreError.unsupportedBundleFileType
        }

        let fd: Int32 = try url.withUnsafeFileSystemRepresentation { pathPtr in
            guard let pathPtr else {
                throw MacroStoreError.unsupportedBundleFileType
            }
            return open(pathPtr, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        }
        if fd < 0 {
            let err = errno
            switch err {
            case ELOOP, EISDIR, ENXIO, EOPNOTSUPP:
                throw MacroStoreError.unsupportedBundleFileType
            default:
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
            }
        }
        defer { close(fd) }

        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard (fileStat.st_mode & S_IFMT) == S_IFREG else {
            throw MacroStoreError.unsupportedBundleFileType
        }
        if fileStat.st_size > 0 {
            let reportedSize = fileStat.st_size > Int64(Int.max) ? Int.max : Int(fileStat.st_size)
            try validateBundleSize(reportedSize)
        }

        let maxReadBytes = MacroLimits.maxBundleFileSizeBytes + 1
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var data = Data()
        if fileStat.st_size > 0 {
            data.reserveCapacity(min(Int(fileStat.st_size), maxReadBytes))
        }
        while data.count < maxReadBytes {
            let remaining = maxReadBytes - data.count
            let toRead = min(bundleReadChunkSize, remaining)
            guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                break
            }
            data.append(chunk)
        }
        try validateBundleSize(data.count)
        return data
    }

    private static func ensureStoreDirectory(at directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: storeDirectoryPermissionsMode]
        )
        let standardizedDir = directory.standardizedFileURL
        let standardizedTemp = FileManager.default.temporaryDirectory.standardizedFileURL
        if standardizedDir != standardizedTemp {
            try? FileManager.default.setAttributes(
                [.posixPermissions: storeDirectoryPermissionsMode],
                ofItemAtPath: directory.path
            )
        }
    }

    private static func writeProtectedData(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: storeFilePermissionsMode],
            ofItemAtPath: url.path
        )
    }

    private static func writeStagedProtectedData(_ data: Data, to url: URL) throws {
        var openErrno: Int32 = 0
        let fd: Int32 = url.withUnsafeFileSystemRepresentation { pathPtr in
            guard let pathPtr else {
                openErrno = EINVAL
                return -1
            }
            let descriptor = open(pathPtr, O_WRONLY | O_CREAT | O_EXCL, mode_t(storeFilePermissionsMode))
            if descriptor < 0 {
                openErrno = errno
            }
            return descriptor
        }
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(openErrno))
        }
        defer { close(fd) }

        if fchmod(fd, mode_t(storeFilePermissionsMode)) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        if !data.isEmpty {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            try handle.write(contentsOf: data)
        }
    }

    private static func posixRename(from sourceURL: URL, to destinationURL: URL) throws {
        var renameErrno: Int32 = 0
        let result: Int32 = sourceURL.withUnsafeFileSystemRepresentation { srcPtr in
            guard let srcPtr else {
                renameErrno = EINVAL
                return -1
            }
            return destinationURL.withUnsafeFileSystemRepresentation { dstPtr in
                guard let dstPtr else {
                    renameErrno = EINVAL
                    return -1
                }
                let rc = rename(srcPtr, dstPtr)
                if rc != 0 {
                    renameErrno = errno
                }
                return rc
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(renameErrno))
        }
    }

    private static func rotateRollingBackup(from sourceURL: URL, to backupURL: URL) {
        let directory = backupURL.deletingLastPathComponent()
        let tempBackupURL = directory.appendingPathComponent(
            ".\(backupURL.lastPathComponent).tmp-\(UUID().uuidString)"
        )
        var tempBackupMoved = false
        defer {
            if !tempBackupMoved {
                try? FileManager.default.removeItem(at: tempBackupURL)
            }
        }

        let linkResult: Int32 = sourceURL.withUnsafeFileSystemRepresentation { srcPtr in
            guard let srcPtr else { return -1 }
            return tempBackupURL.withUnsafeFileSystemRepresentation { dstPtr in
                guard let dstPtr else { return -1 }
                return link(srcPtr, dstPtr)
            }
        }

        if linkResult == 0 {
            do {
                try posixRename(from: tempBackupURL, to: backupURL)
                tempBackupMoved = true
                try? FileManager.default.setAttributes(
                    [.posixPermissions: storeFilePermissionsMode],
                    ofItemAtPath: backupURL.path
                )
                return
            } catch {
                try? FileManager.default.removeItem(at: tempBackupURL)
            }
        }

        do {
            try FileManager.default.copyItem(at: sourceURL, to: tempBackupURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: storeFilePermissionsMode],
                ofItemAtPath: tempBackupURL.path
            )
            try posixRename(from: tempBackupURL, to: backupURL)
            tempBackupMoved = true
        } catch {
            // Best-effort rolling backup rotation; primary save still proceeds atomically.
        }
    }

    private func createQuarantineBackup(from data: Data?) -> URL? {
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
            try Self.ensureStoreDirectory(at: directory)
            if let data = data {
                try Self.writeProtectedData(data, to: backupURL)
            } else {
                try FileManager.default.copyItem(at: fileURL, to: backupURL)
                try FileManager.default.setAttributes(
                    [.posixPermissions: Self.storeFilePermissionsMode],
                    ofItemAtPath: backupURL.path
                )
            }
            return backupURL
        } catch {
            return nil
        }
    }
}

public final class UndoRedoManager<State: Equatable> {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    public let maxHistory: Int
    public let coalescingWindow: TimeInterval
    private let now: () -> Date
    private var activeCoalescingKey: String?
    private var lastCoalescedAt: Date?

    public init(
        maxHistory: Int = 50,
        coalescingWindow: TimeInterval = 1.0,
        now: @escaping () -> Date = Date.init
    ) {
        self.maxHistory = max(1, maxHistory)
        self.coalescingWindow = max(0, coalescingWindow)
        self.now = now
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }

    public func record(previousState: State, newState: State, coalescingKey: String? = nil) {
        guard previousState != newState else { return }
        recordUnchecked(previousState: previousState, coalescingKey: coalescingKey)
    }

    /// Records a verified state transition without re-evaluating `State` equality.
    public func recordUnchecked(previousState: State, coalescingKey: String? = nil) {
        let timestamp = now()
        if let key = coalescingKey,
            !undoStack.isEmpty,
            activeCoalescingKey == key,
            let lastTime = lastCoalescedAt
        {
            let elapsed = timestamp.timeIntervalSince(lastTime)
            if elapsed >= 0 && elapsed <= coalescingWindow {
                lastCoalescedAt = timestamp
                redoStack.removeAll()
                return
            }
        }

        push(previousState, to: &undoStack)
        redoStack.removeAll()
        if let key = coalescingKey {
            activeCoalescingKey = key
            lastCoalescedAt = timestamp
        } else {
            breakCoalescing()
        }
    }

    public func breakCoalescing() {
        activeCoalescingKey = nil
        lastCoalescedAt = nil
    }

    public func undo(currentState: State) -> State? {
        breakCoalescing()
        guard let previous = undoStack.popLast() else { return nil }
        push(currentState, to: &redoStack)
        return previous
    }

    public func redo(currentState: State) -> State? {
        breakCoalescing()
        guard let next = redoStack.popLast() else { return nil }
        push(currentState, to: &undoStack)
        return next
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        breakCoalescing()
    }

    private func push(_ state: State, to stack: inout [State]) {
        stack.append(state)
        if stack.count > maxHistory {
            stack.removeFirst(stack.count - maxHistory)
        }
    }
}

public enum StarterMacros {
    public static func defaults() -> [Macro] {
        [
            Macro(
                name: "Insert Today's ISO Date",
                actions: [
                    MacroAction(kind: .insertDate(format: .isoDate))
                ],
                keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Paste Clean Plain Text",
                actions: [
                    MacroAction(
                        kind: .executeAppleScript(
                            script: "set rawText to the clipboard as text\nset the clipboard to rawText"
                        )
                    ),
                    MacroAction(kind: .pasteText(text: "", strategy: .currentClipboard))
                ],
                keyboardShortcut: Keystroke(key: .v, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Say Hello via AppleScript",
                actions: [
                    MacroAction(
                        kind: .executeAppleScript(
                            script: "display notification \"Keyloo automation is ready!\" with title \"Keyloo\""
                        )
                    )
                ],
                keyboardShortcut: nil,
                keyboardShortcutScope: .global
            )
        ]
    }
}
