import Foundation

/// Observes external modifications to a coordinated sync file via `NSFilePresenter`.
public final class MacroSyncFilePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    private let lock = NSLock()
    private var _presentedItemURL: URL?
    private let operationQueue: OperationQueue
    private var onExternalChange: (@Sendable () -> Void)?

    public init(fileURL: URL, onExternalChange: @escaping @Sendable () -> Void) {
        self._presentedItemURL = fileURL
        let queue = OperationQueue()
        queue.name = "com.keyloo.macro-sync-presenter"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        self.operationQueue = queue
        self.onExternalChange = onExternalChange
        super.init()
    }

    public var presentedItemURL: URL? {
        lock.withLock { _presentedItemURL }
    }

    public var presentedItemOperationQueue: OperationQueue {
        operationQueue
    }

    public func presentedItemDidChange() {
        let handler = lock.withLock { onExternalChange }
        handler?()
    }

    public func presentedItemDidMove(to newURL: URL) {
        let handler: (@Sendable () -> Void)? = lock.withLock {
            _presentedItemURL = newURL
            return onExternalChange
        }
        handler?()
    }

    public func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
    }

    public func invalidate() {
        lock.withLock {
            onExternalChange = nil
        }
    }
}

/// Coordinates all reads, merges, writes, and external change observation for a user-selected
/// cloud-synced macro library folder using Foundation `NSFileCoordinator` and `NSFilePresenter`.
public final class SyncedMacroStoreCoordinator: @unchecked Sendable {
    public static let syncFileName = "KeylooMacros.sync.json"

    public typealias RemoteChangeHandler = @Sendable () -> Void
    public typealias SyncCompletionHandler = @Sendable (Result<MacroSyncMergeResult, Error>, [Macro], UInt64) -> Void

    public let syncFolderURL: URL
    public let syncFileURL: URL
    public let stateStore: MacroSyncStateStore
    public let debounceInterval: TimeInterval

    private let syncQueue: DispatchQueue
    private let lock = NSLock()
    private var presenter: MacroSyncFilePresenter?
    private var isObserving: Bool = false
    private var lastWrittenDigest: String?
    private var pendingLocalMacros: [Macro]?
    private var pendingLocalRevision: UInt64 = 0
    private var pendingWorkItem: DispatchWorkItem?
    private var pendingGeneration: UInt64 = 0
    private var onRemoteChange: RemoteChangeHandler?
    private var onSyncCompleted: SyncCompletionHandler?

    public init(
        syncFolderURL: URL,
        stateStore: MacroSyncStateStore,
        debounceInterval: TimeInterval = 0.5,
        queueLabel: String = "com.keyloo.macro-sync",
        onRemoteChange: RemoteChangeHandler? = nil,
        onSyncCompleted: SyncCompletionHandler? = nil
    ) {
        self.syncFolderURL = syncFolderURL
        self.syncFileURL = syncFolderURL.appendingPathComponent(Self.syncFileName)
        self.stateStore = stateStore
        self.debounceInterval = max(0, debounceInterval)
        self.syncQueue = DispatchQueue(label: queueLabel, qos: .utility)
        self.onRemoteChange = onRemoteChange
        self.onSyncCompleted = onSyncCompleted
    }

    deinit {
        stopObserving()
    }

    /// Validates that `folderURL` is an existing, writable, non-symlink local directory.
    public static func validateSyncFolder(_ folderURL: URL) throws {
        guard folderURL.isFileURL else {
            throw MacroSyncError.invalidSyncFolder(folderURL.absoluteString)
        }
        guard !MacroStorePersistence.isSymbolicLink(at: folderURL) else {
            throw MacroSyncError.unsupportedSyncFileType(folderURL.path)
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDir),
            isDir.boolValue
        else {
            throw MacroSyncError.invalidSyncFolder(folderURL.path)
        }
        guard FileManager.default.isWritableFile(atPath: folderURL.path) else {
            throw MacroSyncError.syncFolderNotWritable(folderURL.path)
        }
    }

    public func setOnRemoteChange(_ handler: RemoteChangeHandler?) {
        lock.withLock {
            onRemoteChange = handler
        }
    }

    public func setOnSyncCompleted(_ handler: SyncCompletionHandler?) {
        lock.withLock {
            onSyncCompleted = handler
        }
    }

    /// Registers an `NSFilePresenter` for `syncFileURL` to observe external cloud drive updates.
    public func startObserving() {
        let presenterToAdd: MacroSyncFilePresenter? = lock.withLock {
            guard !isObserving else { return nil }
            let newPresenter = MacroSyncFilePresenter(fileURL: syncFileURL) { [weak self] in
                self?.handlePresenterExternalChange()
            }
            presenter = newPresenter
            isObserving = true
            return newPresenter
        }
        if let presenterToAdd {
            NSFileCoordinator.addFilePresenter(presenterToAdd)
        }
    }

