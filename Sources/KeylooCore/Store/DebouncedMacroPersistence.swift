import Foundation

/// Coalesces rapid macro library edits over a debounce interval and executes JSON serialization
/// and atomic disk writes off the main thread on a dedicated serial background queue in strict
/// submission order.
public final class DebouncedMacroPersistence: @unchecked Sendable {
    public typealias SaveHandler = @Sendable ([Macro]) throws -> Void
    public typealias ResultHandler = @Sendable (Result<Void, Error>) -> Void

    public let debounceInterval: TimeInterval

    private let writeQueue: DispatchQueue
    private let saveHandler: SaveHandler
    private let lock = NSLock()

    private var pendingMacros: [Macro]?
    private var pendingWorkItem: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var onSaveResult: ResultHandler?

    public convenience init(
        persistence: MacroStorePersistence,
        debounceInterval: TimeInterval = 0.3,
        queueLabel: String = "com.keyloo.macro-persistence",
        onSaveResult: ResultHandler? = nil
    ) {
        self.init(
            debounceInterval: debounceInterval,
            queueLabel: queueLabel,
            saveHandler: { macros in
                try persistence.save(macros)
            },
            onSaveResult: onSaveResult
        )
    }

    public init(
        debounceInterval: TimeInterval = 0.3,
        queueLabel: String = "com.keyloo.macro-persistence",
        saveHandler: @escaping SaveHandler,
        onSaveResult: ResultHandler? = nil
    ) {
        self.debounceInterval = max(0, debounceInterval)
        self.writeQueue = DispatchQueue(label: queueLabel, qos: .utility)
        self.saveHandler = saveHandler
        self.onSaveResult = onSaveResult
    }

    deinit {
        lock.withLock {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
            pendingMacros = nil
        }
    }

    /// True while a scheduled snapshot has not yet been picked up by the background writer.
    public var hasPendingSave: Bool {
        lock.withLock {
            pendingMacros != nil
        }
    }

    /// Registers or replaces the callback invoked on the background writer queue after each save attempt.
    /// Callers updating UI state should dispatch to `@MainActor` / `DispatchQueue.main.async`.
    public func setOnSaveResult(_ handler: ResultHandler?) {
        lock.withLock {
            onSaveResult = handler
        }
    }

    /// Schedules a debounced background save for the given macro snapshot.
    /// Never performs disk I/O or JSON encoding on the calling thread.
    public func scheduleSave(_ macros: [Macro]) {
        let workItem: DispatchWorkItem = lock.withLock {
            pendingMacros = macros
            generation &+= 1
            let scheduledGeneration = generation
            pendingWorkItem?.cancel()

            let item = DispatchWorkItem { [weak self] in
                self?.drainPendingWriteOnQueue(expectedGeneration: scheduledGeneration)
            }
            pendingWorkItem = item
            return item
        }

        writeQueue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    /// Cancels any pending debounce timer and synchronously writes `macros` on the serial writer
    /// queue after any in-flight write finishes.
    @discardableResult
    public func saveImmediately(_ macros: [Macro]) -> Result<Void, Error> {
        lock.withLock {
            pendingMacros = macros
            generation &+= 1
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }

        return writeQueue.sync {
            drainPendingWriteOnQueue(expectedGeneration: nil) ?? .success(())
        }
    }

    /// Cancels any pending debounce timer and asynchronously writes `macros` on the serial writer
    /// queue after any in-flight write finishes, without blocking the calling thread.
    public func saveImmediatelyAsync(_ macros: [Macro]) {
        lock.withLock {
            pendingMacros = macros
            generation &+= 1
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }

        writeQueue.async { [weak self] in
            self?.drainPendingWriteOnQueue(expectedGeneration: nil)
        }
    }

    /// Cancels any pending debounce timer and synchronously flushes any in-flight and pending writes
    /// on the serial writer queue before returning.
    /// Returns `nil` if no pending snapshot remained to write.
    @discardableResult
    public func flush() -> Result<Void, Error>? {
        lock.withLock {
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }

        return writeQueue.sync {
            drainPendingWriteOnQueue(expectedGeneration: nil)
        }
    }

    /// Drops any unsaved pending snapshot and cancels the debounce timer.
    public func cancelPendingSave() {
        lock.withLock {
            pendingMacros = nil
            generation &+= 1
            pendingWorkItem?.cancel()
            pendingWorkItem = nil
        }
    }

    @discardableResult
    private func drainPendingWriteOnQueue(expectedGeneration: UInt64?) -> Result<Void, Error>? {
        let work: (macros: [Macro], resultHandler: ResultHandler?)? = lock.withLock {
            if let expected = expectedGeneration, generation != expected {
                return nil
            }
            guard let snapshot = pendingMacros else {
                return nil
            }
            pendingMacros = nil
            if expectedGeneration != nil {
                pendingWorkItem = nil
            }
            return (snapshot, onSaveResult)
        }

        guard let work else {
            return nil
        }

        let result: Result<Void, Error>
        do {
            try saveHandler(work.macros)
            result = .success(())
        } catch {
            result = .failure(error)
        }
        work.resultHandler?(result)
        return result
    }
}
