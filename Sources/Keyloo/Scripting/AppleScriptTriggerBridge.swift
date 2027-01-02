import Foundation
import KeylooCore
import KeylooEngine

public enum AppleScriptTriggerError: LocalizedError, Equatable {
    case disabled
    case appUnavailable
    case emptyTarget
    case macroNotFound(String)
    case ambiguousMacroName(String)
    case macroDisabled(String)
    case macroAborted(String)
    case macroFailed(String, String)

    public var scriptErrorNumber: Int {
        switch self {
        case .disabled:
            return -10_004
        case .appUnavailable:
            return -10_000
        case .emptyTarget:
            return -50
        case .macroNotFound:
            return -1_728
        case .ambiguousMacroName:
            return -1_719
        case .macroDisabled:
            return -10_004
        case .macroAborted:
            return -128
        case .macroFailed:
            return -10_000
        }
    }

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "AppleScript triggers are disabled. Enable them in Keyloo Settings → General → External Triggers."
        case .appUnavailable:
            return "Keyloo is not ready to handle AppleScript commands."
        case .emptyTarget:
            return "Provide a macro name or UUID to run."
        case .macroNotFound(let target):
            return "No Keyloo macro found matching \"\(target)\"."
        case .ambiguousMacroName(let target):
            return "Multiple Keyloo macros match \"\(target)\". Specify the macro UUID instead."
        case .macroDisabled(let name):
            return "Macro \"\(name)\" is disabled. Enable it in Keyloo before running."
        case .macroAborted(let name):
            return "Macro \"\(name)\" was aborted."
        case .macroFailed(let name, let message):
            return "Macro \"\(name)\" failed: \(message)"
        }
    }
}

public enum AppleScriptMacroResolver {
    public static func resolve(target: String?, in macros: [Macro]) -> Result<Macro, AppleScriptTriggerError> {
        let trimmed = (target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.emptyTarget)
        }

        if let uuid = UUID(uuidString: trimmed) {
            if let match = macros.first(where: { $0.id == uuid }) {
                return .success(match)
            }
            return .failure(.macroNotFound(trimmed))
        }

        let exactMatches = macros.filter { $0.name == trimmed }
        if exactMatches.count == 1 {
            return .success(exactMatches[0])
        }
        if exactMatches.count > 1 {
            return .failure(.ambiguousMacroName(trimmed))
        }

        let caseInsensitiveMatches = macros.filter {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
        if caseInsensitiveMatches.count == 1 {
            return .success(caseInsensitiveMatches[0])
        }
        if caseInsensitiveMatches.count > 1 {
            return .failure(.ambiguousMacroName(trimmed))
        }

        return .failure(.macroNotFound(trimmed))
    }
}

@MainActor
public final class AppleScriptTriggerBridge {
    public static let shared = AppleScriptTriggerBridge()

    public weak var appState: AppState?

    private init() {}

    public func listMacros(
        using overrideAppState: AppState? = nil
    ) -> Result<[String], AppleScriptTriggerError> {
        guard let state = overrideAppState ?? appState else {
            return .failure(.appUnavailable)
        }
        guard state.preferences.enableAppleScriptTriggers else {
            return .failure(.disabled)
        }
        return .success(state.libraryStore.macros.map(\.name))
    }

    public func runMacro(
        target: String?,
        repeatCount: Int? = nil,
        using overrideAppState: AppState? = nil
    ) async -> Result<String, AppleScriptTriggerError> {
        guard let state = overrideAppState ?? appState else {
            return .failure(.appUnavailable)
        }
        guard state.preferences.enableAppleScriptTriggers else {
            return .failure(.disabled)
        }

        let resolved = AppleScriptMacroResolver.resolve(target: target, in: state.libraryStore.macros)
        let macro: Macro
        switch resolved {
        case .success(let matched):
            macro = matched
        case .failure(let error):
            return .failure(error)
        }

        guard macro.isEnabled else {
            return .failure(.macroDisabled(macro.name))
        }

        let clampedRepeat = repeatCount.map(MacroLimits.clampRepeatCount)
        let log = await state.runMacroAwaitingResult(macro: macro, repeatCount: clampedRepeat)
        if log.aborted {
            return .failure(.macroAborted(macro.name))
        }
        if !log.succeeded {
            return .failure(.macroFailed(macro.name, log.errorMessage ?? "Macro execution failed."))
        }
        return .success("Ran \"\(macro.name)\" (\(log.executedActionCount) step(s))")
    }
}