    /// Unregisters the `NSFilePresenter` and cancels any pending debounced sync work.
    public func stopObserving() {
        let presenterToRemove: MacroSyncFilePresenter? = lock.withLock {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            pendingLocalMacros = nil
            pendingGeneration &+= 1
            let current = presenter
            presenter = nil
            isObserving = false
            return current
        }
        if let presenterToRemove {
            presenterToRemove.invalidate()
            NSFileCoordinator.removeFilePresenter(presenterToRemove)
        }
    }

    /// Schedules a debounced coordinated sync of `localMacros` on the background sync queue.
    public func scheduleSync(localMacros: [Macro], revision: UInt64 = 0) {
        let item: DispatchWorkItem = lock.withLock {
            pendingLocalMacros = localMacros
            pendingLocalRevision = revision
            pendingGeneration &+= 1
            let expectedGeneration = pendingGeneration
            pendingWorkItem?.cancel()

            let work = DispatchWorkItem { [weak self] in
                self?.drainPendingSyncOnQueue(expectedGeneration: expectedGeneration)
            }
            pendingWorkItem = work
            return work
        }
        syncQueue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }

    /// Cancels any pending debounce timer and synchronously flushes any pending sync work.
    @discardableResult
    public func flush() -> Result<MacroSyncMergeResult, Error>? {
        lock.withLock {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }
        return syncQueue.sync {
            drainPendingSyncOnQueue(expectedGeneration: nil)
        }
    }

    /// Synchronously coordinates reading, merging, and writing `localMacros` with `syncFileURL`.
    public func syncNow(localMacros: [Macro], now: Date = Date()) throws -> MacroSyncMergeResult {
        lock.withLock {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            pendingLocalMacros = nil
            pendingGeneration &+= 1
        }
        return try syncQueue.sync {
            try performCoordinatedMergeAndSync(localMacros: localMacros, now: now)
        }
    }

    /// Synchronously coordinates reading `syncFileURL` and merging remote changes with `localMacros`.
    /// Writes back to `syncFileURL` only if local changes or conflict copies need to be published.
    public func pullAndMerge(localMacros: [Macro], now: Date = Date()) throws -> MacroSyncMergeResult {
        try syncQueue.sync {
            try performCoordinatedMergeAndSync(localMacros: localMacros, now: now)
        }
    }

    /// Reads and decodes the remote `MacroSyncEnvelope` using `NSFileCoordinator`.
    public func readRemoteEnvelope() throws -> MacroSyncEnvelope? {
        try syncQueue.sync {
            try coordinatedReadEnvelope()
        }
    }

    private func handlePresenterExternalChange() {
        syncQueue.async { [weak self] in
            guard let self else { return }
            let lastDigest = self.lock.withLock { self.lastWrittenDigest }
            if let lastDigest,
                let data = try? self.coordinatedReadRawData(),
                MacroSyncCodec.sha256Hex(of: data) == lastDigest
            {
                return
            }
            let handler = self.lock.withLock { self.onRemoteChange }
            handler?()
        }
    }

    @discardableResult
    private func drainPendingSyncOnQueue(expectedGeneration: UInt64?) -> Result<MacroSyncMergeResult, Error>? {
        let work: (macros: [Macro], revision: UInt64, completion: SyncCompletionHandler?)? = lock.withLock {
            if let expected = expectedGeneration, pendingGeneration != expected {
                return nil
            }
            guard let macros = pendingLocalMacros else {
                return nil
            }
            let revision = pendingLocalRevision
            pendingLocalMacros = nil
            if expectedGeneration != nil {
                pendingWorkItem = nil
            }
            return (macros, revision, onSyncCompleted)
        }
        guard let work else { return nil }

        let result: Result<MacroSyncMergeResult, Error>
        do {
            let merged = try performCoordinatedMergeAndSync(localMacros: work.macros, now: Date())
            result = .success(merged)
        } catch {
            result = .failure(error)
        }
        work.completion?(result, work.macros, work.revision)
        return result
    }

    private func activePresenter() -> NSFilePresenter? {
        lock.withLock { presenter }
    }

    private func coordinatedReadRawData() throws -> Data? {
        let coordinator = NSFileCoordinator(filePresenter: activePresenter())
        var coordinatorError: NSError?
        var innerError: Error?
        var rawData: Data?

        coordinator.coordinate(readingItemAt: syncFileURL, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                rawData = try MacroStorePersistence.readRegularFileData(at: coordinatedURL)
            } catch {
                innerError = error
            }
        }

