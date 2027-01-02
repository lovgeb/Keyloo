import AppIntents
import Foundation
import KeylooCore
import KeylooEngine

public enum KeylooIntentError: Error, CustomLocalizedStringResourceConvertible, LocalizedError, Equatable {
    case macroNotFound(String)
    case macroDisabled(String)
    case macroAborted(String)
    case macroFailed(String, String)

    public var localizedStringResource: LocalizedStringResource {
        switch self {
        case .macroNotFound(let name):
            return "Macro \"\(name)\" was not found."
        case .macroDisabled(let name):
            return "Macro \"\(name)\" is disabled. Enable it in Keyloo before running."
        case .macroAborted(let name):
            return "Macro \"\(name)\" was aborted."
        case .macroFailed(let name, let message):
            return "Macro \"\(name)\" failed: \(message)"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .macroNotFound(let name):
            return "Macro \"\(name)\" was not found."
        case .macroDisabled(let name):
            return "Macro \"\(name)\" is disabled. Enable it in Keyloo before running."
        case .macroAborted(let name):
            return "Macro \"\(name)\" was aborted."
        case .macroFailed(let name, let message):
            return "Macro \"\(name)\" failed: \(message)"
        }
    }
}

public struct MacroEntity: AppEntity, Equatable, Hashable, Sendable {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation = "Macro"
    public static var defaultQuery = MacroEntityQuery()

    public let id: UUID
    public let name: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: LocalizedStringResource(stringLiteral: name))
    }

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    public init(macro: Macro) {
        self.id = macro.id
        self.name = macro.name
    }
}

public struct MacroEntityQuery: EntityStringQuery {
    @Dependency
    private var appState: AppState

    public init() {}

    public static func entities(for identifiers: [UUID], in macros: [Macro]) -> [MacroEntity] {
        let idSet = Set(identifiers)
        return
            macros
            .filter { idSet.contains($0.id) }
            .map(MacroEntity.init(macro:))
    }

    public static func entities(matching string: String, in macros: [Macro]) -> [MacroEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return macros.map(MacroEntity.init(macro:))
        }
        return
            macros
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
            .map(MacroEntity.init(macro:))
    }

    public static func suggestedEntities(in macros: [Macro]) -> [MacroEntity] {
        macros.map(MacroEntity.init(macro:))
    }

    @MainActor
    public func entities(for identifiers: [UUID]) async throws -> [MacroEntity] {
        Self.entities(for: identifiers, in: appState.libraryStore.macros)
    }

    @MainActor
    public func entities(matching string: String) async throws -> [MacroEntity] {
        Self.entities(matching: string, in: appState.libraryStore.macros)
    }

    @MainActor
    public func suggestedEntities() async throws -> [MacroEntity] {
        Self.suggestedEntities(in: appState.libraryStore.macros)
    }
}

public struct RunMacroIntent: AppIntent {
    public static var title: LocalizedStringResource = "Run Macro"
    public static var description = IntentDescription("Runs a saved Keyloo macro.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Macro")
    public var macro: MacroEntity

    @Parameter(title: "Repeat Count", default: 1)
    public var repeatCount: Int

    @Dependency
    private var appState: AppState

    public static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$macro)") {
            \.$repeatCount
        }
    }

    public init() {}

    public init(macro: MacroEntity, repeatCount: Int = 1) {
        self.macro = macro
        self.repeatCount = repeatCount
    }

    public static func clampedRepeatCount(_ value: Int) -> Int {
        MacroLimits.clampRepeatCount(value)
    }

    @MainActor
    public static func execute(
        macroID: UUID,
        fallbackName: String,
        repeatCount: Int = 1,
        using appState: AppState
    ) async throws -> String {
        guard let liveMacro = appState.libraryStore.macros.first(where: { $0.id == macroID }) else {
            throw KeylooIntentError.macroNotFound(fallbackName)
        }
        guard liveMacro.isEnabled else {
            throw KeylooIntentError.macroDisabled(liveMacro.name)
        }
        let clampedRepeat = clampedRepeatCount(repeatCount)
        let log = await appState.runMacroAwaitingResult(macro: liveMacro, repeatCount: clampedRepeat)
        if log.aborted {
            throw KeylooIntentError.macroAborted(liveMacro.name)
        }
        if !log.succeeded {
            throw KeylooIntentError.macroFailed(
                liveMacro.name,
                log.errorMessage ?? "Macro execution failed."
            )
        }
        return "Ran \"\(liveMacro.name)\" (\(log.executedActionCount) step(s))"
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let summary = try await Self.execute(
            macroID: macro.id,
            fallbackName: macro.name,
            repeatCount: repeatCount,
            using: appState
        )
        return .result(value: summary)
    }
}

public struct ListMacrosIntent: AppIntent {
    public static var title: LocalizedStringResource = "List Macros"
    public static var description = IntentDescription("Returns all saved Keyloo macros.")
    public static var openAppWhenRun: Bool = false

    @Dependency
    private var appState: AppState

    public init() {}

    @MainActor
    public static func execute(using appState: AppState) -> [MacroEntity] {
        appState.libraryStore.macros.map(MacroEntity.init(macro:))
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<[MacroEntity]> {
        let entities = await Self.execute(using: appState)
        return .result(value: entities)
    }
}

public struct KeylooShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunMacroIntent(),
            phrases: [
                "Run a macro in \(.applicationName)",
                "Run \(\.$macro) in \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ListMacrosIntent(),
            phrases: [
                "List macros in \(.applicationName)",
                "Show my \(.applicationName) macros"
            ]
        )
    }
}
