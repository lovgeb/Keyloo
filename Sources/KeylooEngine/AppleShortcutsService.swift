import Foundation

public enum AppleShortcutsError: LocalizedError, Equatable, Sendable {
    case cliNotFound
    case emptyShortcutName
    case invalidShortcutName(String)
    case failed(name: String, stderr: String, status: Int32)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "The macOS Shortcuts command-line tool (/usr/bin/shortcuts) is unavailable."
        case .emptyShortcutName:
            return "Please select an Apple Shortcut name."
        case .invalidShortcutName(let name):
            return
                "Invalid Apple Shortcut name \"\(name)\". "
                + "Shortcut names cannot start with '-' or contain control characters."
        case .failed(let name, let stderr, let status):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "Failed to run Shortcut \"\(name)\" (exit \(status))."
            }
            return "Failed to run Shortcut \"\(name)\": \(detail)"
        }
    }
}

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

    private let queue = DispatchQueue(label: "com.keyloo.shortcuts.process", qos: .userInitiated)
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

public enum AppleShortcutsService {
    private static let shortcutsBinary = "/usr/bin/shortcuts"
    static let defaultListTimeout: TimeInterval = 10
    static let defaultRunTimeout: TimeInterval = 60
    static let maxListStdoutBytes: Int = 1024 * 1024
    static let maxRunStderrBytes: Int = 64 * 1024
    static let defaultMaxOutputBytes: Int = 1024 * 1024

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: shortcutsBinary)
    }

    public static func listShortcuts() async -> [String] {
        guard isAvailable else { return [] }
        do {
            let result = try await runShortcutsCLI(
                arguments: ["list"],
                captureStdout: true,
                captureStderr: false,
                timeout: defaultListTimeout,
                maxStdoutBytes: maxListStdoutBytes,
                maxStderrBytes: 0
            )
            guard result.terminationStatus == 0 else { return [] }
            return parseShortcutList(from: result.stdout)
        } catch {
            return []
        }
    }

    public static func runShortcut(named name: String) async throws {
        guard isAvailable else { throw AppleShortcutsError.cliNotFound }
        let trimmed = try validateShortcutName(name)

        let result = try await runShortcutsCLI(
            arguments: runShortcutArguments(for: trimmed),
            captureStdout: false,
            captureStderr: true,
            timeout: defaultRunTimeout,
            maxStdoutBytes: 0,
            maxStderrBytes: maxRunStderrBytes
        )
        if result.terminationStatus != 0 {
            let errText = String(data: result.stderr, encoding: .utf8) ?? ""
            throw AppleShortcutsError.failed(
                name: trimmed,
                stderr: errText,
                status: result.terminationStatus
            )
        }
    }

    static func validateShortcutName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppleShortcutsError.emptyShortcutName
        }
        if trimmed.hasPrefix("-") {
            throw AppleShortcutsError.invalidShortcutName(trimmed)
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.value == 0 }) {
            throw AppleShortcutsError.invalidShortcutName(trimmed)
        }
        return trimmed
    }

    static func runShortcutArguments(for validatedName: String) -> [String] {
        ["run", "--", validatedName]
    }

    private static func runShortcutsCLI(
        arguments: [String],
        captureStdout: Bool,
        captureStderr: Bool,
        timeout: TimeInterval? = nil,
        maxStdoutBytes: Int = defaultMaxOutputBytes,
        maxStderrBytes: Int = defaultMaxOutputBytes
    ) async throws -> ProcessResult {
        try await runProcess(
            executableURL: URL(fileURLWithPath: shortcutsBinary),
            arguments: arguments,
            captureStdout: captureStdout,
            captureStderr: captureStderr,
            timeout: timeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: maxStderrBytes
        )
    }

    static func runProcess(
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

    static func parseShortcutList(from data: Data) -> [String] {
        let text = String(data: data, encoding: .utf8) ?? ""
        return
            text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
