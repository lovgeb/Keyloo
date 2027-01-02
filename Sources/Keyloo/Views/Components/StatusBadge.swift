import SwiftUI

/// Semantic tone for `StatusBadge`.
public enum StatusBadgeTone {
    case accent
    case success
    case warning
    case destructive
    case onAccent

    var foregroundColor: Color {
        switch self {
        case .accent:
            return KeylooTheme.accentText
        case .success:
            return KeylooTheme.successText
        case .warning:
            return KeylooTheme.warningText
        case .destructive:
            return KeylooTheme.recordText
        case .onAccent:
            return KeylooTheme.onAccentText
        }
    }

    var backgroundColor: Color {
        switch self {
        case .accent:
            return KeylooTheme.accentSubtleFill
        case .success:
            return KeylooTheme.successSubtleFill
        case .warning:
            return KeylooTheme.warningSubtleFill
        case .destructive:
            return KeylooTheme.destructiveSubtleFill
        case .onAccent:
            return KeylooTheme.selectedRowPillFill
        }
    }

    var highContrastBorderColor: Color {
        switch self {
        case .onAccent:
            return KeylooTheme.onAccentBadgeBorder
        default:
            return foregroundColor.opacity(0.8)
        }
    }
}

/// Reusable high-contrast capsule status badge backed by `KeylooTheme`.
/// Automatically adds a 1pt border when macOS Increase Contrast is enabled.
public struct StatusBadge: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let title: String
    private let tone: StatusBadgeTone
    private let font: Font
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat

    public init(
        _ title: String,
        tone: StatusBadgeTone,
        font: Font = KeylooTypography.captionBold,
        horizontalPadding: CGFloat = 6,
        verticalPadding: CGFloat = 2
    ) {
        self.title = title
        self.tone = tone
        self.font = font
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public var body: some View {
        Text(title)
            .font(font)
            .foregroundColor(tone.foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(Capsule().fill(tone.backgroundColor))
            .overlay {
                if colorSchemeContrast == .increased {
                    Capsule()
                        .strokeBorder(tone.highContrastBorderColor, lineWidth: KeylooTheme.BorderWidth.hairline)
                }
            }
    }
}
