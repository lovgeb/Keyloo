import Foundation

public enum AppleShortcutsError: LocalizedError {
    case cliNotFound
    case emptyShortcutName
    case failed(name: String, stderr: String, status: Int32)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "The macOS Shortcuts command-line tool (/usr/bin/shortcuts) is unavailable."
        case .emptyShortcutName:
            return "Please select an Apple Shortcut name."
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

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: shortcutsBinary)
    }

    public static func listShortcuts() async -> [String] {
        guard isAvailable else { return [] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: shortcutsBinary)
                proc.arguments = ["list"]

                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = Pipe()

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0 else {
                        continuation.resume(returning: [])
                        return
                    }
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let text = String(data: data, encoding: .utf8) ?? ""
                    let names = text
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    continuation.resume(returning: names)
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    public static func runShortcut(named name: String) async throws {
        guard isAvailable else { throw AppleShortcutsError.cliNotFound }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppleShortcutsError.emptyShortcutName }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: shortcutsBinary)
                proc.arguments = ["run", trimmed]

                let errPipe = Pipe()
                proc.standardOutput = Pipe()
                proc.standardError = errPipe

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errText = String(data: errData, encoding: .utf8) ?? ""
                        continuation.resume(
                            throwing: AppleShortcutsError.failed(
                                name: trimmed,
                                stderr: errText,
                                status: proc.terminationStatus
                            )
                        )
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
