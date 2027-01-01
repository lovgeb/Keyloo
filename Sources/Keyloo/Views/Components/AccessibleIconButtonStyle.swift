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

/// Shared accessible button style replacing plain styling on compact icon,
/// chip, and custom row buttons. Enforces at least a 24×24 pt pointer hit target
/// (WCAG 2.2 SC 2.5.8), tracks pointer hover and pressed states, and draws a
/// visible 2 pt high-contrast focus ring (WCAG 2.2 SC 2.4.7).
public struct AccessibleIconButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat
    private let minWidth: CGFloat
    private let minHeight: CGFloat
    private let ringPadding: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        minWidth: CGFloat = 24,
        minHeight: CGFloat = 24,
        ringPadding: CGFloat = 0,
        isFocused: Bool? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.ringPadding = ringPadding
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        let style = InteractiveIconButtonStyle(
            cornerRadius: cornerRadius,
            minWidth: minWidth,
            minHeight: minHeight,
            ringPadding: ringPadding,
            isFocused: isFocusedOverride
        )
        return style.makeBody(configuration: configuration)
    }
}

extension ButtonStyle where Self == AccessibleIconButtonStyle {
    public static var accessibleIcon: AccessibleIconButtonStyle {
        AccessibleIconButtonStyle()
    }

    public static func accessibleIcon(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        minWidth: CGFloat = 24,
        minHeight: CGFloat = 24,
        ringPadding: CGFloat = 0,
        isFocused: Bool? = nil
    ) -> AccessibleIconButtonStyle {
        AccessibleIconButtonStyle(
            cornerRadius: cornerRadius,
            minWidth: minWidth,
            minHeight: minHeight,
            ringPadding: ringPadding,
            isFocused: isFocused
        )
    }
}
