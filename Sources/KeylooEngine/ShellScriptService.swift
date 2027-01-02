import Foundation
import KeylooCore

public struct ShellScriptSyntaxResult: Equatable, Sendable {
    public var succeeded: Bool
    public var errorMessage: String?

    public init(succeeded: Bool, errorMessage: String? = nil) {
        self.succeeded = succeeded
        self.errorMessage = errorMessage
    }
}

public struct ShellScriptExecutionResult: Equatable, Sendable {
    public var stdout: String
    public var stderr: String
    public var terminationStatus: Int32

    public init(stdout: String, stderr: String = "", terminationStatus: Int32 = 0) {
        self.stdout = stdout
        self.stderr = stderr
        self.terminationStatus = terminationStatus
    }
}

public enum ShellScriptError: LocalizedError, Equatable, Sendable {
    case emptyScript
    case interpreterNotFound(ShellInterpreter)
    case timedOut(TimeInterval)
    case nonZeroExit(status: Int32, stderr: String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyScript:
            return "The shell script is empty."
        case .interpreterNotFound(let shell):
            return "\(shell.displayName) interpreter (\(shell.executablePath)) is unavailable."
        case .timedOut(let seconds):
            let formatted = seconds.formatted(.number.precision(.fractionLength(0...1)))
            return "Shell script timed out after \(formatted)s."
        case .nonZeroExit(let status, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "Shell script exited with status \(status)."
            }
            return "Shell script exited with status \(status): \(detail)"
        case .launchFailed(let message):
            return "Failed to launch shell script: \(message)"
        }
    }
}

public enum ShellScriptService {
    public static let maxStdoutBytes: Int = 1_048_576  // 1 MiB
    public static let maxStderrBytes: Int = 65_536  // 64 KiB
    public static let syntaxCheckTimeout: TimeInterval = 5.0

    public static func isAvailable(_ shell: ShellInterpreter) -> Bool {
        FileManager.default.isExecutableFile(atPath: shell.executablePath)
    }

    public static func formattedOutput(_ rawOutput: String, trimTrailingNewline: Bool) -> String {
        guard trimTrailingNewline else { return rawOutput }
        var output = rawOutput
        while let last = output.last, last == "\n" || last == "\r" || last == "\r\n" {
            output.removeLast()
        }
        return output
    }

    public static func execute(
        script: String,
        shell: ShellInterpreter,
        timeoutSeconds: Double = MacroLimits.defaultShellTimeoutSeconds
    ) async throws -> ShellScriptExecutionResult {
        let clampedTimeout = MacroLimits.clampShellTimeoutSeconds(timeoutSeconds)
        return try await executeUnclamped(
            script: script,
            shell: shell,
            timeout: clampedTimeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: maxStderrBytes
        )
    }

    static func executeUnclamped(
        script: String,
        shell: ShellInterpreter,
        timeout: TimeInterval,
        maxStdoutBytes: Int = maxStdoutBytes,
        maxStderrBytes: Int = maxStderrBytes
    ) async throws -> ShellScriptExecutionResult {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ShellScriptError.emptyScript
        }
        guard isAvailable(shell) else {
            throw ShellScriptError.interpreterNotFound(shell)
        }

        let result: ProcessResult
        do {
            result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: shell.executablePath),
                arguments: executionArguments(for: script, shell: shell),
                captureStdout: true,
                captureStderr: true,
                timeout: timeout,
                maxStdoutBytes: maxStdoutBytes,
                maxStderrBytes: maxStderrBytes
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch ProcessRunnerError.timedOut(let seconds) {
            throw ShellScriptError.timedOut(seconds)
        } catch {
            throw ShellScriptError.launchFailed(error.localizedDescription)
        }

        let stdout = decodeOutput(result.stdout)
        let stderr = decodeOutput(result.stderr)

        if result.terminationStatus != 0 {
            throw ShellScriptError.nonZeroExit(status: result.terminationStatus, stderr: stderr)
        }

        return ShellScriptExecutionResult(
            stdout: stdout,
            stderr: stderr,
            terminationStatus: result.terminationStatus
        )
    }

    public static func checkSyntax(script: String, shell: ShellInterpreter) async -> ShellScriptSyntaxResult {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ShellScriptSyntaxResult(succeeded: false, errorMessage: "Script is empty.")
        }
        guard isAvailable(shell) else {
            return ShellScriptSyntaxResult(
                succeeded: false,
                errorMessage: ShellScriptError.interpreterNotFound(shell).localizedDescription
            )
        }

        do {
            let result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: shell.executablePath),
                arguments: syntaxCheckArguments(for: script, shell: shell),
                captureStdout: false,
                captureStderr: true,
                timeout: syntaxCheckTimeout,
                maxStdoutBytes: 0,
                maxStderrBytes: maxStderrBytes
            )
            if result.terminationStatus == 0 {
                return ShellScriptSyntaxResult(succeeded: true)
            }
            let stderr = decodeOutput(result.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let message = stderr.isEmpty ? "Syntax error (exit \(result.terminationStatus))." : stderr
            return ShellScriptSyntaxResult(succeeded: false, errorMessage: message)
        } catch is CancellationError {
            return ShellScriptSyntaxResult(succeeded: false, errorMessage: "Syntax check cancelled.")
        } catch ProcessRunnerError.timedOut {
            return ShellScriptSyntaxResult(succeeded: false, errorMessage: "Syntax check timed out.")
        } catch {
            return ShellScriptSyntaxResult(succeeded: false, errorMessage: error.localizedDescription)
        }
    }

    private static func decodeOutput(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    static func executionArguments(for script: String, shell: ShellInterpreter) -> [String] {
        switch shell {
        case .zsh, .bash, .sh, .python3:
            return ["-c", script]
        }
    }

    static func syntaxCheckArguments(for script: String, shell: ShellInterpreter) -> [String] {
        switch shell {
        case .zsh, .bash, .sh:
            return ["-n", "-c", script]
        case .python3:
            return ["-c", "import ast, sys; ast.parse(sys.argv[1])", script]
        }
    }
}
