import Foundation

public struct RecordedRawEvent: Equatable, Sendable {
    public enum Payload: Equatable, Sendable {
        case keyDown(
            keystroke: Keystroke,
            characters: String?,
            clipboardText: String?
        )
        case mouseClick(
            button: MouseButtonType,
            modifiers: ModifierFlags,
            screenPoint: CodablePoint,
            windowFrame: CodableRect?,
            elementTarget: AXElementTarget?,
            menuPath: [String]?,
            menuBarItemTitle: String?,
            dockItemName: String?,
            dockTargetBundleID: String?
        )
        case appActivated(
            app: AppReference,
            windowTitle: String?
        )
    }

    public var timestamp: TimeInterval
    public var app: AppReference?
    public var payload: Payload

    public init(timestamp: TimeInterval, app: AppReference?, payload: Payload) {
        self.timestamp = timestamp
        self.app = app
        self.payload = payload
    }
}

public struct CodableRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
