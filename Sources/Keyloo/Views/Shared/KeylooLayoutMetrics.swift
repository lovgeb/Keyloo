import AppKit
import SwiftUI

/// Shared `@ScaledMetric`-backed layout dimensions so icons, badges, compact
/// form fields, and spacing grow proportionally alongside Dynamic Type.
public struct KeylooScaledMetrics: DynamicProperty {
    // MARK: - Icons & Badges

    @ScaledMetric(relativeTo: .body) public var stepBadgeSize: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) public var appIconInline: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) public var appIconSmall: CGFloat = 14
    @ScaledMetric(relativeTo: .body) public var appIconMedium: CGFloat = 18
    @ScaledMetric(relativeTo: .body) public var appIconSidebar: CGFloat = 22
    @ScaledMetric(relativeTo: .body) public var appIconRow: CGFloat = 24
    @ScaledMetric(relativeTo: .body) public var recordingDotSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) public var smallDotSize: CGFloat = 6
    @ScaledMetric(relativeTo: .body) public var menuButtonMinWidth: CGFloat = 28

    // MARK: - Compact Field & Control Widths

    @ScaledMetric(relativeTo: .body) public var trailingValueWidth: CGFloat = 48
    @ScaledMetric(relativeTo: .body) public var numericFieldWidth: CGFloat = 72
    @ScaledMetric(relativeTo: .body) public var compactPickerWidth: CGFloat = 66
    @ScaledMetric(relativeTo: .body) public var mediumPickerWidth: CGFloat = 132
    @ScaledMetric(relativeTo: .body) public var wideControlMaxWidth: CGFloat = 260
    @ScaledMetric(relativeTo: .body) public var macroPickerMaxWidth: CGFloat = 280
    @ScaledMetric(relativeTo: .body) public var browserPickerMaxWidth: CGFloat = 220

    // MARK: - Adaptive Grids & Editors

    @ScaledMetric(relativeTo: .caption) public var tokenGridMinimum: CGFloat = 84
    @ScaledMetric(relativeTo: .footnote) public var presetGridMinimum: CGFloat = 128
    @ScaledMetric(relativeTo: .body) public var textEditorMinHeight: CGFloat = 58
    @ScaledMetric(relativeTo: .body) public var textEditorMaxHeight: CGFloat = 140
    @ScaledMetric(relativeTo: .body) public var scriptEditorMinHeight: CGFloat = 76
    @ScaledMetric(relativeTo: .body) public var scriptEditorMaxHeight: CGFloat = 180

    // MARK: - Spacing

    @ScaledMetric(relativeTo: .body) public var compactSpacing: CGFloat = 6
    @ScaledMetric(relativeTo: .body) public var controlSpacing: CGFloat = 8
    @ScaledMetric(relativeTo: .body) public var sectionSpacing: CGFloat = 12

    public init() {}
}

/// Responsive min, ideal, and max container bounds for Keyloo windows, sheets,
/// popovers, and floating panels.
public enum KeylooLayoutBounds {
    // MARK: - Preferences Window
    public static let preferencesMinSize = NSSize(width: 560, height: 420)
    public static let preferencesIdealSize = NSSize(width: 560, height: 420)
    public static let preferencesAutosaveName = "KeylooPreferencesWindowFrame"

    // MARK: - Quick Launcher Panel
    public static let quickLauncherMinSize = NSSize(width: 540, height: 360)
    public static let quickLauncherIdealSize = NSSize(width: 580, height: 380)
    public static let quickLauncherMaxSize = NSSize(width: 780, height: 640)

    // MARK: - Conflict Palette Panel
    public static let conflictPaletteMinWidth: CGFloat = 340
    public static let conflictPaletteIdealWidth: CGFloat = 380
    public static let conflictPaletteMaxWidth: CGFloat = 480
    public static let conflictPaletteMaxListHeight: CGFloat = 320

    // MARK: - Floating HUD Panel
    public static let hudMinWidth: CGFloat = 320
    public static let hudIdealWidth: CGFloat = 360
    public static let hudMaxWidth: CGFloat = 520
    public static let hudMinHeight: CGFloat = 84
    public static let hudMaxHeightFraction: CGFloat = 0.45
    public static let hudFallbackMaxHeight: CGFloat = 405

    public static func hudMaxHeight(for visibleHeight: CGFloat) -> CGFloat {
        guard visibleHeight > 0 else { return hudFallbackMaxHeight }
        let proportionalHeight = floor(visibleHeight * hudMaxHeightFraction)
        return min(visibleHeight, max(hudMinHeight, proportionalHeight))
    }

    // MARK: - Repeat Macro Sheet
    public static let repeatSheetMinWidth: CGFloat = 320
    public static let repeatSheetIdealWidth: CGFloat = 360
    public static let repeatSheetMaxWidth: CGFloat = 480

    // MARK: - Import Confirmation Sheet
    public static let importSheetMinWidth: CGFloat = 480
    public static let importSheetIdealWidth: CGFloat = 540
    public static let importSheetMaxWidth: CGFloat = 680
    public static let importSheetListMinHeight: CGFloat = 160
    public static let importSheetListMaxHeight: CGFloat = 380

    // MARK: - Popovers
    public static let datePopoverMinWidth: CGFloat = 340
    public static let datePopoverIdealWidth: CGFloat = 380
    public static let datePopoverMaxWidth: CGFloat = 480
    public static let datePopoverMinHeight: CGFloat = 280
    public static let datePopoverIdealHeight: CGFloat = 360
    public static let datePopoverMaxHeight: CGFloat = 540

    public static let scopePopoverMinWidth: CGFloat = 260
    public static let scopePopoverIdealWidth: CGFloat = 300
    public static let scopePopoverMaxWidth: CGFloat = 400
    public static let scopePopoverListMinHeight: CGFloat = 120
    public static let scopePopoverListMaxHeight: CGFloat = 280

    public static let runHistoryPopoverMinWidth: CGFloat = 280
    public static let runHistoryPopoverIdealWidth: CGFloat = 320
    public static let runHistoryPopoverMaxWidth: CGFloat = 420
    public static let runHistoryPopoverListMinHeight: CGFloat = 120
    public static let runHistoryPopoverListMaxHeight: CGFloat = 320

    // MARK: - Toast Overlay
    public static let toastMaxWidth: CGFloat = 460
    public static let toastDefaultBottomMargin: CGFloat = 16
    public static let toastFooterGap: CGFloat = 12

    public static func toastBottomPadding(footerHeight: CGFloat) -> CGFloat {
        guard footerHeight > 0 else { return toastDefaultBottomMargin }
        return footerHeight + toastFooterGap
    }
}
