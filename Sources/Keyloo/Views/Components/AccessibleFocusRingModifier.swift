import SwiftUI

/// Draws a high-contrast accent focus ring when a control has keyboard focus.
/// Respects `KeylooTheme` dynamic colors and macOS Increase Contrast preferences in Light and Dark modes.
public struct AccessibleFocusRingModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    static func effectiveLineWidth(
        baseLineWidth: CGFloat,
        contrast: ColorSchemeContrast
    ) -> CGFloat {
        contrast == .increased ? max(baseLineWidth, 2.5) : baseLineWidth
    }

    public func body(content: Content) -> some View {
        let resolvedLineWidth = Self.effectiveLineWidth(
            baseLineWidth: lineWidth,
            contrast: colorSchemeContrast
        )

        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(color, lineWidth: resolvedLineWidth)
                    .padding(-padding)
                    .opacity(isFocused ? 1 : 0)
                    .animation(KeylooMotion.focusRing(reduceMotion: reduceMotion), value: isFocused)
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
