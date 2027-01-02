import Foundation

/// Pure sRGB color value used to define Keyloo's verified semantic palette
/// and compute WCAG 2.2 relative luminance and contrast ratios in `KeylooCore`.
public struct SRGBColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    public init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    public func withAlpha(_ alpha: Double) -> SRGBColor {
        SRGBColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// Composites this color over an opaque background using standard source-over alpha blending.
    public func composited(over background: SRGBColor) -> SRGBColor {
        let a = alpha
        let invA = 1.0 - a
        return SRGBColor(
            red: red * a + background.red * invA,
            green: green * a + background.green * invA,
            blue: blue * a + background.blue * invA,
            alpha: 1.0
        )
    }

    /// Relative luminance per WCAG 2.2 (https://www.w3.org/TR/WCAG22/#dfn-relative-luminance).
    public var relativeLuminance: Double {
        let r = Self.linearize(red)
        let g = Self.linearize(green)
        let b = Self.linearize(blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Contrast ratio per WCAG 2.2 (https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio).
    /// Semi-transparent foreground colors are alpha-composited over `background` before computing luminance.
    public func contrastRatio(against background: SRGBColor) -> Double {
        let effectiveForeground = alpha < 1.0 ? composited(over: background) : self
        let l1 = effectiveForeground.relativeLuminance
        let l2 = background.relativeLuminance
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func linearize(_ channel: Double) -> Double {
        if channel <= 0.04045 {
            return channel / 12.92
        }
        return pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// Appearance variants supported by `KeylooTheme`.
public enum KeylooAppearanceVariant: String, CaseIterable, Sendable {
    case light
    case dark
    case lightHighContrast
    case darkHighContrast
}

/// Appearance-adaptive sRGB token definition.
public struct DynamicSRGBColor: Equatable, Hashable, Sendable {
    public let light: SRGBColor
    public let dark: SRGBColor
    public let lightHighContrast: SRGBColor
    public let darkHighContrast: SRGBColor

    public init(
        light: SRGBColor,
        dark: SRGBColor,
        lightHighContrast: SRGBColor,
        darkHighContrast: SRGBColor
    ) {
        self.light = light
        self.dark = dark
        self.lightHighContrast = lightHighContrast
        self.darkHighContrast = darkHighContrast
    }

    public init(standard: SRGBColor, highContrast: SRGBColor) {
        self.init(
            light: standard,
            dark: standard,
            lightHighContrast: highContrast,
            darkHighContrast: highContrast
        )
    }

    public init(constant: SRGBColor) {
        self.init(
            light: constant,
            dark: constant,
            lightHighContrast: constant,
            darkHighContrast: constant
        )
    }

    public func resolved(for variant: KeylooAppearanceVariant) -> SRGBColor {
        switch variant {
        case .light:
            return light
        case .dark:
            return dark
        case .lightHighContrast:
            return lightHighContrast
        case .darkHighContrast:
            return darkHighContrast
        }
    }
}

/// Verified semantic sRGB color palette for Keyloo.
/// All text-background pairs meet WCAG 2.2 AA (>= 4.5:1) in Light and Dark modes,
/// and Light Increased Contrast pairs meet WCAG 2.2 AAA (>= 7.0:1).
public enum KeylooColorPalette {
    // Reference surfaces used for contrast verification
    public static let lightSurface = SRGBColor(hex: 0xFFFFFF)
    public static let lightButtonSurface = SRGBColor(hex: 0xF6F6F6)
    public static let lightControlSurface = SRGBColor(hex: 0xF5F5F5)
    public static let lightWindowSurface = SRGBColor(hex: 0xECECEC)
    public static let lightInactiveSelectionSurface = SRGBColor(hex: 0xDCDCDC)
    public static let darkWindowSurface = SRGBColor(hex: 0x1E1E1E)
    public static let darkSidebarSurface = SRGBColor(hex: 0x262626)
    public static let darkSurface = SRGBColor(hex: 0x2A2A2A)
    public static let darkButtonSurface = SRGBColor(hex: 0x3C3C3C)
    public static let darkInactiveSelectionSurface = SRGBColor(hex: 0x464646)

    /// Primary filled accent surface (e.g. Run button, Quick Launcher selected row).
    /// - Standard: `#1D5EC9` (6.01:1 with `#FFFFFF`)
    /// - High Contrast: `#12408F` (9.74:1 with `#FFFFFF`)
    public static let accentFill = DynamicSRGBColor(
        standard: SRGBColor(hex: 0x1D5EC9),
        highContrast: SRGBColor(hex: 0x12408F)
    )

    /// Accent foreground text and icons on neutral or subtle tinted surfaces.
    public static let accentText = DynamicSRGBColor(
        light: SRGBColor(hex: 0x164DA8),
        dark: SRGBColor(hex: 0x78B2FF),
        lightHighContrast: SRGBColor(hex: 0x0F387D),
        darkHighContrast: SRGBColor(hex: 0x9CC9FF)
    )

    /// Subtle accent tint background for badges, banners, and date pills.
    public static let accentSubtleFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1D5EC9, alpha: 0.12),
        dark: SRGBColor(hex: 0x78B2FF, alpha: 0.16),
        lightHighContrast: SRGBColor(hex: 0x12408F, alpha: 0.12),
        darkHighContrast: SRGBColor(hex: 0x9CC9FF, alpha: 0.16)
    )

    /// Filled destructive/record action surface (e.g. Sidebar Record button).
    /// - Standard: `#B8242A` (6.32:1 with `#FFFFFF`)
    /// - High Contrast: `#8F151A` (9.17:1 with `#FFFFFF`)
    public static let recordFill = DynamicSRGBColor(
        standard: SRGBColor(hex: 0xB8242A),
        highContrast: SRGBColor(hex: 0x8F151A)
    )

    /// Destructive/record foreground text on neutral or subtle tinted surfaces.
    public static let recordText = DynamicSRGBColor(
        light: SRGBColor(hex: 0xB8242A),
        dark: SRGBColor(hex: 0xFF7A7A),
        lightHighContrast: SRGBColor(hex: 0x8F151A),
        darkHighContrast: SRGBColor(hex: 0xFF9E9E)
    )

    /// Subtle destructive tint background for badges and error banners.
    public static let destructiveSubtleFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0xB8242A, alpha: 0.12),
        dark: SRGBColor(hex: 0xB8242A, alpha: 0.16),
        lightHighContrast: SRGBColor(hex: 0x8F151A, alpha: 0.12),
        darkHighContrast: SRGBColor(hex: 0x8F151A, alpha: 0.16)
    )

    /// Warning foreground text and icons (conflict warnings, permission not granted).
    public static let warningText = DynamicSRGBColor(
        light: SRGBColor(hex: 0x9A4D00),
        dark: SRGBColor(hex: 0xFFB340),
        lightHighContrast: SRGBColor(hex: 0x6E3600),
        darkHighContrast: SRGBColor(hex: 0xFFD073)
    )

    /// Subtle warning tint background for badges and warning banners.
    public static let warningSubtleFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x9A4D00, alpha: 0.12),
        dark: SRGBColor(hex: 0xFFB340, alpha: 0.16),
        lightHighContrast: SRGBColor(hex: 0x6E3600, alpha: 0.12),
        darkHighContrast: SRGBColor(hex: 0xFFD073, alpha: 0.16)
    )

    /// Success foreground text and icons (compile success, permission granted).
    public static let successText = DynamicSRGBColor(
        light: SRGBColor(hex: 0x146C2E),
        dark: SRGBColor(hex: 0x5CE07E),
        lightHighContrast: SRGBColor(hex: 0x0C4D1E),
        darkHighContrast: SRGBColor(hex: 0x82F29E)
    )

    /// Subtle success tint background for status badges.
    public static let successSubtleFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x146C2E, alpha: 0.12),
        dark: SRGBColor(hex: 0x5CE07E, alpha: 0.16),
        lightHighContrast: SRGBColor(hex: 0x0C4D1E, alpha: 0.12),
        darkHighContrast: SRGBColor(hex: 0x82F29E, alpha: 0.16)
    )

    /// White foreground text rendered on filled accent or record surfaces.
    public static let onAccentText = DynamicSRGBColor(
        constant: SRGBColor(hex: 0xFFFFFF)
    )

    /// Subtitle text over `accentFill` (92% white -> 5.35:1 standard, 8.50:1 HC).
    public static let selectedRowSubtitle = DynamicSRGBColor(
        constant: SRGBColor(hex: 0xFFFFFF, alpha: 0.92)
    )

    /// Dark translucent pill fill over `accentFill` (22% black -> 8.46:1 with `#FFFFFF` text).
    public static let selectedRowPillFill = DynamicSRGBColor(
        constant: SRGBColor(hex: 0x000000, alpha: 0.22)
    )

    // MARK: - Non-Text Contrast Tokens (WCAG 2.2 SC 1.4.11 >= 3.0:1)

    /// Interactive control border stroke (TextEditor, plain search TextField, plain-styled buttons).
    /// - Light: `#767676` (4.54:1 on `#FFFFFF`, 4.17:1 on `#F5F5F5`, 3.84:1 on `#ECECEC`)
    /// - Dark: `#8E8E93` (5.11:1 on `#1E1E1E`, 4.64:1 on `#262626`)
    public static let controlBorder = DynamicSRGBColor(
        light: SRGBColor(hex: 0x767676),
        dark: SRGBColor(hex: 0x8E8E93),
        lightHighContrast: SRGBColor(hex: 0x595959),
        darkHighContrast: SRGBColor(hex: 0xAEAEB2)
    )

    /// Record and severe-status icon color.
    /// - Light: `#C92A2A` (5.05:1 on `#F6F6F6`, 5.46:1 on `#FFFFFF`)
    /// - Dark: `#FF6B6B` (3.98:1 on `#3C3C3C`, 6.01:1 on `#1E1E1E`)
    public static let recordIcon = DynamicSRGBColor(
        light: SRGBColor(hex: 0xC92A2A),
        dark: SRGBColor(hex: 0xFF6B6B),
        lightHighContrast: SRGBColor(hex: 0x8F151A),
        darkHighContrast: SRGBColor(hex: 0xFF9E9E)
    )

    /// Semantic success icon color (compile success, run succeeded, permission granted).
    /// - Light: `#157A2E` (5.45:1 on `#FFFFFF`, 4.61:1 on `#ECECEC`)
    /// - Dark: `#30D158` (8.25:1 on `#1E1E1E`, 7.49:1 on `#262626`)
    public static let statusSuccess = DynamicSRGBColor(
        light: SRGBColor(hex: 0x157A2E),
        dark: SRGBColor(hex: 0x30D158),
        lightHighContrast: SRGBColor(hex: 0x0C4D1E),
        darkHighContrast: SRGBColor(hex: 0x82F29E)
    )

    /// Semantic warning icon color (conflicts, aborted runs, invalid URLs, permission/persistence warnings).
    /// - Light: `#AD5300` (5.23:1 on `#FFFFFF`, 4.80:1 on `#F5F5F5`, >= 3.75:1 on 12% warning tint over `#ECECEC`)
    /// - Dark: `#FF9F0A` (8.11:1 on `#1E1E1E`, >= 5.18:1 on warning tint over `#262626`)
    public static let statusWarning = DynamicSRGBColor(
        light: SRGBColor(hex: 0xAD5300),
        dark: SRGBColor(hex: 0xFF9F0A),
        lightHighContrast: SRGBColor(hex: 0x6E3600),
        darkHighContrast: SRGBColor(hex: 0xFFD073)
    )

    /// Semantic accent icon color on neutral or subtle accent-tinted surfaces.
    /// - Light: `#1B5FC1` (>= 4.12:1 on 16% `accentFill` tint over `#ECECEC`)
    /// - Dark: `#64A8FF` (>= 4.54:1 on 16% accent tint over `#262626`)
    public static let selectedAccent = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1B5FC1),
        dark: SRGBColor(hex: 0x64A8FF),
        lightHighContrast: SRGBColor(hex: 0x0F387D),
        darkHighContrast: SRGBColor(hex: 0x9CC9FF)
    )

    // MARK: - Interactive Hover and Pressed Tokens

    /// Subtle neutral hover overlay for interactive controls (pills, icons, rows, chips).
    public static let interactiveHoverFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x000000, alpha: 0.06),
        dark: SRGBColor(hex: 0xFFFFFF, alpha: 0.09),
        lightHighContrast: SRGBColor(hex: 0x000000, alpha: 0.10),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.15)
    )

    /// Subtle neutral pressed overlay for interactive controls.
    public static let interactivePressedFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x000000, alpha: 0.12),
        dark: SRGBColor(hex: 0xFFFFFF, alpha: 0.16),
        lightHighContrast: SRGBColor(hex: 0x000000, alpha: 0.18),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.22)
    )

    /// Subtle accent hover fill for accent-tinted pills and selected popover rows.
    /// Preserves WCAG 2.2 AA contrast with `accentText` across Light, Dark, and High Contrast modes.
    public static let accentHoverFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1D5EC9, alpha: 0.18),
        dark: SRGBColor(hex: 0x1D5EC9, alpha: 0.26),
        lightHighContrast: SRGBColor(hex: 0x12408F, alpha: 0.18),
        darkHighContrast: SRGBColor(hex: 0x1D5EC9, alpha: 0.30)
    )

    /// Subtle accent pressed fill for accent-tinted pills and selected popover rows.
    /// Preserves WCAG 2.2 AA contrast with `accentText` across Light, Dark, and High Contrast modes.
    public static let accentPressedFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1D5EC9, alpha: 0.25),
        dark: SRGBColor(hex: 0x1D5EC9, alpha: 0.36),
        lightHighContrast: SRGBColor(hex: 0x12408F, alpha: 0.24),
        darkHighContrast: SRGBColor(hex: 0x1D5EC9, alpha: 0.40)
    )

    /// Adaptive outer border for floating HUD, Quick Launcher, Conflict Palette, and Repeat panels.
    /// - Light: `#6E6E73` (5.07:1 on `#FFFFFF`, 4.29:1 on `#ECECEC`)
    /// - Dark: `#8E8E93` (5.11:1 on `#1E1E1E`, 4.40:1 on `#2A2A2A`)
    public static let floatingPanelBorder = DynamicSRGBColor(
        light: SRGBColor(hex: 0x6E6E73),
        dark: SRGBColor(hex: 0x8E8E93),
        lightHighContrast: SRGBColor(hex: 0x48484A),
        darkHighContrast: SRGBColor(hex: 0xAEAEB2)
    )

    /// Keyboard focus ring stroke on neutral light and dark surfaces.
    /// - Light: `#1D5EC9` (6.01:1 on `#FFFFFF`, 5.08:1 on `#ECECEC`)
    /// - Dark: `#64A8FF` (6.82:1 on `#1E1E1E`, 5.87:1 on `#2A2A2A`)
    public static let focusRing = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1D5EC9),
        dark: SRGBColor(hex: 0x64A8FF),
        lightHighContrast: SRGBColor(hex: 0x12408F),
        darkHighContrast: SRGBColor(hex: 0x9CC9FF)
    )

    /// Keyboard focus ring stroke rendered on filled accent rows (e.g. Quick Launcher selected row).
    /// - Standard: `#FFFFFF` (6.01:1 on `#1D5EC9`)
    /// - High Contrast: `#FFFFFF` (9.74:1 on `#12408F`)
    public static let focusRingOnAccent = DynamicSRGBColor(
        constant: SRGBColor(hex: 0xFFFFFF)
    )

    // MARK: - Toast & Inactive Sidebar Selection Tokens

    /// Translucent dark capsule background for `ToastOverlayView`.
    public static let toastBackground = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1C1C1E, alpha: 0.90),
        dark: SRGBColor(hex: 0x141416, alpha: 0.94),
        lightHighContrast: SRGBColor(hex: 0x121214, alpha: 0.96),
        darkHighContrast: SRGBColor(hex: 0x0A0A0C, alpha: 0.98)
    )

    /// Primary message foreground color on `toastBackground` (>= 13.0:1 standard, >= 17.2:1 HC).
    public static let toastText = DynamicSRGBColor(
        constant: SRGBColor(hex: 0xFFFFFF)
    )

    /// Action button foreground color on `toastBackground` (>= 7.5:1 standard, >= 11.9:1 HC).
    public static let toastActionText = DynamicSRGBColor(
        light: SRGBColor(hex: 0x9CC9FF),
        dark: SRGBColor(hex: 0x9CC9FF),
        lightHighContrast: SRGBColor(hex: 0xB8DAFF),
        darkHighContrast: SRGBColor(hex: 0xC2DEFF)
    )

    /// Drop shadow color for floating toast pills.
    public static let toastShadow = DynamicSRGBColor(
        light: SRGBColor(hex: 0x000000, alpha: 0.22),
        dark: SRGBColor(hex: 0x000000, alpha: 0.34),
        lightHighContrast: SRGBColor(hex: 0x000000, alpha: 0.28),
        darkHighContrast: SRGBColor(hex: 0x000000, alpha: 0.42)
    )

    /// Primary title and shortcut text on an inactive selected sidebar row.
    /// - Light: `#1C1C1E` (12.41:1 on `#DCDCDC`)
    /// - Dark: `#F2F2F7` (8.46:1 on `#464646`)
    public static let inactiveSelectedRowText = DynamicSRGBColor(
        light: SRGBColor(hex: 0x1C1C1E),
        dark: SRGBColor(hex: 0xF2F2F7),
        lightHighContrast: SRGBColor(hex: 0x000000),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF)
    )

    /// Secondary metadata text on an inactive selected sidebar row.
    /// - Light: `#48484A` (6.65:1 on `#DCDCDC`, 10.16:1 HC)
    /// - Dark: `#C7C7CC` (5.60:1 on `#464646`, 7.52:1 HC)
    public static let inactiveSelectedRowSubtitle = DynamicSRGBColor(
        light: SRGBColor(hex: 0x48484A),
        dark: SRGBColor(hex: 0xC7C7CC),
        lightHighContrast: SRGBColor(hex: 0x2C2C2E),
        darkHighContrast: SRGBColor(hex: 0xE5E5EA)
    )

    /// Pill fill behind shortcut badges and icon tiles on an inactive selected sidebar row.
    public static let inactiveSelectedRowPillFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0xFFFFFF, alpha: 0.72),
        dark: SRGBColor(hex: 0x000000, alpha: 0.32),
        lightHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.92),
        darkHighContrast: SRGBColor(hex: 0x000000, alpha: 0.50)
    )

    // MARK: - On-Accent Interactive & Badge Tokens

    /// Subtle highlight overlay when hovering a selected `.filled` accent row.
    /// Preserves WCAG 2.2 AA (>= 4.5:1) in standard mode and AAA (>= 7.0:1) in High Contrast
    /// for both `onAccentText` and `selectedRowSubtitle` over `accentFill`.
    public static let onAccentHoverOverlay = DynamicSRGBColor(
        standard: SRGBColor(hex: 0xFFFFFF, alpha: 0.08),
        highContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.07)
    )

    /// Subtle darkening overlay when pressing a selected `.filled` accent row.
    /// Deepens contrast for `onAccentText` and `selectedRowSubtitle` over `accentFill`.
    public static let onAccentPressedOverlay = DynamicSRGBColor(
        standard: SRGBColor(hex: 0x000000, alpha: 0.16),
        highContrast: SRGBColor(hex: 0x000000, alpha: 0.22)
    )

    /// Unified adaptive border stroke for keycap and status badges rendered on `accentFill` surfaces.
    /// - Standard: 32% white over `accentFill` / `selectedRowPillFill`
    /// - High Contrast: 85% white (7.51:1 on `accentFill` HC, 9.31:1 on `selectedRowPillFill` HC)
    public static let onAccentBadgeBorder = DynamicSRGBColor(
        standard: SRGBColor(hex: 0xFFFFFF, alpha: 0.32),
        highContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.85)
    )

    // MARK: - Subtle Neutral Chrome & Separator Tokens

    /// Subtle neutral surface fill for header/footer chrome bars in windows and floating panels.
    public static let subtleSurfaceFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0xFFFFFF, alpha: 0.50),
        dark: SRGBColor(hex: 0xFFFFFF, alpha: 0.04),
        lightHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.65),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.06)
    )

    /// Subtle neutral pill/capsule fill for inline step indices and app scope badges.
    public static let subtleSeparatorFill = DynamicSRGBColor(
        light: SRGBColor(hex: 0x000000, alpha: 0.07),
        dark: SRGBColor(hex: 0xFFFFFF, alpha: 0.10),
        lightHighContrast: SRGBColor(hex: 0x000000, alpha: 0.11),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.14)
    )

    /// Subtle neutral hairline stroke for standard-contrast card borders.
    public static let subtleSeparator = DynamicSRGBColor(
        light: SRGBColor(hex: 0x000000, alpha: 0.12),
        dark: SRGBColor(hex: 0xFFFFFF, alpha: 0.14),
        lightHighContrast: SRGBColor(hex: 0x000000, alpha: 0.20),
        darkHighContrast: SRGBColor(hex: 0xFFFFFF, alpha: 0.24)
    )
}
