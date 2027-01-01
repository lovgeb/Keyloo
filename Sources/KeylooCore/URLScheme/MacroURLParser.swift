import Foundation

public struct MacroURLCommand: Equatable, Sendable {
    public var macroID: UUID
    public var token: String
    public var repeatCount: Int

    public init(macroID: UUID, token: String, repeatCount: Int = 1) {
        self.macroID = macroID
        self.token = token
        self.repeatCount = MacroLimits.clampRepeatCount(repeatCount)
    }
}

public enum MacroURLParser {
    public static let scheme = "keyloo"
    public static let runMacroHost = "run-macro"

    /// Parses `keyloo://run-macro/<uuid>?token=<secret>&repeat=N`.
    /// Rejects name-based targets and URLs without a non-empty authorization token.
    public static func parse(_ url: URL) -> MacroURLCommand? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == scheme,
            components.host?.lowercased() == runMacroHost
        else {
            return nil
        }

        let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedPath.isEmpty else { return nil }

        let decoded = trimmedPath.removingPercentEncoding ?? trimmedPath
        guard let uuid = UUID(uuidString: decoded) else {
            return nil
        }

        guard let rawToken = components.queryItems?.first(where: { $0.name.lowercased() == "token" })?.value else {
            return nil
        }
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }

        var repeatCount = 1
        if let rawRepeat = components.queryItems?.first(where: { $0.name.lowercased() == "repeat" })?.value,
            let parsed = Int(rawRepeat),
            parsed >= 1
        {
            repeatCount = MacroLimits.clampRepeatCount(parsed)
        }

        return MacroURLCommand(macroID: uuid, token: token, repeatCount: repeatCount)
    }

    public static func makeRunURL(for macro: Macro, token: String, repeatCount: Int = 1) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = runMacroHost
        components.path = "/\(macro.id.uuidString)"
        var queryItems = [URLQueryItem(name: "token", value: token)]
        let clampedRepeat = MacroLimits.clampRepeatCount(repeatCount)
        if clampedRepeat > 1 {
            queryItems.append(URLQueryItem(name: "repeat", value: "\(clampedRepeat)"))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            preconditionFailure("Failed to construct keyloo run URL for macro \(macro.id.uuidString)")
        }
        return url
    }

    /// Compares two non-empty secret strings in constant time to prevent timing side channels.
    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard !a.isEmpty, a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    /// Generates a 256-bit cryptographically random hex token for authenticating `keyloo://` URLs.
    public static func generateSecretToken() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in 0..<bytes.count {
            bytes[i] = UInt8.random(in: 0...255, using: &rng)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
