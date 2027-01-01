import SwiftUI

/// Enumerates every semantic typography role used across Keyloo views.
///
/// Every role maps to a native macOS 13 `Font.TextStyle` so text, badges,
/// controls, and SF Symbols scale proportionally with system Dynamic Type.
public enum KeylooTypographyRole: String, CaseIterable, Sendable {
    // MARK: - Display & Headings

    case macroTitle
    case emptyStateTitle
    case searchInput
    case searchInputIcon
    case sectionHeader
    case popoverTitle

    // MARK: - Body & Controls

    case body
    case bodyMedium
    case bodySemibold
    case subheadline
    case callout
    case calloutMedium
    case calloutSemibold
    case calloutMonospaced
    case calloutMonospacedSemibold
    case calloutRoundedSemibold

    // MARK: - Footnotes & Captions

    case footnote
    case footnoteMedium
    case footnoteSemibold
    case footnoteMonospaced
    case footnoteMonospacedSemibold
    case footnoteRoundedSemibold
    case footnoteRoundedBold
    case caption
    case captionMedium
    case captionSemibold
    case captionBold
    case captionRoundedSemibold
    case caption2
    case caption2Semibold
    case caption2Bold

    // MARK: - Symbolic Icons

    case emptyStateIcon
    case cardIcon
    case bannerIcon
    case rowIcon
    case controlIcon
    case smallIcon
    case smallIconSemibold

    /// Native SwiftUI dynamic text style backing this typography role.
    public var textStyle: Font.TextStyle {
        switch self {
        case .emptyStateIcon:
            return .largeTitle
        case .macroTitle, .emptyStateTitle, .cardIcon:
            return .title2
        case .searchInput, .searchInputIcon, .bannerIcon:
            return .title3
        case .sectionHeader, .popoverTitle:
            return .headline
        case .body, .bodyMedium, .bodySemibold, .rowIcon:
            return .body
        case .subheadline:
            return .subheadline
        case .callout, .calloutMedium, .calloutSemibold, .calloutMonospaced,
            .calloutMonospacedSemibold, .calloutRoundedSemibold, .controlIcon:
            return .callout
        case .footnote, .footnoteMedium, .footnoteSemibold, .footnoteMonospaced,
            .footnoteMonospacedSemibold, .footnoteRoundedSemibold, .footnoteRoundedBold,
            .smallIcon, .smallIconSemibold:
            return .footnote
        case .caption, .captionMedium, .captionSemibold, .captionBold, .captionRoundedSemibold:
            return .caption
        case .caption2, .caption2Semibold, .caption2Bold:
            return .caption2
        }
    }

    /// Font weight applied to this typography role.
    public var weight: Font.Weight {
        switch self {
        case .macroTitle, .footnoteRoundedBold, .captionBold, .caption2Bold:
            return .bold
        case .emptyStateTitle, .bodySemibold, .calloutSemibold, .calloutMonospacedSemibold,
            .calloutRoundedSemibold, .footnoteSemibold, .footnoteMonospacedSemibold,
            .footnoteRoundedSemibold, .captionSemibold, .captionRoundedSemibold,
            .caption2Semibold, .smallIconSemibold:
            return .semibold
        case .searchInputIcon, .bodyMedium, .calloutMedium, .footnoteMedium, .captionMedium,
            .rowIcon:
            return .medium
        case .searchInput, .sectionHeader, .popoverTitle, .body, .subheadline, .callout,
            .calloutMonospaced, .footnote, .footnoteMonospaced, .caption, .caption2,
            .emptyStateIcon, .cardIcon, .bannerIcon, .controlIcon, .smallIcon:
            return .regular
        }
    }

    /// Font design applied to this typography role.
    public var design: Font.Design {
        switch self {
        case .calloutMonospaced, .calloutMonospacedSemibold, .footnoteMonospaced,
            .footnoteMonospacedSemibold:
            return .monospaced
        case .calloutRoundedSemibold, .footnoteRoundedSemibold, .footnoteRoundedBold,
            .captionRoundedSemibold:
            return .rounded
        default:
            return .default
        }
    }

    /// Resolved dynamic SwiftUI `Font` for this role.
    public var font: Font {
        let base = design == .default ? Font.system(textStyle) : Font.system(textStyle, design: design)
        return weight == .regular ? base : base.weight(weight)
    }
}

/// Centralized semantic typography tokens backed by SwiftUI dynamic text styles.
///
/// Every token resolves from a semantic `Font.TextStyle` so all text, icons,
/// and form controls scale proportionally with macOS text size settings up to
/// 200% (WCAG 2.2 SC 1.4.4 Resize Text, Level AA).
public enum KeylooTypography {
    /// Resolves the dynamic SwiftUI `Font` for a semantic typography role.
    public static func font(for role: KeylooTypographyRole) -> Font {
        role.font
    }

    // MARK: - Display & Headings

    /// Primary editable macro title in the detail header (previously 22pt bold).
    public static let macroTitle: Font = KeylooTypographyRole.macroTitle.font

    /// Empty-state headline (previously `.title2.weight(.semibold)`).
    public static let emptyStateTitle: Font = KeylooTypographyRole.emptyStateTitle.font

    /// Quick Launcher search field input (previously 18pt regular).
    public static let searchInput: Font = KeylooTypographyRole.searchInput.font

    /// Quick Launcher search icon (previously 18pt medium).
    public static let searchInputIcon: Font = KeylooTypographyRole.searchInputIcon.font

    /// Card and section titles (previously 14pt–15pt semibold).
    public static let sectionHeader: Font = KeylooTypographyRole.sectionHeader.font

