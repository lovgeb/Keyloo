import SwiftUI

/// Semantic heading hierarchy level mapped to `AccessibilityHeadingLevel` on macOS 14+.
public enum SemanticHeadingLevel: Sendable, Equatable {
    case h1
    case h2
    case h3
    case h4
    case h5
    case h6
    case unspecified

    @available(macOS 14.0, *)
    var accessibilityHeadingLevel: AccessibilityHeadingLevel {
        switch self {
        case .h1: return .h1
        case .h2: return .h2
        case .h3: return .h3
        case .h4: return .h4
        case .h5: return .h5
        case .h6: return .h6
        case .unspecified: return .unspecified
        }
    }
}

private struct SemanticHeadingModifier: ViewModifier {
    let level: SemanticHeadingLevel

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading(level.accessibilityHeadingLevel)
        } else {
            content
                .accessibilityAddTraits(.isHeader)
        }
    }
}

public extension View {
    /// Marks a view as a semantic accessibility heading (WCAG 2.2 SC 1.3.1, G115).
    /// Applies `.accessibilityAddTraits(.isHeader)` on macOS 13+ and
    /// `.accessibilityHeading(_:)` hierarchy levels on macOS 14+.
    func semanticHeading(_ level: SemanticHeadingLevel = .h2) -> some View {
        modifier(SemanticHeadingModifier(level: level))
    }
}

/// Reusable semantic heading view that styles heading text and exposes the
/// `.isHeader` accessibility trait (plus heading level on macOS 14+).
public struct SectionHeading: View {
    private let title: String
    private let font: Font
    private let color: Color?
    private let level: SemanticHeadingLevel

    public init(
        _ title: String,
        font: Font = KeylooTypography.sectionHeader,
        color: Color? = nil,
        level: SemanticHeadingLevel = .h2
    ) {
        self.title = title
        self.font = font
        self.color = color
        self.level = level
    }

    public var body: some View {
        Text(title)
            .font(font)
            .foregroundColor(color)
            .semanticHeading(level)
    }
}

/// Compact inline `LabeledContentStyle` for dense editor rows that preserves
/// tight horizontal or stacked spacing while retaining native `LabeledContent`
/// programmatic label-to-control associations (WCAG 2.2 SC 1.3.1, H44, G140).
public struct CompactInlineLabeledContentStyle: LabeledContentStyle {
    private let axis: Axis
    private let spacing: CGFloat
    private let horizontalAlignment: HorizontalAlignment
    private let verticalAlignment: VerticalAlignment

    public init(
        axis: Axis = .horizontal,
        spacing: CGFloat = 6,
        horizontalAlignment: HorizontalAlignment = .leading,
        verticalAlignment: VerticalAlignment = .center
    ) {
        self.axis = axis
        self.spacing = spacing
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
    }

    @ViewBuilder
    public func makeBody(configuration: Configuration) -> some View {
        switch axis {
        case .horizontal:
            HStack(alignment: verticalAlignment, spacing: spacing) {
                configuration.label
                configuration.content
            }
        case .vertical:
            VStack(alignment: horizontalAlignment, spacing: spacing) {
                configuration.label
                configuration.content
            }
        }
    }
}

/// Reusable labeled-field wrapper built on macOS 13 `LabeledContent` with
/// `CompactInlineLabeledContentStyle` so dense form rows keep their inline
/// layout while exposing programmatic label relationships to VoiceOver.
public struct LabeledFieldRow<Content: View>: View {
    private let label: String
    private let labelFont: Font
    private let labelColor: Color?
    private let axis: Axis
    private let spacing: CGFloat
    private let content: Content

    public init(
        _ label: String,
        labelFont: Font = KeylooTypography.callout,
        labelColor: Color? = .secondary,
        axis: Axis = .horizontal,
        spacing: CGFloat = 6,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.labelFont = labelFont
        self.labelColor = labelColor
        self.axis = axis
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        LabeledContent {
            content
        } label: {
            Text(label)
                .font(labelFont)
                .foregroundColor(labelColor)
        }
        .labeledContentStyle(
            CompactInlineLabeledContentStyle(axis: axis, spacing: spacing)
        )
    }
}
