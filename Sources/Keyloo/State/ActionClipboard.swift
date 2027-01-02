import AppKit
import Foundation
import KeylooCore

/// Abstraction for reading and writing serialized macro steps on a clipboard.
public protocol ActionClipboard: AnyObject {
    var hasActions: Bool { get }
    @discardableResult
    func writeActions(_ actions: [MacroAction]) -> Bool
    func readActions() -> [MacroAction]?
}

/// System pasteboard implementation storing `[MacroAction]` JSON under `com.keyloo.macro-actions`.
public final class SystemActionClipboard: ActionClipboard {
    public static let pasteboardType = NSPasteboard.PasteboardType("com.keyloo.macro-actions")

    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var hasActions: Bool {
        pasteboard.availableType(from: [Self.pasteboardType]) != nil
    }

    @discardableResult
    public func writeActions(_ actions: [MacroAction]) -> Bool {
        guard !actions.isEmpty,
            let data = try? JSONEncoder().encode(actions)
        else {
            return false
        }
        pasteboard.clearContents()
        return pasteboard.setData(data, forType: Self.pasteboardType)
    }

    public func readActions() -> [MacroAction]? {
        guard let data = pasteboard.data(forType: Self.pasteboardType),
            let decoded = try? JSONDecoder().decode([MacroAction].self, from: data),
            !decoded.isEmpty
        else {
            return nil
        }
        return decoded
    }
}

/// Deterministic in-memory clipboard for unit tests without touching `NSPasteboard.general`.
public final class InMemoryActionClipboard: ActionClipboard {
    private var encodedData: Data?

    public init(actions: [MacroAction]? = nil) {
        if let actions, !actions.isEmpty {
            self.encodedData = try? JSONEncoder().encode(actions)
        }
    }

    public var hasActions: Bool {
        encodedData != nil
    }

    @discardableResult
    public func writeActions(_ actions: [MacroAction]) -> Bool {
        guard !actions.isEmpty,
            let data = try? JSONEncoder().encode(actions)
        else {
            return false
        }
        encodedData = data
        return true
    }

    public func readActions() -> [MacroAction]? {
        guard let data = encodedData,
            let decoded = try? JSONDecoder().decode([MacroAction].self, from: data),
            !decoded.isEmpty
        else {
            return nil
        }
        return decoded
    }

    public func clear() {
        encodedData = nil
    }
}
