import SwiftUI

/// Centralized semantic typography tokens backed by SwiftUI dynamic text styles.
///
/// Every token resolves from a semantic `Font.TextStyle` so all text, icons,
/// and form controls scale proportionally with macOS text size settings up to
/// 200% (WCAG 2.2 SC 1.4.4 Resize Text, Level AA).
public enum KeylooTypography {
    // MARK: - Display & Headings

    /// Primary editable macro title in the detail header (previously 22pt bold).
    public static let macroTitle: Font = Font.system(.title2).weight(.bold)

    /// Empty-state headline (previously `.title2.weight(.semibold)`).
    public static let emptyStateTitle: Font = Font.system(.title2).weight(.semibold)

    /// Quick Launcher search field input (previously 18pt regular).
    public static let searchInput: Font = Font.system(.title3)

    /// Quick Launcher search icon (previously 18pt medium).
    public static let searchInputIcon: Font = Font.system(.title3).weight(.medium)

    /// Card and section titles (previously 14pt–15pt semibold).
    public static let sectionHeader: Font = Font.system(.headline)

    /// Popover, sheet, and HUD titles (previously 13pt semibold).
    public static let popoverTitle: Font = Font.system(.headline)

    // MARK: - Body & Controls

    /// Standard body copy and inline labels (previously 13pt regular).
    public static let body: Font = Font.system(.body)

    /// Medium-emphasis body text such as sidebar macro names (previously 13pt medium).
    public static let bodyMedium: Font = Font.system(.body).weight(.medium)

    /// Semibold body text such as launcher row titles and HUD headings (previously 13pt semibold).
    public static let bodySemibold: Font = Font.system(.body).weight(.semibold)

    /// Subheadline text for secondary labels.
    public static let subheadline: Font = Font.system(.subheadline)

    /// Standard form inputs, buttons, and descriptions (previously 12pt regular).
    public static let callout: Font = Font.system(.callout)

    /// Medium-emphasis controls, buttons, and row titles (previously 12pt medium).
    public static let calloutMedium: Font = Font.system(.callout).weight(.medium)

    /// Semibold banners, buttons, and sub-section headings (previously 12pt semibold).
    public static let calloutSemibold: Font = Font.system(.callout).weight(.semibold)

    /// Monospaced editor text such as AppleScript source (previously 12pt monospaced).
    public static let calloutMonospaced: Font = Font.system(.callout, design: .monospaced)

    /// Semibold monospaced values such as formatted date previews (previously 12pt semibold monospaced).
    public static let calloutMonospacedSemibold: Font = Font.system(.callout, design: .monospaced).weight(.semibold)

    /// Semibold rounded hotkey labels (previously 12pt semibold rounded).
    public static let calloutRoundedSemibold: Font = Font.system(.callout, design: .rounded).weight(.semibold)

    // MARK: - Footnotes & Captions

    /// Secondary metadata, helper copy, and compact inputs (previously 11pt regular).
    public static let footnote: Font = Font.system(.footnote)

    /// Medium-emphasis section labels and compact buttons (previously 11pt medium).
    public static let footnoteMedium: Font = Font.system(.footnote).weight(.medium)

    /// Semibold category headers and compact indicators (previously 11pt semibold).
    public static let footnoteSemibold: Font = Font.system(.footnote).weight(.semibold)

    /// Monospaced paths, URLs, and warning details (previously 11pt monospaced).
    public static let footnoteMonospaced: Font = Font.system(.footnote, design: .monospaced)

    /// Semibold monospaced date pattern tokens (previously 11pt semibold monospaced).
    public static let footnoteMonospacedSemibold: Font = Font.system(.footnote, design: .monospaced).weight(.semibold)

    /// Semibold rounded shortcut pills in Quick Launcher (previously 11pt semibold rounded).
    public static let footnoteRoundedSemibold: Font = Font.system(.footnote, design: .rounded).weight(.semibold)

    /// Bold rounded step number badges (previously 11pt bold rounded).
    public static let footnoteRoundedBold: Font = Font.system(.footnote, design: .rounded).weight(.bold)

    /// Compact captions and subtitles (previously 10pt regular).
    public static let caption: Font = Font.system(.caption)

    /// Medium-emphasis captions such as app scope pills (previously 10pt medium).
    public static let captionMedium: Font = Font.system(.caption).weight(.medium)

    /// Semibold captions.
    public static let captionSemibold: Font = Font.system(.caption).weight(.semibold)

    /// Bold status badge labels (previously 10pt bold).
    public static let captionBold: Font = Font.system(.caption).weight(.bold)

    /// Semibold rounded compact keycaps such as ESC and sidebar shortcuts (previously 10pt semibold rounded).
    public static let captionRoundedSemibold: Font = Font.system(.caption, design: .rounded).weight(.semibold)

    /// Micro-level auxiliary icons and indicators (previously 8pt–9pt regular).
    public static let caption2: Font = Font.system(.caption2)

    /// Semibold micro-level disclosure chevrons (previously 9pt semibold).
    public static let caption2Semibold: Font = Font.system(.caption2).weight(.semibold)

    /// Bold micro-level context badges such as CURRENT APP (previously 9pt bold).
    public static let caption2Bold: Font = Font.system(.caption2).weight(.bold)

    // MARK: - Symbolic Icons

    /// Large hero SF Symbols in empty states (previously 28pt–48pt).
    public static let emptyStateIcon: Font = Font.system(.largeTitle)

    /// Medium-large SF Symbols in permission and import cards (previously 24pt).
    public static let cardIcon: Font = Font.system(.title2)

    /// Banner and toolbar SF Symbols (previously 16pt).
    public static let bannerIcon: Font = Font.system(.title3)

    /// Action row category SF Symbols (previously 13pt medium).
    public static let rowIcon: Font = Font.system(.body).weight(.medium)

    /// Standard control SF Symbols (previously 12pt).
    public static let controlIcon: Font = Font.system(.callout)

    /// Small inline SF Symbols (previously 11pt).
    public static let smallIcon: Font = Font.system(.footnote)

    /// Small semibold inline SF Symbols such as checkmarks and bolt icons (previously 11pt semibold).
    public static let smallIconSemibold: Font = Font.system(.footnote).weight(.semibold)
}
