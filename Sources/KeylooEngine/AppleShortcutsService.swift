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
        try await ProcessRunner.run(
            executableURL: executableURL,
            arguments: arguments,
            captureStdout: captureStdout,
            captureStderr: captureStderr,
            timeout: timeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: maxStderrBytes
        )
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
