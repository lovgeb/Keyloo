import AppKit
import KeylooCore
import SwiftUI

/// Shared layout tokens and formatting helpers for floating list panels
/// (`QuickLauncherPanel` and `ConflictPalettePanel`).
public enum FloatingPanelChrome {
    public static let headerHorizontalPadding: CGFloat = 16
    public static let headerVerticalPadding: CGFloat = 12
    public static let footerHorizontalPadding: CGFloat = 16
    public static let footerVerticalPadding: CGFloat = 8
    public static let rowCornerRadius: CGFloat = KeylooTheme.CornerRadius.control
    public static let hintSeparator: String = " · "

    /// Returns a singular or plural step count label (e.g. `"1 step"`, `"3 steps"`).
    public static func stepCountLabel(_ count: Int) -> String {
        count == 1 ? "1 step" : "\(count) steps"
    }

    /// Formats a floating panel row subtitle combining step count and shortcut scope.
    public static func rowSubtitle(stepCount: Int, scopeDisplayName: String) -> String {
        "\(stepCountLabel(stepCount)) · \(scopeDisplayName)"
    }

    /// Formats the active application (and optional website host) label for floating panel footers.
    public static func activeContextLabel(appName: String, websiteHost: String? = nil) -> String {
        let trimmedHost = websiteHost?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedHost, !trimmedHost.isEmpty {
            return "Active: \(appName) · \(trimmedHost)"
        }
        return "Active: \(appName)"
    }

    /// Joins non-empty keyboard hint segments with a middot separator (`" · "`).
    public static func keyboardHintsText(_ hints: [String]) -> String {
        hints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: hintSeparator)
    }
}

/// Renders the standardized active-app context label in floating panel footers.
@MainActor
struct FloatingPanelActiveContextLabel: View {
    let app: AppReference
    let websiteHost: String?
    var metrics = KeylooScaledMetrics()

    init(app: AppReference, websiteHost: String? = nil) {
        self.app = app
        self.websiteHost = websiteHost
    }

    var body: some View {
        HStack(spacing: 4) {
            AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
            Text(FloatingPanelChrome.activeContextLabel(appName: app.name, websiteHost: websiteHost))
                .font(KeylooTypography.footnote)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// Shared chrome scaffold wrapping header, divider, content, divider, and translucent footer
/// slots for `QuickLauncherPanel` and `ConflictPalettePanel`.
@MainActor
struct FloatingPanelScaffold<Header: View, Content: View, FooterLeading: View>: View {
    let keyboardHints: [String]
    let header: Header
    let content: Content
    let footerLeading: FooterLeading

    init(
        keyboardHints: [String],
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footerLeading: () -> FooterLeading
    ) {
        self.keyboardHints = keyboardHints
        self.header = header()
        self.content = content()
        self.footerLeading = footerLeading()
    }

    var body: some View {
        let hintsText = FloatingPanelChrome.keyboardHintsText(keyboardHints)

        VStack(spacing: 0) {
            header
                .padding(.horizontal, FloatingPanelChrome.headerHorizontalPadding)
                .padding(.vertical, FloatingPanelChrome.headerVerticalPadding)

            Divider()

            content

            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    footerLeading
                    Spacer(minLength: 8)
                    Text(hintsText)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    footerLeading
                    Text(hintsText)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, FloatingPanelChrome.footerHorizontalPadding)
            .padding(.vertical, FloatingPanelChrome.footerVerticalPadding)
            .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.5))
        }
    }
}
