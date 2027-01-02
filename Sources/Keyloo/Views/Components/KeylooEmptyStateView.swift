import SwiftUI

/// Shared empty-state surface for sidebar and detail panes with a unified
/// `.keylooCardSurface()` icon tile, semantic heading hierarchy, wrapping copy,
/// and a responsive `ViewThatFits` action container.
@MainActor
public struct KeylooEmptyStateView<Actions: View>: View {
    @ScaledMetric(relativeTo: .title3) private var iconTileSize: CGFloat = 40

    private let systemImage: String
    private let title: String
    private let message: String
    private let headingLevel: SemanticHeadingLevel
    private let titleFont: Font
    private let messageFont: Font
    private let iconColor: Color
    private let messageMaxWidth: CGFloat?
    private let horizontalPadding: CGFloat
    private let spacing: CGFloat
    private let actionSpacing: CGFloat
    private let hasActions: Bool
    private let actions: Actions

    public init(
        systemImage: String,
        title: String,
        message: String,
        headingLevel: SemanticHeadingLevel = .h2,
        titleFont: Font = KeylooTypography.sectionHeader,
        messageFont: Font = KeylooTypography.callout,
        iconColor: Color = .secondary,
        messageMaxWidth: CGFloat? = 420,
        horizontalPadding: CGFloat = 20,
        spacing: CGFloat = 10,
        actionSpacing: CGFloat = 10,
        @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            message: message,
            headingLevel: headingLevel,
            titleFont: titleFont,
            messageFont: messageFont,
            iconColor: iconColor,
            messageMaxWidth: messageMaxWidth,
            horizontalPadding: horizontalPadding,
            spacing: spacing,
            actionSpacing: actionSpacing,
            hasActions: true,
            actions: actions
        )
    }

    private init(
        systemImage: String,
        title: String,
        message: String,
        headingLevel: SemanticHeadingLevel,
        titleFont: Font,
        messageFont: Font,
        iconColor: Color,
        messageMaxWidth: CGFloat?,
        horizontalPadding: CGFloat,
        spacing: CGFloat,
        actionSpacing: CGFloat,
        hasActions: Bool,
        @ViewBuilder actions: () -> Actions
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.headingLevel = headingLevel
        self.titleFont = titleFont
        self.messageFont = messageFont
        self.iconColor = iconColor
        self.messageMaxWidth = messageMaxWidth
        self.horizontalPadding = horizontalPadding
        self.spacing = spacing
        self.actionSpacing = actionSpacing
        self.hasActions = hasActions
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: spacing) {
            Image(systemName: systemImage)
                .font(KeylooTypography.bannerIcon)
                .foregroundColor(iconColor)
                .frame(width: iconTileSize, height: iconTileSize)
                .keylooCardSurface()
                .accessibilityHidden(true)

            SectionHeading(
                title,
                font: titleFont,
                level: headingLevel
            )
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Text(message)
                .font(messageFont)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: messageMaxWidth)

            if hasActions {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: actionSpacing) {
                        actions
                    }
                    WrappingHStack(horizontalSpacing: actionSpacing, verticalSpacing: 8) {
                        actions
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension KeylooEmptyStateView where Actions == EmptyView {
    public init(
        systemImage: String,
        title: String,
        message: String,
        headingLevel: SemanticHeadingLevel = .h2,
        titleFont: Font = KeylooTypography.sectionHeader,
        messageFont: Font = KeylooTypography.callout,
        iconColor: Color = .secondary,
        messageMaxWidth: CGFloat? = 420,
        horizontalPadding: CGFloat = 20,
        spacing: CGFloat = 10
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            message: message,
            headingLevel: headingLevel,
            titleFont: titleFont,
            messageFont: messageFont,
            iconColor: iconColor,
            messageMaxWidth: messageMaxWidth,
            horizontalPadding: horizontalPadding,
            spacing: spacing,
            actionSpacing: 10,
            hasActions: false
        ) {
            EmptyView()
        }
    }
}
