import SwiftUI

/// Draws a high-contrast accent focus ring when a control has keyboard focus.
/// Respects `KeylooTheme` dynamic colors and macOS Increase Contrast preferences in Light and Dark modes.
public struct AccessibleFocusRingModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let isFocused: Bool
    private let cornerRadius: CGFloat
    private let lineWidth: CGFloat
    private let padding: CGFloat
    private let color: Color

    public init(
        isFocused: Bool,
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        lineWidth: CGFloat = 2,
        padding: CGFloat = 0,
        color: Color = KeylooTheme.focusRing
    ) {
        self.isFocused = isFocused
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.padding = padding
        self.color = color
    }

    public func body(content: Content) -> some View {
        let effectiveLineWidth =
            colorSchemeContrast == .increased
            ? max(lineWidth, 2.5)
            : lineWidth

        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(color, lineWidth: effectiveLineWidth)
                    .padding(-padding)
                    .opacity(isFocused ? 1 : 0)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    public func accessibleFocusRing(
        isFocused: Bool,
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        lineWidth: CGFloat = 2,
        padding: CGFloat = 0,
        color: Color = KeylooTheme.focusRing
    ) -> some View {
        modifier(
            AccessibleFocusRingModifier(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: lineWidth,
                padding: padding,
                color: color
            )
        )
    }
}
