import AppKit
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

extension View {
    /// Marks a view as a semantic accessibility heading (WCAG 2.2 SC 1.3.1, G115).
    /// Applies `.accessibilityAddTraits(.isHeader)` on macOS 13+ and
    /// `.accessibilityHeading(_:)` hierarchy levels on macOS 14+.
    public func semanticHeading(_ level: SemanticHeadingLevel = .h2) -> some View {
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

/// Observes optional status text changes and posts non-empty messages through
/// `AccessibilityAnnouncer` without moving keyboard focus (WCAG 2.2 SC 4.1.3).
public struct AnnouncedStatusModifier: ViewModifier {
    private let message: String?
    private let priority: NSAccessibilityPriorityLevel
    private let debounce: TimeInterval
    private let key: String?
    private let resetToken: AnyHashable?
    private let announceOnAppear: Bool
    private let announcer: AccessibilityAnnouncer?

    @State private var fallbackKey = UUID().uuidString

    public init(
        message: String?,
        priority: NSAccessibilityPriorityLevel = .medium,
        debounce: TimeInterval = 0,
        key: String? = nil,
        resetToken: AnyHashable? = nil,
        announceOnAppear: Bool = true,
        announcer: AccessibilityAnnouncer? = nil
    ) {
        self.message = message
        self.priority = priority
        self.debounce = debounce
        self.key = key
        self.resetToken = resetToken
        self.announceOnAppear = announceOnAppear
        self.announcer = announcer
    }

    @MainActor
    private var resolvedAnnouncer: AccessibilityAnnouncer {
        announcer ?? .shared
    }

    private var effectiveKey: String {
        key ?? fallbackKey
    }

    @MainActor
    public func body(content: Content) -> some View {
        content
            .onAppear {
                if announceOnAppear {
                    scheduleOrCancel(for: message)
                }
            }
            .onChange(of: message) { newMessage in
                scheduleOrCancel(for: newMessage)
            }
            .onChange(of: resetToken) { _ in
                guard debounce > 0,
                    let message,
                    !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    resolvedAnnouncer.hasPendingAnnouncement(forKey: effectiveKey)
                else {
                    return
                }
                resolvedAnnouncer.announceDebounced(
                    message,
                    priority: priority,
                    debounce: debounce,
                    key: effectiveKey
                )
            }
            .onDisappear {
                resolvedAnnouncer.cancelPendingAnnouncement(forKey: effectiveKey)
            }
    }

    @MainActor
    private func scheduleOrCancel(for newMessage: String?) {
        guard let newMessage,
            !newMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            resolvedAnnouncer.cancelPendingAnnouncement(forKey: effectiveKey)
            return
        }

        resolvedAnnouncer.announceDebounced(
            newMessage,
            priority: priority,
            debounce: debounce,
            key: effectiveKey
        )
    }
}

extension View {
    /// Announces non-empty status text changes to VoiceOver via `AccessibilityAnnouncer`
    /// without moving keyboard focus (WCAG 2.2 SC 4.1.3).
    public func announceStatus(
        _ message: String?,
        priority: NSAccessibilityPriorityLevel = .medium,
        debounce: TimeInterval = 0,
        key: String? = nil,
        resetToken: AnyHashable? = nil,
        announceOnAppear: Bool = true,
        announcer: AccessibilityAnnouncer? = nil
    ) -> some View {
        modifier(
            AnnouncedStatusModifier(
                message: message,
                priority: priority,
                debounce: debounce,
                key: key,
                resetToken: resetToken,
                announceOnAppear: announceOnAppear,
                announcer: announcer
            )
        )
    }
}

/// Visual and semantic severity style for `InlineValidationBanner`.
public enum InlineValidationStyle: Sendable, Equatable {
    case error
    case warning
    case info

    public var systemImage: String {
        switch self {
        case .error, .warning:
            return "exclamationmark.triangle.fill"
        case .info:
            return "info.circle.fill"
        }
    }

    public var iconColor: Color {
        switch self {
        case .error:
            return KeylooTheme.recordIcon
        case .warning, .info:
            return KeylooTheme.statusWarning
        }
    }

    public var textColor: Color {
        switch self {
        case .error:
            return KeylooTheme.recordText
        case .warning, .info:
            return KeylooTheme.warningText
        }
    }

    public var defaultAnnouncementPriority: NSAccessibilityPriorityLevel {
        switch self {
        case .error:
            return .high
        case .warning, .info:
            return .medium
        }
    }
}

/// Reusable inline validation banner rendering a decorative SF Symbol (hidden from
/// VoiceOver), styled error or warning text, and automatic VoiceOver status
/// announcement via `AnnouncedStatusModifier` (WCAG 2.2 SC 3.3.1, SC 4.1.3).
public struct InlineValidationBanner: View {
    private let message: String
    private let style: InlineValidationStyle
    private let font: Font
    private let priority: NSAccessibilityPriorityLevel
    private let debounce: TimeInterval
    private let key: String?
    private let resetToken: AnyHashable?
    private let announcesStatus: Bool
    private let announcer: AccessibilityAnnouncer?

    public init(
        _ message: String,
        style: InlineValidationStyle = .warning,
        font: Font = KeylooTypography.footnote,
        priority: NSAccessibilityPriorityLevel? = nil,
        debounce: TimeInterval = 0,
        key: String? = nil,
        resetToken: AnyHashable? = nil,
        announcesStatus: Bool = true,
        announcer: AccessibilityAnnouncer? = nil
    ) {
        self.message = message
        self.style = style
        self.font = font
        self.priority = priority ?? style.defaultAnnouncementPriority
        self.debounce = debounce
        self.key = key
        self.resetToken = resetToken
        self.announcesStatus = announcesStatus
        self.announcer = announcer
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: style.systemImage)
                .font(KeylooTypography.smallIcon)
                .foregroundColor(style.iconColor)
                .accessibilityHidden(true)
            Text(message)
                .font(font)
                .foregroundColor(style.textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .announceStatus(
            announcesStatus ? message : nil,
            priority: priority,
            debounce: debounce,
            key: key,
            resetToken: resetToken,
            announcer: announcer
        )
    }
}
