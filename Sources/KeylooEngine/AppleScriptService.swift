import Foundation

public struct AppleScriptCompileResult: Equatable, Sendable {
    public var succeeded: Bool
    public var errorMessage: String?
    public var errorLocation: Int?
    public var errorLength: Int?

    public init(succeeded: Bool, errorMessage: String? = nil, errorLocation: Int? = nil, errorLength: Int? = nil) {
        self.succeeded = succeeded
        self.errorMessage = errorMessage
        self.errorLocation = errorLocation
        self.errorLength = errorLength
    }
}

public enum AppleScriptError: LocalizedError {
    case emptyScript
    case failedToCreate
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyScript:
            return "The AppleScript is empty."
        case .failedToCreate:
            return "Unable to compile AppleScript."
        case .executionFailed(let message):
            return "AppleScript error: \(message)"
        }
    }
}

public enum AppleScriptService {
    public static func compile(_ source: String) async -> AppleScriptCompileResult {
        await compile(source) { source in
            compileOnCurrentThread(source)
        }
    }

    static func compile(
        _ source: String,
        compiler: @escaping @Sendable (String) -> AppleScriptCompileResult
    ) async -> AppleScriptCompileResult {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AppleScriptCompileResult(succeeded: false, errorMessage: "Script is empty.")
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: compiler(source))
            }
        }
    }

    private static func compileOnCurrentThread(_ source: String) -> AppleScriptCompileResult {
        guard let script = NSAppleScript(source: source) else {
            return AppleScriptCompileResult(succeeded: false, errorMessage: "Could not initialize NSAppleScript.")
        }
        var errDict: NSDictionary?
        let ok = script.compileAndReturnError(&errDict)
        if ok && errDict == nil {
            return AppleScriptCompileResult(succeeded: true)
        }
        let message = (errDict?[NSAppleScript.errorMessage] as? String) ?? "Syntax error."
        let range = (errDict?[NSAppleScript.errorRange] as? NSValue)?.rangeValue
        return AppleScriptCompileResult(
            succeeded: false,
            errorMessage: message,
            errorLocation: range?.location,
            errorLength: range?.length
        )
    }

    public static func execute(_ source: String) async throws -> String {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AppleScriptError.emptyScript
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(throwing: AppleScriptError.failedToCreate)
                    return
                }
                var errDict: NSDictionary?
                let output = script.executeAndReturnError(&errDict)
                if let errDict = errDict {
                    let msg = (errDict[NSAppleScript.errorMessage] as? String) ?? "Unknown execution error."
                    continuation.resume(throwing: AppleScriptError.executionFailed(msg))
                } else {
                    continuation.resume(returning: output.stringValue ?? "")
                }
            }
        }
    }
}
