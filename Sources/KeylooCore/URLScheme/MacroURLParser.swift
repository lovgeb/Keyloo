import Foundation

public struct MacroURLCommand: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case id(UUID)
        case name(String)
    }

    public var target: Target
    public var repeatCount: Int

    public init(target: Target, repeatCount: Int = 1) {
        self.target = target
        self.repeatCount = max(1, repeatCount)
    }
}

public enum MacroURLParser {
    public static let scheme = "keyloo"
    public static let runMacroHost = "run-macro"

    /// Parses `keyloo://run-macro/<uuid-or-percent-encoded-name>?repeat=N`.
    public static func parse(_ url: URL) -> MacroURLCommand? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == runMacroHost else {
            return nil
        }

        let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedPath.isEmpty else { return nil }

        let decoded = trimmedPath.removingPercentEncoding ?? trimmedPath
        guard !decoded.isEmpty else { return nil }

        var repeatCount = 1
        if let rawRepeat = components.queryItems?.first(where: { $0.name.lowercased() == "repeat" })?.value,
           let parsed = Int(rawRepeat),
           parsed >= 1 {
            repeatCount = min(parsed, 1000)
        }

        if let uuid = UUID(uuidString: decoded) {
            return MacroURLCommand(target: .id(uuid), repeatCount: repeatCount)
        }
        return MacroURLCommand(target: .name(decoded), repeatCount: repeatCount)
    }

    public static func makeRunURL(for macro: Macro, repeatCount: Int = 1) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = runMacroHost
        components.path = "/\(macro.id.uuidString)"
        if repeatCount > 1 {
            components.queryItems = [URLQueryItem(name: "repeat", value: "\(repeatCount)")]
        }
        return components.url!
    }
}
