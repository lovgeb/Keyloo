import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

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
    private static let maxChunksPerDrain = 16
    private static let terminationGracePeriod: TimeInterval = 0.3
    private static let terminationPollInterval: TimeInterval = 0.025
    private static let postKillReapGracePeriod: TimeInterval = 0.2

    private let queue = DispatchQueue(label: "com.keyloo.processrunner", qos: .userInitiated)
    private let executableURL: URL
    private let arguments: [String]
    private let captureStdout: Bool
    private let captureStderr: Bool
    private let timeout: TimeInterval?
    private let maxStdoutBytes: Int
    private let maxStderrBytes: Int

    private var childPID: pid_t = 0
    private var childReaped = false
    private var stdoutSource: DispatchSourceRead?
    private var stderrSource: DispatchSourceRead?
    private var stdoutBuffer: [UInt8] = []
    private var stderrBuffer: [UInt8] = []
    private var stdoutData = Data()
    private var stderrData = Data()
    private var stdoutCapReached: Bool
    private var stderrCapReached: Bool
    private var stdoutDrainScheduled = false
    private var stderrDrainScheduled = false
    private var stdoutEOF: Bool
    private var stderrEOF: Bool
    private var processExited = false
    private var terminationStatus: Int32 = 0
    private var continuation: CheckedContinuation<ProcessResult, Error>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var terminationWorkItem: DispatchWorkItem?
    private var pendingFailure: Error?
    private var terminating = false
    private var finished = false
    private var cancelled = false

    #if canImport(Darwin)
        private var processExitSource: DispatchSourceProcess?
    #else
        private var processPollTimer: DispatchSourceTimer?
    #endif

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
        self.stdoutCapReached = self.maxStdoutBytes == 0
        self.stderrCapReached = self.maxStderrBytes == 0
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

            do {
                try self.spawnProcessLocked()
            } catch {
                self.finishLocked(with: .failure(error))
                return
            }

            if let timeout = self.timeout, timeout > 0 {
                let workItem = DispatchWorkItem { [weak self] in
                    self?.handleTimeoutLocked(seconds: timeout)
                }
                self.timeoutWorkItem = workItem
                self.queue.asyncAfter(deadline: .now() + timeout, execute: workItem)
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            self.cancelled = true
            guard !self.finished else { return }
            if self.continuation == nil {
                return
            }
            self.beginTerminationLocked(failure: CancellationError())
        }
    }

    private func spawnProcessLocked() throws {
        var stdoutFDs: [Int32] = [-1, -1]
        var stderrFDs: [Int32] = [-1, -1]

        func closeUnusedFDs() {
            for fd in stdoutFDs where fd >= 0 {
                _ = close(fd)
            }
            for fd in stderrFDs where fd >= 0 {
                _ = close(fd)
            }
        }

        if captureStdout {
            do {
                stdoutFDs = try Self.makePipe()
            } catch {
                closeUnusedFDs()
                throw error
            }
        }

        if captureStderr {
            do {
                stderrFDs = try Self.makePipe()
            } catch {
                closeUnusedFDs()
                throw error
            }
        }

        #if canImport(Darwin)
            var fileActions: posix_spawn_file_actions_t?
            var spawnAttr: posix_spawnattr_t?
        #else
            var fileActions = posix_spawn_file_actions_t()
            var spawnAttr = posix_spawnattr_t()
        #endif

        let initActionsResult = posix_spawn_file_actions_init(&fileActions)
        guard initActionsResult == 0 else {
            closeUnusedFDs()
            throw Self.posixError(initActionsResult)
        }
        defer { _ = posix_spawn_file_actions_destroy(&fileActions) }

        let initAttrResult = posix_spawnattr_init(&spawnAttr)
        guard initAttrResult == 0 else {
            closeUnusedFDs()
            throw Self.posixError(initAttrResult)
        }
        defer { _ = posix_spawnattr_destroy(&spawnAttr) }

        // Place child in its own process group (pgid == pid) so timeout/cancel can terminate all descendants.
        let setFlagsResult = posix_spawnattr_setflags(&spawnAttr, Int16(POSIX_SPAWN_SETPGROUP))
        guard setFlagsResult == 0 else {
            closeUnusedFDs()
            throw Self.posixError(setFlagsResult)
        }
        let setPgroupResult = posix_spawnattr_setpgroup(&spawnAttr, 0)
        guard setPgroupResult == 0 else {
            closeUnusedFDs()
            throw Self.posixError(setPgroupResult)
        }

        let stdinAction = posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        guard stdinAction == 0 else {
            closeUnusedFDs()
            throw Self.posixError(stdinAction)
        }

        if captureStdout {
            let dupOut = posix_spawn_file_actions_adddup2(&fileActions, stdoutFDs[1], STDOUT_FILENO)
            let closeOutRead = posix_spawn_file_actions_addclose(&fileActions, stdoutFDs[0])
            let closeOutWrite = posix_spawn_file_actions_addclose(&fileActions, stdoutFDs[1])
            if let firstError = [dupOut, closeOutRead, closeOutWrite].first(where: { $0 != 0 }) {
                closeUnusedFDs()
                throw Self.posixError(firstError)
            }
        } else {
            let nullOut = posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
            guard nullOut == 0 else {
                closeUnusedFDs()
                throw Self.posixError(nullOut)
            }
        }

        if captureStderr {
            let dupErr = posix_spawn_file_actions_adddup2(&fileActions, stderrFDs[1], STDERR_FILENO)
            let closeErrRead = posix_spawn_file_actions_addclose(&fileActions, stderrFDs[0])
            let closeErrWrite = posix_spawn_file_actions_addclose(&fileActions, stderrFDs[1])
            if let firstError = [dupErr, closeErrRead, closeErrWrite].first(where: { $0 != 0 }) {
                closeUnusedFDs()
                throw Self.posixError(firstError)
            }
        } else {
            let nullErr = posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
            guard nullErr == 0 else {
                closeUnusedFDs()
                throw Self.posixError(nullErr)
            }
        }

        let executablePath = executableURL.path
        var argv = ([executablePath] + arguments).map { strdup($0) } + [nil]
        defer {
            for ptr in argv where ptr != nil {
                free(ptr)
            }
        }

        let environmentStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        var envp = environmentStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in envp where ptr != nil {
                free(ptr)
            }
        }

        var pid: pid_t = 0
        let spawnResult = posix_spawn(&pid, executablePath, &fileActions, &spawnAttr, &argv, &envp)

        if stdoutFDs[1] >= 0 {
            _ = close(stdoutFDs[1])
            stdoutFDs[1] = -1
        }
        if stderrFDs[1] >= 0 {
            _ = close(stderrFDs[1])
            stderrFDs[1] = -1
        }

        guard spawnResult == 0 else {
            closeUnusedFDs()
            throw Self.posixError(spawnResult)
        }

        childPID = pid

        if captureStdout {
            stdoutBuffer = [UInt8](repeating: 0, count: Self.readChunkSize)
            stdoutSource = makeReadSourceLocked(fileDescriptor: stdoutFDs[0], isStdout: true)
            stdoutFDs[0] = -1
        }
        if captureStderr {
            stderrBuffer = [UInt8](repeating: 0, count: Self.readChunkSize)
            stderrSource = makeReadSourceLocked(fileDescriptor: stderrFDs[0], isStdout: false)
            stderrFDs[0] = -1
        }

        startProcessMonitorLocked(pid: pid)
    }

    private func makeReadSourceLocked(fileDescriptor: Int32, isStdout: Bool) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainPipeLocked(fileDescriptor: fileDescriptor, isStdout: isStdout)
        }
        source.setCancelHandler {
            _ = close(fileDescriptor)
        }
        source.resume()
        return source
    }

    private func drainPipeLocked(fileDescriptor: Int32, isStdout: Bool) {
        guard !finished && !terminating else { return }
        if isStdout {
            guard stdoutSource != nil else { return }
        } else {
            guard stderrSource != nil else { return }
        }

        for _ in 0..<Self.maxChunksPerDrain {
            guard !finished && !terminating else { return }

            let bytesRead: Int
            if isStdout {
                bytesRead = stdoutBuffer.withUnsafeMutableBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                    return read(fileDescriptor, baseAddress, rawBuffer.count)
                }
            } else {
                bytesRead = stderrBuffer.withUnsafeMutableBytes { rawBuffer in
                    guard let baseAddress = rawBuffer.baseAddress else { return 0 }
                    return read(fileDescriptor, baseAddress, rawBuffer.count)
                }
            }

            if bytesRead > 0 {
                if isStdout {
                    if !stdoutCapReached {
                        let remaining = maxStdoutBytes - stdoutData.count
                        if remaining > 0 {
                            stdoutData.append(contentsOf: stdoutBuffer[0..<min(bytesRead, remaining)])
                        }
                        if stdoutData.count >= maxStdoutBytes {
                            stdoutCapReached = true
                        }
                    }
                } else {
                    if !stderrCapReached {
                        let remaining = maxStderrBytes - stderrData.count
                        if remaining > 0 {
                            stderrData.append(contentsOf: stderrBuffer[0..<min(bytesRead, remaining)])
                        }
                        if stderrData.count >= maxStderrBytes {
                            stderrCapReached = true
                        }
                    }
                }
                continue
            }

            if bytesRead == 0 {
                if isStdout {
                    stdoutEOF = true
                    stdoutSource?.cancel()
                    stdoutSource = nil
                } else {
                    stderrEOF = true
                    stderrSource?.cancel()
                    stderrSource = nil
                }
                completeIfReadyLocked()
                return
            }

            let err = errno
            if err == EINTR {
                continue
            }
            if err == EAGAIN || err == EWOULDBLOCK {
                return
            }

            finishLocked(with: .failure(Self.posixError(err)))
            return
        }

        // Yield back to `queue` so timeout/cancel events are never starved under continuous output.
        if isStdout {
            guard !stdoutDrainScheduled else { return }
            stdoutDrainScheduled = true
            queue.async { [weak self] in
                guard let self else { return }
                self.stdoutDrainScheduled = false
                self.drainPipeLocked(fileDescriptor: fileDescriptor, isStdout: true)
            }
        } else {
            guard !stderrDrainScheduled else { return }
            stderrDrainScheduled = true
            queue.async { [weak self] in
                guard let self else { return }
                self.stderrDrainScheduled = false
                self.drainPipeLocked(fileDescriptor: fileDescriptor, isStdout: false)
            }
        }
    }

    private func startProcessMonitorLocked(pid: pid_t) {
        #if canImport(Darwin)
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
            source.setEventHandler { [weak self] in
                self?.handleProcessExitEventLocked()
            }
            processExitSource = source
            source.resume()
            handleProcessExitEventLocked()
        #else
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(10))
            timer.setEventHandler { [weak self] in
                self?.handleProcessExitEventLocked()
            }
            processPollTimer = timer
            timer.resume()
            handleProcessExitEventLocked()
        #endif
    }

    private func handleProcessExitEventLocked() {
        guard !finished && !terminating else { return }
        guard let status = reapChildLocked() else { return }
        cancelProcessMonitorLocked()
        processExited = true
        terminationStatus = status
        completeIfReadyLocked()
    }

    private func reapChildLocked() -> Int32? {
        guard childPID > 0 && !childReaped else { return nil }
        var status: Int32 = 0
        var waited: pid_t = 0
        repeat {
            waited = waitpid(childPID, &status, WNOHANG)
        } while waited == -1 && errno == EINTR

        if waited == childPID {
            childReaped = true
            return Self.extractTerminationStatus(status)
        }
        if waited == -1 && errno == ECHILD {
            childReaped = true
            return 0
        }
        return nil
    }

    private func handleTimeoutLocked(seconds: TimeInterval) {
        guard !finished else { return }
        beginTerminationLocked(failure: ProcessRunnerError.timedOut(seconds))
    }

    private func beginTerminationLocked(failure: Error) {
        guard !finished && !terminating else { return }
        terminating = true
        pendingFailure = failure

        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        cancelPipeSourcesLocked()
        cancelProcessMonitorLocked()

        guard childPID > 0 else {
            finishLocked(with: .failure(failure))
            return
        }

        _ = reapChildLocked()
        if isProcessGroupGoneLocked() {
            finishLocked(with: .failure(failure))
            return
        }

        _ = kill(-childPID, SIGTERM)
        pollTerminationLocked(
            deadline: DispatchTime.now() + Self.terminationGracePeriod,
            escalatedToKill: false
        )
    }

    private func pollTerminationLocked(deadline: DispatchTime, escalatedToKill: Bool) {
        guard !finished else { return }

        _ = reapChildLocked()
        if isProcessGroupGoneLocked() {
            finishLocked(with: .failure(pendingFailure ?? CancellationError()))
            return
        }

        if DispatchTime.now() >= deadline {
            if !escalatedToKill {
                _ = kill(-childPID, SIGKILL)
                scheduleTerminationPollLocked(
                    delay: 0.01,
                    deadline: DispatchTime.now() + Self.postKillReapGracePeriod,
                    escalatedToKill: true
                )
                return
            }
            _ = reapChildLocked()
            finishLocked(with: .failure(pendingFailure ?? CancellationError()))
            return
        }

        scheduleTerminationPollLocked(
            delay: Self.terminationPollInterval,
            deadline: deadline,
            escalatedToKill: escalatedToKill
        )
    }

    private func scheduleTerminationPollLocked(
        delay: TimeInterval,
        deadline: DispatchTime,
        escalatedToKill: Bool
    ) {
        terminationWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.pollTerminationLocked(deadline: deadline, escalatedToKill: escalatedToKill)
        }
        terminationWorkItem = workItem
        queue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func isProcessGroupGoneLocked() -> Bool {
        guard childPID > 0 else { return true }
        guard childReaped else { return false }
        let probe = kill(-childPID, 0)
        return probe == -1 && errno == ESRCH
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

    private func cancelPipeSourcesLocked() {
        stdoutSource?.cancel()
        stdoutSource = nil
        stderrSource?.cancel()
        stderrSource = nil
    }

    private func cancelProcessMonitorLocked() {
        #if canImport(Darwin)
            processExitSource?.cancel()
            processExitSource = nil
        #else
            processPollTimer?.cancel()
            processPollTimer = nil
        #endif
    }

    private func finishLocked(with result: Result<ProcessResult, Error>) {
        guard !finished else { return }
        finished = true

        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        terminationWorkItem?.cancel()
        terminationWorkItem = nil

        cancelProcessMonitorLocked()
        cancelPipeSourcesLocked()
        childPID = 0

        let cont = continuation
        continuation = nil
        cont?.resume(with: result)
    }

    private static func makePipe() throws -> [Int32] {
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else {
            throw posixError(errno)
        }

        for fd in fds {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) != -1 else {
                let err = errno
                _ = close(fds[0])
                _ = close(fds[1])
                throw posixError(err)
            }
        }

        let currentFlags = fcntl(fds[0], F_GETFL, 0)
        guard currentFlags != -1, fcntl(fds[0], F_SETFL, currentFlags | O_NONBLOCK) != -1 else {
            let err = errno
            _ = close(fds[0])
            _ = close(fds[1])
            throw posixError(err)
        }

        return fds
    }

    private static func extractTerminationStatus(_ waitStatus: Int32) -> Int32 {
        let signal = waitStatus & 0x7F
        if signal == 0 {
            return (waitStatus >> 8) & 0xFF
        }
        return signal
    }

    private static func posixError(_ code: Int32) -> NSError {
        let message = String(cString: strerror(code))
        return NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: message]
        )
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