        if let coordinatorError {
            throw MacroSyncError.coordinationFailed(coordinatorError.localizedDescription)
        }
        if let innerError {
            throw innerError
        }
        return rawData
    }

    private func coordinatedReadEnvelope() throws -> MacroSyncEnvelope? {
        guard let rawData = try coordinatedReadRawData() else {
            return nil
        }
        return try decodeEnvelope(from: rawData)
    }

    private func performCoordinatedMergeAndSync(localMacros: [Macro], now: Date) throws -> MacroSyncMergeResult {
        try Self.validateSyncFolder(syncFolderURL)
        let localState = try stateStore.load()

        let coordinator = NSFileCoordinator(filePresenter: activePresenter())
        var coordinatorError: NSError?
        var innerError: Error?
        var mergeResult: MacroSyncMergeResult?

        coordinator.coordinate(
            readingItemAt: syncFileURL,
            options: [],
            writingItemAt: syncFileURL,
            options: .forMerging,
            error: &coordinatorError
        ) { readURL, writeURL in
            do {
                let remoteEnvelope = try self.readEnvelopeIfExists(at: readURL)
                let result: MacroSyncMergeResult
                if let remoteEnvelope {
                    result = MacroSyncMerger.merge(
                        localMacros: localMacros,
                        localState: localState,
                        remoteEnvelope: remoteEnvelope,
                        now: now
                    )
                } else {
                    var reconciled = localState
                    MacroSyncMerger.reconcileLocalMacros(localMacros, state: &reconciled, now: now)
                    for macro in localMacros {
                        reconciled.lastSyncedHashes[macro.id] = MacroSyncMerger.syncContentHash(for: macro)
                    }
                    let envelope = MacroSyncMerger.makeEnvelope(from: localMacros, state: reconciled, now: now)
                    result = MacroSyncMergeResult(
                        mergedMacros: MacroStorePersistence.deduplicateIDs(localMacros),
                        updatedState: reconciled,
                        mergedEnvelope: envelope,
                        conflictCopies: [],
                        didChangeLocalMacros: false,
                        shouldWriteRemoteEnvelope: true
                    )
                }

                if result.shouldWriteRemoteEnvelope {
                    try self.writeEnvelope(result.mergedEnvelope, to: writeURL)
                }
                try self.stateStore.save(result.updatedState)
                mergeResult = result
            } catch {
                innerError = error
            }
        }

        if let coordinatorError {
            throw MacroSyncError.coordinationFailed(coordinatorError.localizedDescription)
        }
        if let innerError {
            throw innerError
        }
        guard let mergeResult else {
            throw MacroSyncError.coordinationFailed("Coordinated sync did not produce a result.")
        }
        return mergeResult
    }

    private func readEnvelopeIfExists(at url: URL) throws -> MacroSyncEnvelope? {
        guard let data = try MacroStorePersistence.readRegularFileData(at: url) else {
            return nil
        }
        return try decodeEnvelope(from: data)
    }

    private func decodeEnvelope(from data: Data) throws -> MacroSyncEnvelope {
        let envelope: MacroSyncEnvelope
        do {
            envelope = try MacroSyncCodec.makeDecoder().decode(MacroSyncEnvelope.self, from: data)
        } catch {
            throw MacroSyncError.corruptedRemoteEnvelope(error.localizedDescription)
        }
        guard envelope.schemaVersion <= MacroSyncEnvelope.currentSchemaVersion else {
            throw MacroSyncError.unsupportedSchemaVersion(envelope.schemaVersion)
        }
        return envelope
    }

    private func writeEnvelope(_ envelope: MacroSyncEnvelope, to url: URL) throws {
        guard !MacroStorePersistence.isSymbolicLink(at: url) else {
            throw MacroSyncError.unsupportedSyncFileType(url.path)
        }
        var sanitizedEnvelope = envelope
        sanitizedEnvelope.records = envelope.records.map { record in
            MacroSyncRecord(
                macro: MacroSyncMerger.stripDeviceLocalState(record.macro),
                modifiedAt: record.modifiedAt,
                modifiedByDeviceID: record.modifiedByDeviceID
            )
        }
        let data = try MacroSyncCodec.makeEncoder(prettyPrinted: true).encode(sanitizedEnvelope)
        let digest = MacroSyncCodec.sha256Hex(of: data)
        try MacroStorePersistence.writeAtomicallyProtected(data, to: url)
        lock.withLock {
            lastWrittenDigest = digest
        }
    }
}
