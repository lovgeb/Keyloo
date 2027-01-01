import SwiftUI

public extension Color {
    static let keylooAccent = KeylooTheme.accentFill
    static let keylooControlBorder = KeylooTheme.controlBorder
    static let keylooRecordIcon = KeylooTheme.recordIcon
    static let keylooStatusSuccess = KeylooTheme.statusSuccess
    static let keylooStatusWarning = KeylooTheme.statusWarning
    static let keylooSelectedAccent = KeylooTheme.selectedAccent
}

/// Renders an adaptive WCAG 2.2 SC 1.4.11 compliant input/control boundary:
/// 1pt `Color.keylooControlBorder` in idle state and 1.5pt `Color.keylooAccent` when highlighted.
public struct KeylooInputBorderModifier: ViewModifier {
    private let cornerRadius: CGFloat
    private let isHighlighted: Bool

    public init(cornerRadius: CGFloat, isHighlighted: Bool = false) {
        self.cornerRadius = cornerRadius
        self.isHighlighted = isHighlighted
    }

    public func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(
                    isHighlighted ? Color.keylooAccent : Color.keylooControlBorder,
                    lineWidth: isHighlighted ? 1.5 : 1
                )
        )
    }
}

public extension View {
    func keylooInputBorder(cornerRadius: CGFloat, isHighlighted: Bool = false) -> some View {
        modifier(KeylooInputBorderModifier(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
    }
}
