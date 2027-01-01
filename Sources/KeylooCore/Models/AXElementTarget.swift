import CoreGraphics
import Foundation

public struct CodablePoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public struct CodableSize: Codable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(_ size: CGSize) {
        self.width = Double(size.width)
        self.height = Double(size.height)
    }

    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }
}

public enum ClickTargetStrategy: String, Codable, CaseIterable, Hashable, Sendable {
    case element
    case windowRelative
    case screenRelative

    public var displayName: String {
        switch self {
        case .element: return "Element"
        case .windowRelative: return "Window"
        case .screenRelative: return "Screen"
        }
    }
}

public enum RelativeCorner: String, Codable, CaseIterable, Hashable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var displayName: String {
        switch self {
        case .topLeft: return "Top-Left"
        case .topRight: return "Top-Right"
        case .bottomLeft: return "Bottom-Left"
        case .bottomRight: return "Bottom-Right"
        }
    }

    public var shortSymbol: String {
        switch self {
        case .topLeft: return "↖"
        case .topRight: return "↗"
        case .bottomLeft: return "↙"
        case .bottomRight: return "↘"
        }
    }
}

public struct RelativePoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var baseCorner: RelativeCorner

    public init(x: Double, y: Double, baseCorner: RelativeCorner = .topLeft) {
        self.x = x
        self.y = y
        self.baseCorner = baseCorner
    }

    /// Computes a `RelativePoint` from a screen coordinate and window frame (top-left origin Quartz coords).
    public static func from(screenPoint: CGPoint, windowFrame: CGRect, baseCorner: RelativeCorner = .topLeft)
        -> RelativePoint
    {
        switch baseCorner {
        case .topLeft:
            return RelativePoint(
                x: Double(screenPoint.x - windowFrame.minX), y: Double(screenPoint.y - windowFrame.minY),
                baseCorner: baseCorner)
        case .topRight:
            return RelativePoint(
                x: Double(windowFrame.maxX - screenPoint.x), y: Double(screenPoint.y - windowFrame.minY),
                baseCorner: baseCorner)
        case .bottomLeft:
            return RelativePoint(
                x: Double(screenPoint.x - windowFrame.minX), y: Double(windowFrame.maxY - screenPoint.y),
                baseCorner: baseCorner)
        case .bottomRight:
            return RelativePoint(
                x: Double(windowFrame.maxX - screenPoint.x), y: Double(windowFrame.maxY - screenPoint.y),
                baseCorner: baseCorner)
        }
    }

    /// Resolves back to Quartz screen coordinates (origin at top-left of main display).
    public func resolveScreenPoint(windowFrame: CGRect) -> CGPoint {
        switch baseCorner {
        case .topLeft:
            return CGPoint(x: windowFrame.minX + x, y: windowFrame.minY + y)
        case .topRight:
            return CGPoint(x: windowFrame.maxX - x, y: windowFrame.minY + y)
        case .bottomLeft:
            return CGPoint(x: windowFrame.minX + x, y: windowFrame.maxY - y)
        case .bottomRight:
            return CGPoint(x: windowFrame.maxX - x, y: windowFrame.maxY - y)
        }
    }
}

public struct AXElementTarget: Codable, Hashable, Sendable {
    public var role: String
    public var subrole: String?
    public var title: String?
    public var elementDescription: String?
    public var identifier: String?
    public var valuePreview: String?
    public var ancestorRoles: [String]
    public var indexInParent: Int?
    public var windowTitle: String?
    public var neighborTitles: [String]

    public init(
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        elementDescription: String? = nil,
        identifier: String? = nil,
        valuePreview: String? = nil,
        ancestorRoles: [String] = [],
        indexInParent: Int? = nil,
        windowTitle: String? = nil,
        neighborTitles: [String] = []
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.elementDescription = elementDescription
        self.identifier = identifier
        self.valuePreview = valuePreview
        self.ancestorRoles = ancestorRoles
        self.indexInParent = indexInParent
        self.windowTitle = windowTitle
        self.neighborTitles = neighborTitles
    }

    public var displayLabel: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return "\"\(title)\""
        }
        if let desc = elementDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            return "\"\(desc)\""
        }
        if let id = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let val = valuePreview?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
            return "\"\(val.prefix(32))\""
        }
        return friendlyRoleName
    }

    public var friendlyRoleName: String {
        let stripped = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
        return stripped.isEmpty ? "Element" : stripped
    }

    /// Computes a deterministic similarity score against another AX element snapshot.
    public func matchScore(against candidate: AXElementTarget) -> Int {
        var score = 0
        if role == candidate.role {
            score += 20
        } else {
            return 0
        }

        if let id = identifier, !id.isEmpty, id == candidate.identifier {
            score += 60
        }
        if let t = title, !t.isEmpty, t == candidate.title {
            score += 50
        } else if let t = title, let ct = candidate.title, !t.isEmpty, ct.localizedCaseInsensitiveContains(t) {
            score += 18
        }
        if let d = elementDescription, !d.isEmpty, d == candidate.elementDescription {
            score += 35
        }
        if let sr = subrole, !sr.isEmpty, sr == candidate.subrole {
            score += 10
        }
        if !ancestorRoles.isEmpty && ancestorRoles == candidate.ancestorRoles {
            score += 15
        } else {
            let overlap = Set(ancestorRoles).intersection(Set(candidate.ancestorRoles)).count
            score += min(overlap * 2, 10)
        }
        if let idx = indexInParent, idx == candidate.indexInParent {
            score += 10
        }
        if !neighborTitles.isEmpty && !candidate.neighborTitles.isEmpty {
            let overlap = Set(neighborTitles).intersection(Set(candidate.neighborTitles)).count
            score += min(overlap * 8, 24)
        }
        return score
    }
}
