import AppKit
import SwiftUI

/// Visual size tier for `KeycapBadge`.
public enum KeycapBadgeSize {
    /// Compact keycap for dense lists, ESC buttons, and palette headers.
    case compact
    /// Regular keycap for Quick Launcher rows and standard shortcut readouts.
    case regular
    /// Interactive keycap for editable controls such as `HotkeyRecorderView`.
    case interactive

    var horizontalPadding: CGFloat {
        switch self {
        case .compact:
            return 6
        case .regular:
            return 7
        case .interactive:
            return 10
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .compact:
            return 2
        case .regular:
            return 3
        case .interactive:
            return 5
        }
    }

    func font(for style: KeycapBadgeStyle) -> Font {
        switch self {
        case .compact:
            return KeylooTypography.captionRoundedSemibold
        case .regular:
            return KeylooTypography.footnoteRoundedSemibold
        case .interactive:
            return style == .placeholder
                ? KeylooTypography.calloutMedium
                : KeylooTypography.calloutRoundedSemibold
        }
    }
}

/// Visual contrast and interaction state for `KeycapBadge`.
public enum KeycapBadgeStyle {
    /// Neutral keycap on standard light/dark window surfaces.
    case standard
    /// Inverted high-contrast keycap on accent-selected rows.
    case onAccent
    /// Muted keycap on selected rows when the window is inactive.
    case onInactiveSelection
    /// Active recording state with accent tint and emphasized border.
    case recording
    /// Empty placeholder state for interactive recorders.
    case placeholder

    func foregroundColor(for size: KeycapBadgeSize) -> Color {
        switch self {
        case .standard:
            return size == .interactive ? .primary : .secondary
        case .onAccent:
            return KeylooTheme.onAccentText
        case .onInactiveSelection:
            return KeylooTheme.inactiveSelectedRowText
        case .recording:
            return .primary
        case .placeholder:
            return .secondary
        }
    }

    var backgroundColor: Color {
        switch self {
        case .standard, .placeholder:
            return Color(nsColor: NSColor.controlBackgroundColor)
        case .onAccent:
            return KeylooTheme.selectedRowPillFill
        case .onInactiveSelection:
            return KeylooTheme.inactiveSelectedRowPillFill
        case .recording:
            return KeylooTheme.accentSubtleFill
        }
    }
}

/// Default text + optional leading icon content for `KeycapBadge`.
public struct KeycapBadgeLabel: View {
    private let text: String
    private let size: KeycapBadgeSize
    private let style: KeycapBadgeStyle
    private let leadingSystemImage: String?
    private let leadingIconColor: Color?

    public init(
        _ text: String,
        size: KeycapBadgeSize,
        style: KeycapBadgeStyle,
        leadingSystemImage: String? = nil,
        leadingIconColor: Color? = nil
    ) {
        self.text = text
        self.size = size
        self.style = style
        self.leadingSystemImage = leadingSystemImage
        self.leadingIconColor = leadingIconColor
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let leadingSystemImage {
                Image(systemName: leadingSystemImage)
                    .font(KeylooTypography.caption2Semibold)
                    .foregroundColor(leadingIconColor ?? style.foregroundColor(for: size))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(size.font(for: style))
                .foregroundColor(style.foregroundColor(for: size))
        }
    }
}

/// Shared shortcut keycap badge used across sidebar rows, Quick Launcher,
/// Conflict Palette, and `HotkeyRecorderView`.
/// Automatically increases border contrast when macOS Increase Contrast is enabled.
public struct KeycapBadge<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let size: KeycapBadgeSize
    private let style: KeycapBadgeStyle
    private let borderColorOverride: Color?
    private let isBorderEmphasized: Bool
    private let content: Content

    public init(
        size: KeycapBadgeSize = .regular,
        style: KeycapBadgeStyle = .standard,
        borderColorOverride: Color? = nil,
        isBorderEmphasized: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        self.style = style
        self.borderColorOverride = borderColorOverride
        self.isBorderEmphasized = isBorderEmphasized
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.pill, style: .continuous)

        content
            .padding(.horizontal, size.horizontalPadding)
            .padding(.vertical, size.verticalPadding)
            .background(shape.fill(style.backgroundColor))
            .overlay(shape.strokeBorder(resolvedBorderColor, lineWidth: resolvedBorderWidth))
    }

    private var resolvedBorderColor: Color {
        if let borderColorOverride {
            return borderColorOverride
        }
        switch style {
        case .recording:
            return KeylooTheme.accentFill
        case .onAccent:
            return colorSchemeContrast == .increased
                ? Color.white.opacity(0.85)
                : Color.white.opacity(0.32)
        case .onInactiveSelection:
            return KeylooTheme.controlBorder
        case .standard, .placeholder:
            if colorSchemeContrast == .increased || size == .interactive {
                return KeylooTheme.controlBorder
            }
            return Color(nsColor: NSColor.separatorColor)
        }
    }

    private var resolvedBorderWidth: CGFloat {
        if style == .recording || isBorderEmphasized {
            return KeylooTheme.BorderWidth.active
        }
        return KeylooTheme.BorderWidth.hairline
    }
}

extension KeycapBadge where Content == KeycapBadgeLabel {
    public init(
        _ text: String,
        size: KeycapBadgeSize = .regular,
        style: KeycapBadgeStyle = .standard,
        leadingSystemImage: String? = nil,
        leadingIconColor: Color? = nil,
        borderColorOverride: Color? = nil,
        isBorderEmphasized: Bool = false
    ) {
        self.init(
            size: size,
            style: style,
            borderColorOverride: borderColorOverride,
            isBorderEmphasized: isBorderEmphasized
        ) {
            KeycapBadgeLabel(
                text,
                size: size,
                style: style,
                leadingSystemImage: leadingSystemImage,
                leadingIconColor: leadingIconColor
            )
        }
    }
}
