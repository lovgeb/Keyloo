import SwiftUI

extension Color {
    public static let keylooAccent = KeylooTheme.accentFill
    public static let keylooControlBorder = KeylooTheme.controlBorder
    public static let keylooRecordIcon = KeylooTheme.recordIcon
    public static let keylooStatusSuccess = KeylooTheme.statusSuccess
    public static let keylooStatusWarning = KeylooTheme.statusWarning
    public static let keylooSelectedAccent = KeylooTheme.selectedAccent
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

extension View {
    public func keylooInputBorder(cornerRadius: CGFloat, isHighlighted: Bool = false) -> some View {
        modifier(KeylooInputBorderModifier(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
    }
}
