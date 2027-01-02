import Foundation

enum ProcessRunnerError: LocalizedError, Equatable, Sendable {
    case timedOut(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .timedOut(let seconds):
            return "Process timed out after \(seconds) seconds."
        }
    }
}

struct ProcessResult: Equatable, Sendable {
    let stdout: Data
    let stderr: Data
    let terminationStatus: Int32
}

private final class ProcessExecutionCoordinator: @unchecked Sendable {
    private static let readChunkSize = 65_536

    private let queue = DispatchQueue(label: "com.keyloo.processrunner", qos: .userInitiated)
    private let executableURL: URL
    private let arguments: [String]
    private let captureStdout: Bool
    private let captureStderr: Bool
    private let timeout: TimeInterval?
    private let maxStdoutBytes: Int
    private let maxStderrBytes: Int

    private let process = Process()
    private var stdoutReadHandle: FileHandle?
    private var stderrReadHandle: FileHandle?
    private var stdoutData = Data()
    private var stderrData = Data()
    private var stdoutEOF: Bool
    private var stderrEOF: Bool
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var continuation: CheckedContinuation<ProcessResult, Error>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var finished = false
    private var cancelled = false

    init(
        executableURL: URL,
        arguments: [String],
        captureStdout: Bool,
        captureStderr: Bool,
        timeout: TimeInterval?,
        maxStdoutBytes: Int,
        maxStderrBytes: Int
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.captureStdout = captureStdout
        self.captureStderr = captureStderr
        self.timeout = timeout
        self.maxStdoutBytes = max(0, maxStdoutBytes)
        self.maxStderrBytes = max(0, maxStderrBytes)
        self.stdoutEOF = !captureStdout
        self.stderrEOF = !captureStderr
    }

    func start(continuation: CheckedContinuation<ProcessResult, Error>) {
        queue.async { [self] in
            self.continuation = continuation

            if self.cancelled {
                self.finishLocked(with: .failure(CancellationError()))
                return
            }

            self.process.executableURL = self.executableURL
            self.process.arguments = self.arguments
            self.process.standardInput = FileHandle.nullDevice

            if self.captureStdout {
                let outPipe = Pipe()
                self.process.standardOutput = outPipe
                let readHandle = outPipe.fileHandleForReading
                self.stdoutReadHandle = readHandle
                readHandle.readabilityHandler = { [weak self] handle in
                    Self.drainChunk(from: handle, isStdout: true, coordinator: self)
                }
            } else {
                self.process.standardOutput = FileHandle.nullDevice
            }

            if self.captureStderr {
                let errPipe = Pipe()
                self.process.standardError = errPipe
                let readHandle = errPipe.fileHandleForReading
                self.stderrReadHandle = readHandle
                readHandle.readabilityHandler = { [weak self] handle in
                    Self.drainChunk(from: handle, isStdout: false, coordinator: self)
                }
            } else {
                self.process.standardError = FileHandle.nullDevice
            }

            self.process.terminationHandler = { [weak self] proc in
                self?.markExited(status: proc.terminationStatus)
            }

            if let timeout = self.timeout, timeout > 0 {
                let workItem = DispatchWorkItem { [weak self] in
                    self?.handleTimeout(seconds: timeout)
                }
                self.timeoutWorkItem = workItem
                self.queue.asyncAfter(deadline: .now() + timeout, execute: workItem)
            }

            do {
                try self.process.run()
            } catch {
                self.finishLocked(with: .failure(error))
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            self.cancelled = true
            guard !self.finished else { return }
            if self.process.isRunning {
                self.process.terminate()
            }
            if self.continuation != nil {
                self.finishLocked(with: .failure(CancellationError()))
            }
        }
    }

    private static func drainChunk(
        from handle: FileHandle,
        isStdout: Bool,
        coordinator: ProcessExecutionCoordinator?
    ) {
        guard let coordinator else {
            handle.readabilityHandler = nil
            return
        }
        do {
            if let chunk = try handle.read(upToCount: readChunkSize), !chunk.isEmpty {
                coordinator.append(chunk, isStdout: isStdout)
            } else {
                handle.readabilityHandler = nil
                coordinator.markEOF(isStdout: isStdout)
            }
        } catch {
            handle.readabilityHandler = nil
            coordinator.finish(with: .failure(error))
        }
    }

    private func append(_ chunk: Data, isStdout: Bool) {
        queue.async { [self] in
            guard !self.finished else { return }
            if isStdout {
                let remaining = self.maxStdoutBytes - self.stdoutData.count
                if remaining > 0 {
                    self.stdoutData.append(chunk.prefix(remaining))
                }
            } else {
                let remaining = self.maxStderrBytes - self.stderrData.count
                if remaining > 0 {
                    self.stderrData.append(chunk.prefix(remaining))
                }
            }
        }
    }

    private func markEOF(isStdout: Bool) {
        queue.async { [self] in
            guard !self.finished else { return }
            if isStdout {
                self.stdoutEOF = true
            } else {
                self.stderrEOF = true
            }
            self.completeIfReadyLocked()
        }
    }

    private func markExited(status: Int32) {
        queue.async { [self] in
            guard !self.finished else { return }
            self.processExited = true
            self.terminationStatus = status
            self.completeIfReadyLocked()
        }
    }

    private func handleTimeout(seconds: TimeInterval) {
        guard !finished else { return }
        if process.isRunning {
            process.terminate()
        }
        finishLocked(with: .failure(ProcessRunnerError.timedOut(seconds)))
    }

    private func finish(with result: Result<ProcessResult, Error>) {
        queue.async { [self] in
            self.finishLocked(with: result)
        }
    }

    private func completeIfReadyLocked() {
        guard processExited && stdoutEOF && stderrEOF else { return }
        finishLocked(
            with: .success(
                ProcessResult(
                    stdout: stdoutData,
                    stderr: stderrData,
                    terminationStatus: terminationStatus
                )
            )
        )
    }

    private func finishLocked(with result: Result<ProcessResult, Error>) {
        guard !finished else { return }
        finished = true

        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil

        process.terminationHandler = nil
        stdoutReadHandle?.readabilityHandler = nil
        stderrReadHandle?.readabilityHandler = nil
        try? stdoutReadHandle?.close()
        try? stderrReadHandle?.close()
        stdoutReadHandle = nil
        stderrReadHandle = nil

        let cont = continuation
        continuation = nil
        cont?.resume(with: result)
    }
}

enum ProcessRunner {
    static let defaultMaxOutputBytes: Int = 1_048_576

    static func run(
        executableURL: URL,
        arguments: [String],
        captureStdout: Bool = true,
        captureStderr: Bool = true,
        timeout: TimeInterval? = nil,
        maxStdoutBytes: Int = defaultMaxOutputBytes,
        maxStderrBytes: Int = defaultMaxOutputBytes
    ) async throws -> ProcessResult {
        try Task.checkCancellation()

        let coordinator = ProcessExecutionCoordinator(
            executableURL: executableURL,
            arguments: arguments,
            captureStdout: captureStdout,
            captureStderr: captureStderr,
            timeout: timeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: maxStderrBytes
        )

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
                coordinator.start(continuation: continuation)
            }
        } onCancel: {
            coordinator.cancel()
        }
    }
}