    /// Popover, sheet, and HUD titles (previously 13pt semibold).
    public static let popoverTitle: Font = KeylooTypographyRole.popoverTitle.font

    // MARK: - Body & Controls

    /// Standard body copy and inline labels (previously 13pt regular).
    public static let body: Font = KeylooTypographyRole.body.font

    /// Medium-emphasis body text such as sidebar macro names (previously 13pt medium).
    public static let bodyMedium: Font = KeylooTypographyRole.bodyMedium.font

    /// Semibold body text such as launcher row titles and HUD headings (previously 13pt semibold).
    public static let bodySemibold: Font = KeylooTypographyRole.bodySemibold.font

    /// Subheadline text for secondary labels.
    public static let subheadline: Font = KeylooTypographyRole.subheadline.font

    /// Standard form inputs, buttons, and descriptions (previously 12pt regular).
    public static let callout: Font = KeylooTypographyRole.callout.font

    /// Medium-emphasis controls, buttons, and row titles (previously 12pt medium).
    public static let calloutMedium: Font = KeylooTypographyRole.calloutMedium.font

    /// Semibold banners, buttons, and sub-section headings (previously 12pt semibold).
    public static let calloutSemibold: Font = KeylooTypographyRole.calloutSemibold.font

    /// Monospaced editor text such as AppleScript source (previously 12pt monospaced).
    public static let calloutMonospaced: Font = KeylooTypographyRole.calloutMonospaced.font

    /// Semibold monospaced values such as formatted date previews (previously 12pt semibold monospaced).
    public static let calloutMonospacedSemibold: Font = KeylooTypographyRole.calloutMonospacedSemibold.font

    /// Semibold rounded hotkey labels (previously 12pt semibold rounded).
    public static let calloutRoundedSemibold: Font = KeylooTypographyRole.calloutRoundedSemibold.font

    // MARK: - Footnotes & Captions

    /// Secondary metadata, helper copy, and compact inputs (previously 11pt regular).
    public static let footnote: Font = KeylooTypographyRole.footnote.font

    /// Medium-emphasis section labels and compact buttons (previously 11pt medium).
    public static let footnoteMedium: Font = KeylooTypographyRole.footnoteMedium.font

    /// Semibold category headers and compact indicators (previously 11pt semibold).
    public static let footnoteSemibold: Font = KeylooTypographyRole.footnoteSemibold.font

    /// Monospaced paths, URLs, and warning details (previously 11pt monospaced).
    public static let footnoteMonospaced: Font = KeylooTypographyRole.footnoteMonospaced.font

    /// Semibold monospaced date pattern tokens (previously 11pt semibold monospaced).
    public static let footnoteMonospacedSemibold: Font = KeylooTypographyRole.footnoteMonospacedSemibold.font

    /// Semibold rounded shortcut pills in Quick Launcher (previously 11pt semibold rounded).
    public static let footnoteRoundedSemibold: Font = KeylooTypographyRole.footnoteRoundedSemibold.font

    /// Bold rounded step number badges (previously 11pt bold rounded).
    public static let footnoteRoundedBold: Font = KeylooTypographyRole.footnoteRoundedBold.font

    /// Compact captions and subtitles (previously 10pt regular).
    public static let caption: Font = KeylooTypographyRole.caption.font

    /// Medium-emphasis captions such as app scope pills (previously 10pt medium).
    public static let captionMedium: Font = KeylooTypographyRole.captionMedium.font

    /// Semibold captions.
    public static let captionSemibold: Font = KeylooTypographyRole.captionSemibold.font

    /// Bold status badge labels (previously 10pt bold).
    public static let captionBold: Font = KeylooTypographyRole.captionBold.font

    /// Semibold rounded compact keycaps such as ESC and sidebar shortcuts (previously 10pt semibold rounded).
    public static let captionRoundedSemibold: Font = KeylooTypographyRole.captionRoundedSemibold.font

    /// Micro-level auxiliary icons and indicators (previously 8pt–9pt regular).
    public static let caption2: Font = KeylooTypographyRole.caption2.font

    /// Semibold micro-level disclosure chevrons (previously 9pt semibold).
    public static let caption2Semibold: Font = KeylooTypographyRole.caption2Semibold.font

    /// Bold micro-level context badges such as CURRENT APP (previously 9pt bold).
    public static let caption2Bold: Font = KeylooTypographyRole.caption2Bold.font

    // MARK: - Symbolic Icons

    /// Large hero SF Symbols in empty states (previously 28pt–48pt).
    public static let emptyStateIcon: Font = KeylooTypographyRole.emptyStateIcon.font

    /// Medium-large SF Symbols in permission and import cards (previously 24pt).
    public static let cardIcon: Font = KeylooTypographyRole.cardIcon.font

    /// Banner and toolbar SF Symbols (previously 16pt).
    public static let bannerIcon: Font = KeylooTypographyRole.bannerIcon.font

    /// Action row category SF Symbols (previously 13pt medium).
    public static let rowIcon: Font = KeylooTypographyRole.rowIcon.font

    /// Standard control SF Symbols (previously 12pt).
    public static let controlIcon: Font = KeylooTypographyRole.controlIcon.font

    /// Small inline SF Symbols (previously 11pt).
    public static let smallIcon: Font = KeylooTypographyRole.smallIcon.font

    /// Small semibold inline SF Symbols such as checkmarks and bolt icons (previously 11pt semibold).
    public static let smallIconSemibold: Font = KeylooTypographyRole.smallIconSemibold.font
}
