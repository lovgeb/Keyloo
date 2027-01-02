import AppKit
import SwiftUI

/// Renders a standard Keyloo card surface with continuous card corner radius
/// and an adaptive border that increases contrast when macOS Increase Contrast is active.
public struct KeylooCardSurfaceModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let fill: Color
    private let borderColor: Color?
    private let isHighlighted: Bool

    public init(
        fill: Color = Color(nsColor: NSColor.controlBackgroundColor),
        borderColor: Color? = nil,
        isHighlighted: Bool = false
    ) {
        self.fill = fill
        self.borderColor = borderColor
        self.isHighlighted = isHighlighted
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.card, style: .continuous)
        let resolvedBorderColor: Color = {
            if let borderColor {
                return borderColor
            }
            if isHighlighted {
                return KeylooTheme.accentFill
            }
            return colorSchemeContrast == .increased
                ? KeylooTheme.controlBorder
                : Color(nsColor: NSColor.separatorColor).opacity(0.6)
        }()
        let resolvedLineWidth =
            isHighlighted
            ? KeylooTheme.BorderWidth.active
            : KeylooTheme.BorderWidth.hairline

        content
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(resolvedBorderColor, lineWidth: resolvedLineWidth))
    }
}

/// Renders an input or control container surface with continuous corner radius
/// and a WCAG 2.2 SC 1.4.11 compliant adaptive border.
public struct KeylooInputSurfaceModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat
    private let fill: Color
    private let isHighlighted: Bool

    public init(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        fill: Color = Color(nsColor: NSColor.controlBackgroundColor),
        isHighlighted: Bool = false
    ) {
        self.cornerRadius = cornerRadius
        self.fill = fill
        self.isHighlighted = isHighlighted
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let resolvedBorderColor = isHighlighted ? KeylooTheme.accentFill : KeylooTheme.controlBorder
        let resolvedLineWidth: CGFloat = {
            if isHighlighted {
                return KeylooTheme.BorderWidth.active
            }
            return colorSchemeContrast == .increased
                ? KeylooTheme.BorderWidth.active
                : KeylooTheme.BorderWidth.hairline
        }()

        content
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(resolvedBorderColor, lineWidth: resolvedLineWidth))
    }
}

/// Renders a floating material panel surface (HUD, Quick Launcher, Conflict Palette,
/// Repeat sheet) with unified continuous corner radius and adaptive hairline border.
public struct KeylooFloatingPanelSurfaceModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat
    private let borderColor: Color?
    private let isEmphasized: Bool
    private let lineWidth: CGFloat?

    public init(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.floatingPanel,
        borderColor: Color? = nil,
        isEmphasized: Bool = false,
        lineWidth: CGFloat? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.borderColor = borderColor
        self.isEmphasized = isEmphasized
        self.lineWidth = lineWidth
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let resolvedBorderColor: Color = {
            if let borderColor {
                return colorSchemeContrast == .increased ? borderColor : borderColor.opacity(0.65)
            }
            return KeylooTheme.floatingPanelBorder
        }()
        let resolvedLineWidth: CGFloat = {
            if let lineWidth {
                return lineWidth
            }
            return isEmphasized
                ? KeylooTheme.BorderWidth.active
                : KeylooTheme.BorderWidth.hairline
        }()

        content
            .background(shape.fill(.ultraThickMaterial))
            .overlay(shape.strokeBorder(resolvedBorderColor, lineWidth: resolvedLineWidth))
    }
}

extension View {
    public func keylooCardSurface(
        fill: Color = Color(nsColor: NSColor.controlBackgroundColor),
        borderColor: Color? = nil,
        isHighlighted: Bool = false
    ) -> some View {
        modifier(
            KeylooCardSurfaceModifier(
                fill: fill,
                borderColor: borderColor,
                isHighlighted: isHighlighted
            )
        )
    }

    public func keylooInputSurface(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        fill: Color = Color(nsColor: NSColor.controlBackgroundColor),
        isHighlighted: Bool = false
    ) -> some View {
        modifier(
            KeylooInputSurfaceModifier(
                cornerRadius: cornerRadius,
                fill: fill,
                isHighlighted: isHighlighted
            )
        )
    }

    public func keylooFloatingPanelSurface(
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.floatingPanel,
        borderColor: Color? = nil,
        isEmphasized: Bool = false,
        lineWidth: CGFloat? = nil
    ) -> some View {
        modifier(
            KeylooFloatingPanelSurfaceModifier(
                cornerRadius: cornerRadius,
                borderColor: borderColor,
                isEmphasized: isEmphasized,
                lineWidth: lineWidth
            )
        )
    }
}
