import AppKit
import KeylooCore
import SwiftUI

/// Dynamic color palette, geometry, and semantic typography tokens for Keyloo views,
/// automatically adapting to Light, Dark, macOS Increased Contrast appearances,
/// and system Dynamic Type settings.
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

    /// Canonical keyboard focus ring stroke widths.
    public enum FocusRingWidth {
        /// Standard keyboard focus ring stroke width (2pt).
        public static let standard: CGFloat = 2
        /// Emphasized keyboard focus ring stroke width for Increased Contrast (2.5pt).
        public static let increasedContrast: CGFloat = 2.5
    }

    /// Typed corner radius token for shared controls, surfaces, and focus rings.
    public enum CornerRadiusToken: CaseIterable, Equatable, Hashable, Sendable {
        /// Compact badges, shortcut keycaps, and inline pills (5pt).
        case pill
        /// Form controls, input containers, interactive chips, and row highlights (7pt).
        case control
        /// Action cards, empty-state tiles, and grouped containers (10pt).
        case card
        /// Floating material panels such as HUD, Quick Launcher, and palettes (14pt).
        case floatingPanel
        /// Continuous capsule or circular corners for round icon triggers (e.g. clear buttons).
        case capsule

        /// Canonical point radius for finite rectangular surfaces, or `nil` for `.capsule`.
        public var points: CGFloat? {
            switch self {
            case .pill:
                return CornerRadius.pill
            case .control:
                return CornerRadius.control
            case .card:
                return CornerRadius.card
            case .floatingPanel:
                return CornerRadius.floatingPanel
            case .capsule:
                return nil
            }
        }

        /// Continuous `InsettableShape` backed by this corner radius token.
        public var shape: KeylooCornerShape {
            KeylooCornerShape(self)
        }
    }

    /// Typed border stroke width token for shared controls and surfaces.
    public enum BorderWidthToken: CaseIterable, Equatable, Hashable, Sendable {
        /// Subtle hairline border for cards, pills, inputs, and floating panels (1pt).
        case hairline
        /// Emphasized border for active, recording, highlighted, or error states (1.5pt).
        case active

        /// Canonical point width for this border token.
        public var points: CGFloat {
            switch self {
            case .hairline:
                return BorderWidth.hairline
            case .active:
                return BorderWidth.active
            }
        }
    }

    /// Typed focus ring stroke width token for keyboard focus indicators.
    public enum FocusRingWidthToken: CaseIterable, Equatable, Hashable, Sendable {
        /// Standard keyboard focus ring width (2pt, expanding to 2.5pt in Increased Contrast).
        case standard
        /// Prominent keyboard focus ring width (2.5pt).
        case prominent

        /// Canonical point width for this focus ring token.
        public var points: CGFloat {
            switch self {
            case .standard:
                return FocusRingWidth.standard
            case .prominent:
                return FocusRingWidth.increasedContrast
            }
        }
    }

    // MARK: - Typography

    /// Semantic SwiftUI typography tokens backed by native macOS text styles.
    public typealias Typography = KeylooTypography

    /// Semantic typography role descriptors.
    public typealias TypographyRole = KeylooTypographyRole

    /// Resolves the dynamic SwiftUI `Font` for a semantic typography role.
    public static func font(for role: TypographyRole) -> Font {
        role.font
    }

    // MARK: - Colors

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

    public static let interactiveHoverFill = dynamicColor(for: KeylooColorPalette.interactiveHoverFill)
    public static let interactivePressedFill = dynamicColor(for: KeylooColorPalette.interactivePressedFill)
    public static let accentHoverFill = dynamicColor(for: KeylooColorPalette.accentHoverFill)
    public static let accentPressedFill = dynamicColor(for: KeylooColorPalette.accentPressedFill)

    public static let floatingPanelBorder = dynamicColor(for: KeylooColorPalette.floatingPanelBorder)
    public static let focusRing = dynamicColor(for: KeylooColorPalette.focusRing)
    public static let focusRingOnAccent = dynamicColor(for: KeylooColorPalette.focusRingOnAccent)

    public static let toastBackground = dynamicColor(for: KeylooColorPalette.toastBackground)
    public static let toastText = dynamicColor(for: KeylooColorPalette.toastText)
    public static let toastActionText = dynamicColor(for: KeylooColorPalette.toastActionText)
    public static let toastShadow = dynamicColor(for: KeylooColorPalette.toastShadow)

    public static let inactiveSelectedRowText = dynamicColor(for: KeylooColorPalette.inactiveSelectedRowText)
    public static let inactiveSelectedRowSubtitle = dynamicColor(for: KeylooColorPalette.inactiveSelectedRowSubtitle)
    public static let inactiveSelectedRowPillFill = dynamicColor(for: KeylooColorPalette.inactiveSelectedRowPillFill)

    public static let onAccentHoverOverlay = dynamicColor(for: KeylooColorPalette.onAccentHoverOverlay)
    public static let onAccentPressedOverlay = dynamicColor(for: KeylooColorPalette.onAccentPressedOverlay)
    public static let onAccentBadgeBorder = dynamicColor(for: KeylooColorPalette.onAccentBadgeBorder)

    public static let subtleSurfaceFill = dynamicColor(for: KeylooColorPalette.subtleSurfaceFill)
    public static let subtleSeparatorFill = dynamicColor(for: KeylooColorPalette.subtleSeparatorFill)
    public static let subtleSeparator = dynamicColor(for: KeylooColorPalette.subtleSeparator)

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

/// Continuous-corner `InsettableShape` backed by a typed `KeylooTheme.CornerRadiusToken`.
public struct KeylooCornerShape: InsettableShape, Equatable, Sendable {
    public let token: KeylooTheme.CornerRadiusToken
    private var insetAmount: CGFloat = 0

    public init(_ token: KeylooTheme.CornerRadiusToken) {
        self.token = token
    }

    public func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard insetRect.width > 0, insetRect.height > 0 else {
            return Path()
        }
        if let points = token.points {
            let adjustedRadius = max(0, points - insetAmount)
            return RoundedRectangle(cornerRadius: adjustedRadius, style: .continuous).path(in: insetRect)
        }
        return Capsule(style: .continuous).path(in: insetRect)
    }

    public func inset(by amount: CGFloat) -> KeylooCornerShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}
