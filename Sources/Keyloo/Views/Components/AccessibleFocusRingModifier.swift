import SwiftUI

/// Draws a high-contrast accent focus ring when a control has keyboard focus.
/// Respects `KeylooTheme` dynamic colors and macOS Increase Contrast preferences in Light and Dark modes.
public struct AccessibleFocusRingModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let isFocused: Bool
    private let cornerRadius: KeylooTheme.CornerRadiusToken
    private let lineWidth: KeylooTheme.FocusRingWidthToken
    private let padding: CGFloat
    private let color: Color

    public init(
        isFocused: Bool,
        cornerRadius: KeylooTheme.CornerRadiusToken = .control,
        lineWidth: KeylooTheme.FocusRingWidthToken = .standard,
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
            ? max(lineWidth.points, KeylooTheme.FocusRingWidth.increasedContrast)
            : lineWidth.points

        content
            .overlay(
                cornerRadius.shape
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
        cornerRadius: KeylooTheme.CornerRadiusToken = .control,
        lineWidth: KeylooTheme.FocusRingWidthToken = .standard,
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
