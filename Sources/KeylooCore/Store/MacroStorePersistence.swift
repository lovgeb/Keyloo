import Foundation

public struct MacroStorePersistence: Sendable {
    public var fileURL: URL

    public init(fileURL: URL = Self.defaultStoreURL()) {
        self.fileURL = fileURL
    }

    public static func defaultStoreURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Keyloo", isDirectory: true)
            .appendingPathComponent("macros.json")
    }

    public func load() throws -> [Macro] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return StarterMacros.defaults()
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Macro].self, from: data)
    }

    public func save(_ macros: [Macro]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(macros)
        try data.write(to: fileURL, options: [.atomic])
    }

    public func exportBundle(_ bundle: MacroExportBundle, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)
        try data.write(to: url, options: [.atomic])
    }

    public func loadBundle(from url: URL) throws -> MacroExportBundle {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MacroExportBundle.self, from: data)
    }
}

public final class UndoRedoManager<State: Equatable> {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    public let maxHistory: Int

    public init(maxHistory: Int = 50) {
        self.maxHistory = max(1, maxHistory)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func record(previousState: State, newState: State) {
        guard previousState != newState else { return }
        undoStack.append(previousState)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    public func undo(currentState: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(currentState)
        if redoStack.count > maxHistory {
            redoStack.removeFirst(redoStack.count - maxHistory)
        }
        return previous
    }

    public func redo(currentState: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(currentState)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        return next
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

public enum StarterMacros {
    public static func defaults() -> [Macro] {
        [
            Macro(
                name: "Insert Today's ISO Date",
                actions: [
                    MacroAction(kind: .insertDate(format: .isoDate))
                ],
                keyboardShortcut: Keystroke(key: .d, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Paste Clean Plain Text",
                actions: [
                    MacroAction(
                        kind: .executeAppleScript(
                            script: "set rawText to the clipboard as text\nset the clipboard to rawText"
                        )
                    ),
                    MacroAction(kind: .pasteText(text: "", strategy: .currentClipboard))
                ],
                keyboardShortcut: Keystroke(key: .v, modifiers: [.control, .option, .command]),
                keyboardShortcutScope: .global
            ),
            Macro(
                name: "Say Hello via AppleScript",
                actions: [
                    MacroAction(
                        kind: .executeAppleScript(
                            script: "display notification \"Keyloo automation is ready!\" with title \"Keyloo\""
                        )
                    )
                ],
                keyboardShortcut: nil,
                keyboardShortcutScope: .global
            )
        ]
    }
}
