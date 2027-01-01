import AppKit
import KeylooCore
import SwiftUI

/// Dynamic color palette and geometry tokens for Keyloo views, automatically
/// adapting to Light, Dark, and macOS Increased Contrast appearances via
/// `NSColor(name:dynamicProvider:)`.
public enum KeylooTheme {
    // MARK: - Geometry Tokens

    /// Canonical corner radii across Keyloo surfaces (4 tiers).
    public enum CornerRadius {
        /// Compact badges, shortcut keycaps, and inline pills (5pt).
        public static let pill: CGFloat = 5
        /// Form controls, input containers, interactive chips, and row highlights (7pt).
        public static let control: CGFloat = 7
        /// Action cards, empty-state tiles, and grouped containers (10pt).
        public static let card: CGFloat = 10
        /// Floating material panels such as HUD, Quick Launcher, and palettes (14pt).
        public static let floatingPanel: CGFloat = 14
    }

    /// Canonical border stroke widths across Keyloo surfaces (2 tiers).
    public enum BorderWidth {
        /// Subtle hairline border for cards, pills, inputs, and floating panels (1pt).
        public static let hairline: CGFloat = 1
        /// Emphasized border for active, recording, highlighted, or error states (1.5pt).
        public static let active: CGFloat = 1.5
    }

    // MARK: - Dynamic Color Tokens

    public static let accentFill = dynamicColor(for: KeylooColorPalette.accentFill)
    public static let accentText = dynamicColor(for: KeylooColorPalette.accentText)
    public static let accentSubtleFill = dynamicColor(for: KeylooColorPalette.accentSubtleFill)

    public static let recordFill = dynamicColor(for: KeylooColorPalette.recordFill)
    public static let recordText = dynamicColor(for: KeylooColorPalette.recordText)
    public static let destructiveSubtleFill = dynamicColor(for: KeylooColorPalette.destructiveSubtleFill)

    public static let warningText = dynamicColor(for: KeylooColorPalette.warningText)
    public static let warningSubtleFill = dynamicColor(for: KeylooColorPalette.warningSubtleFill)

    public static let successText = dynamicColor(for: KeylooColorPalette.successText)
    public static let successSubtleFill = dynamicColor(for: KeylooColorPalette.successSubtleFill)

    public static let onAccentText = dynamicColor(for: KeylooColorPalette.onAccentText)
    public static let selectedRowSubtitle = dynamicColor(for: KeylooColorPalette.selectedRowSubtitle)
    public static let selectedRowPillFill = dynamicColor(for: KeylooColorPalette.selectedRowPillFill)

    public static let controlBorder = dynamicColor(for: KeylooColorPalette.controlBorder)
    public static let recordIcon = dynamicColor(for: KeylooColorPalette.recordIcon)
    public static let statusSuccess = dynamicColor(for: KeylooColorPalette.statusSuccess)
    public static let statusWarning = dynamicColor(for: KeylooColorPalette.statusWarning)
    public static let selectedAccent = dynamicColor(for: KeylooColorPalette.selectedAccent)

    public static func dynamicNSColor(for token: DynamicSRGBColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let variant = appearanceVariant(for: appearance)
            let srgb = token.resolved(for: variant)
            return NSColor(
                srgbRed: srgb.red,
                green: srgb.green,
                blue: srgb.blue,
                alpha: srgb.alpha
            )
        }
    }

    private static func dynamicColor(for token: DynamicSRGBColor) -> Color {
        Color(nsColor: dynamicNSColor(for: token))
    }

    private static func appearanceVariant(for appearance: NSAppearance) -> KeylooAppearanceVariant {
        let match = appearance.bestMatch(from: [
            .aqua,
            .darkAqua,
            .accessibilityHighContrastAqua,
            .accessibilityHighContrastDarkAqua
        ])
        switch match {
        case .darkAqua:
            return .dark
        case .accessibilityHighContrastAqua:
            return .lightHighContrast
        case .accessibilityHighContrastDarkAqua:
            return .darkHighContrast
        default:
            return .light
        }
    }
}
