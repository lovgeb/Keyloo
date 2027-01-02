import SwiftUI

/// Visual tone for interactive pill controls.
public enum InteractiveControlTone: Sendable {
    case neutral
    case accent
}

/// Visual prominence for selectable interactive rows in popovers and floating panels.
public enum InteractiveRowProminence: Sendable {
    /// Transparent when idle, subtle accent tint when selected.
    case standard
    /// Soft accent tint when idle, stronger accent tint when selected.
    case tinted
    /// Transparent when idle, filled `KeylooTheme.accentFill` when selected.
    case filled
}

enum InteractiveMotion {
    static func transition(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }

    static func pressedScale(_ isPressed: Bool, reduceMotion: Bool) -> CGFloat {
        guard isPressed && !reduceMotion else {
            return 1.0
        }
        return 0.985
    }
}

struct InteractiveButtonInteractionState: Equatable, Sendable {
    let isFocused: Bool
    let activeHover: Bool
    let activePress: Bool
    let reduceMotion: Bool

    init(
        isEnabled: Bool,
        isHovered: Bool,
        isPressed: Bool,
        isFocusedOverride: Bool?,
        environmentIsFocused: Bool,
        reduceMotion: Bool
    ) {
        self.isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        self.activeHover = isEnabled && isHovered
        self.activePress = isEnabled && isPressed
        self.reduceMotion = reduceMotion
    }
}

enum InteractiveButtonVisuals {
    static let pillPressedBorderOpacity = 0.55
    static let pillHoverBorderOpacity = 0.35
    static let chipPressedBorderOpacity = 0.6
    static let chipHoverBorderOpacity = 0.4

    static func standardBackgroundFill(
        isSelected: Bool,
        isHovered: Bool,
        isPressed: Bool
    ) -> Color {
        if isSelected {
            if isPressed {
                return KeylooTheme.accentPressedFill
            }
            return isHovered ? KeylooTheme.accentHoverFill : KeylooTheme.accentSubtleFill
        }
        if isPressed {
            return KeylooTheme.interactivePressedFill
        }
        return isHovered ? KeylooTheme.interactiveHoverFill : .clear
    }

    static func rowBackgroundFill(
        prominence: InteractiveRowProminence,
        isSelected: Bool,
        isHovered: Bool,
        isPressed: Bool
    ) -> Color {
        switch prominence {
        case .standard:
            return standardBackgroundFill(
                isSelected: isSelected,
                isHovered: isHovered,
                isPressed: isPressed
            )
        case .tinted:
            if isPressed {
                return KeylooTheme.accentPressedFill
            }
            if isSelected {
                return isHovered ? KeylooTheme.accentHoverFill : KeylooTheme.accentSubtleFill
            }
            return isHovered ? KeylooTheme.accentHoverFill : KeylooTheme.accentSubtleFill.opacity(0.6)
        case .filled:
            if isSelected {
                return KeylooTheme.accentFill
            }
            return standardBackgroundFill(
                isSelected: false,
                isHovered: isHovered,
                isPressed: isPressed
            )
        }
    }

    static func rowSelectedFilledOverlay(
        prominence: InteractiveRowProminence,
        isSelected: Bool,
        isHovered: Bool,
        isPressed: Bool
    ) -> Color {
        guard prominence == .filled && isSelected else {
            return .clear
        }
        if isPressed {
            return Color.black.opacity(0.16)
        }
        return isHovered ? Color.white.opacity(0.08) : .clear
    }

    static func rowFocusRingColor(
        prominence: InteractiveRowProminence,
        isSelected: Bool
    ) -> Color {
        prominence == .filled && isSelected ? KeylooTheme.onAccentText : KeylooTheme.focusRing
    }

    static func borderedOverlayFill(
        tone: InteractiveControlTone,
        isHighlighted: Bool,
        isHovered: Bool,
        isPressed: Bool
    ) -> Color {
        let usesAccent = tone == .accent || isHighlighted
        if isPressed {
            return usesAccent ? KeylooTheme.accentPressedFill : KeylooTheme.interactivePressedFill
        }
        if isHovered {
            return usesAccent ? KeylooTheme.accentHoverFill : KeylooTheme.interactiveHoverFill
        }
        return .clear
    }

    static func hoverBorderColor(
        isHovered: Bool,
        isPressed: Bool,
        pressedOpacity: Double,
        hoverOpacity: Double
    ) -> Color {
        guard isHovered || isPressed else {
            return .clear
        }
        return KeylooTheme.selectedAccent.opacity(isPressed ? pressedOpacity : hoverOpacity)
    }
}

private struct InteractiveButtonStateContainer<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let isPressed: Bool
    let cornerRadius: CGFloat
    let isFocusedOverride: Bool?
    let focusRingPadding: CGFloat
    let focusRingColor: Color
    let content: (InteractiveButtonInteractionState) -> Content

    init(
        isPressed: Bool,
        cornerRadius: CGFloat,
        isFocusedOverride: Bool?,
        focusRingPadding: CGFloat = 0,
        focusRingColor: Color = KeylooTheme.focusRing,
        @ViewBuilder content: @escaping (InteractiveButtonInteractionState) -> Content
    ) {
        self.isPressed = isPressed
        self.cornerRadius = cornerRadius
        self.isFocusedOverride = isFocusedOverride
        self.focusRingPadding = focusRingPadding
        self.focusRingColor = focusRingColor
        self.content = content
    }

    var body: some View {
        let state = InteractiveButtonInteractionState(
            isEnabled: isEnabled,
            isHovered: isHovered,
            isPressed: isPressed,
            isFocusedOverride: isFocusedOverride,
            environmentIsFocused: environmentIsFocused,
            reduceMotion: reduceMotion
        )

        content(state)
            .accessibleFocusRing(
                isFocused: state.isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2,
                padding: focusRingPadding,
                color: focusRingColor
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: state.activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: state.activePress)
    }
}

private struct InteractiveBorderedSurfaceButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let tone: InteractiveControlTone
    let isHighlighted: Bool
    let minWidth: CGFloat?
    let minHeight: CGFloat
    let isFocusedOverride: Bool?
    let pressedBorderOpacity: Double
    let hoverBorderOpacity: Double

    var body: some View {
        InteractiveButtonStateContainer(
            isPressed: configuration.isPressed,
            cornerRadius: cornerRadius,
            isFocusedOverride: isFocusedOverride
        ) { state in
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let fillOverlay = InteractiveButtonVisuals.borderedOverlayFill(
                tone: tone,
                isHighlighted: isHighlighted,
                isHovered: state.activeHover,
                isPressed: state.activePress
            )
            let borderColor = InteractiveButtonVisuals.hoverBorderColor(
                isHovered: state.activeHover,
                isPressed: state.activePress,
                pressedOpacity: pressedBorderOpacity,
                hoverOpacity: hoverBorderOpacity
            )
            let scale = InteractiveMotion.pressedScale(
                state.activePress,
                reduceMotion: state.reduceMotion
            )

            configuration.label
                .frame(minWidth: minWidth, minHeight: minHeight)
                .overlay(shape.fill(fillOverlay).allowsHitTesting(false))
                .overlay(shape.strokeBorder(borderColor, lineWidth: 1).allowsHitTesting(false))
                .contentShape(shape)
                .scaleEffect(scale)
        }
    }
}

// MARK: - Pill Button Style

/// Shared interactive button style for pill triggers (scope picker, date format pill,
/// app picker, hotkey recorder, and modifier toggles).
/// Enforces at least a 24×24 pt hit target (WCAG 2.2 SC 2.5.8).
public struct InteractivePillButtonStyle: ButtonStyle {
    public static let defaultMinWidth: CGFloat = 24
    public static let defaultMinHeight: CGFloat = 24

    private let cornerRadius: CGFloat
    private let tone: InteractiveControlTone
    private let isHighlighted: Bool
    let minWidth: CGFloat
    let minHeight: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        cornerRadius: CGFloat = 7,
        tone: InteractiveControlTone = .neutral,
        isHighlighted: Bool = false,
        minWidth: CGFloat = InteractivePillButtonStyle.defaultMinWidth,
        minHeight: CGFloat = InteractivePillButtonStyle.defaultMinHeight,
        isFocused: Bool? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.tone = tone
        self.isHighlighted = isHighlighted
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveBorderedSurfaceButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            tone: tone,
            isHighlighted: isHighlighted,
            minWidth: minWidth,
            minHeight: minHeight,
            isFocusedOverride: isFocusedOverride,
            pressedBorderOpacity: InteractiveButtonVisuals.pillPressedBorderOpacity,
            hoverBorderOpacity: InteractiveButtonVisuals.pillHoverBorderOpacity
        )
    }
}

// MARK: - Subtle Trigger Button Style

/// Shared interactive button style for subtle text triggers, segmented options,
/// keycap close triggers, and inline action links.
public struct InteractiveSubtleButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat
    private let isSelected: Bool
    private let minWidth: CGFloat?
    private let minHeight: CGFloat
    private let isFocusedOverride: Bool?
    private let focusRingColor: Color

    public init(
        cornerRadius: CGFloat = 6,
        isSelected: Bool = false,
        minWidth: CGFloat? = nil,
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil,
        focusRingColor: Color = KeylooTheme.focusRing
    ) {
        self.cornerRadius = cornerRadius
        self.isSelected = isSelected
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.isFocusedOverride = isFocused
        self.focusRingColor = focusRingColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveButtonStateContainer(
            isPressed: configuration.isPressed,
            cornerRadius: cornerRadius,
            isFocusedOverride: isFocusedOverride,
            focusRingColor: focusRingColor
        ) { state in
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let bgFill = InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: isSelected,
                isHovered: state.activeHover,
                isPressed: state.activePress
            )
            let pressOverlay: Color = state.activePress ? KeylooTheme.interactivePressedFill : .clear

            configuration.label
                .frame(minWidth: minWidth, minHeight: minHeight)
                .background(shape.fill(bgFill))
                .overlay(shape.fill(pressOverlay).allowsHitTesting(false))
                .contentShape(Rectangle())
                .opacity(state.activePress ? 0.85 : 1.0)
        }
    }
}

// MARK: - Icon Button Style

/// Shared interactive button style for compact icon buttons (search clear, hotkey clear).
/// Enforces at least a 24×24 pt rectangular hit target (WCAG 2.2 SC 2.5.8).
public struct InteractiveIconButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat
    private let minWidth: CGFloat
    private let minHeight: CGFloat
    private let ringPadding: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        cornerRadius: CGFloat = 6,
        minWidth: CGFloat = 24,
        minHeight: CGFloat = 24,
        ringPadding: CGFloat = 0,
        isFocused: Bool? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.ringPadding = ringPadding
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveButtonStateContainer(
            isPressed: configuration.isPressed,
            cornerRadius: cornerRadius,
            isFocusedOverride: isFocusedOverride,
            focusRingPadding: ringPadding
        ) { state in
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let bgFill = InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: false,
                isHovered: state.activeHover,
                isPressed: state.activePress
            )

            configuration.label
                .frame(minWidth: minWidth, minHeight: minHeight)
                .background(shape.fill(bgFill))
                .contentShape(Rectangle())
                .opacity(state.activePress ? 0.78 : 1.0)
        }
    }
}

// MARK: - Removable Chip Button Style

/// Shared interactive button style for removable token chips (e.g. date format tokens).
public struct InteractiveChipButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat
    private let minHeight: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        cornerRadius: CGFloat = 5,
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.minHeight = minHeight
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveBorderedSurfaceButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            tone: .neutral,
            isHighlighted: false,
            minWidth: nil,
            minHeight: minHeight,
            isFocusedOverride: isFocusedOverride,
            pressedBorderOpacity: InteractiveButtonVisuals.chipPressedBorderOpacity,
            hoverBorderOpacity: InteractiveButtonVisuals.chipHoverBorderOpacity
        )
    }
}

// MARK: - Selectable Row Button Style

/// Shared interactive button style for selectable rows in popovers and floating panels.
/// Guarantees a full rectangular hit target at least 24 pt tall (WCAG 2.2 SC 2.5.8),
/// hover/pressed highlights, and high-contrast focus rings.
public struct InteractiveRowButtonStyle: ButtonStyle {
    public static let defaultMinHeight: CGFloat = 24

    private let isSelected: Bool
    private let cornerRadius: CGFloat
    private let prominence: InteractiveRowProminence
    let minHeight: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        isSelected: Bool = false,
        cornerRadius: CGFloat = 6,
        prominence: InteractiveRowProminence = .standard,
        minHeight: CGFloat = InteractiveRowButtonStyle.defaultMinHeight,
        isFocused: Bool? = nil
    ) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
        self.prominence = prominence
        self.minHeight = minHeight
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveButtonStateContainer(
            isPressed: configuration.isPressed,
            cornerRadius: cornerRadius,
            isFocusedOverride: isFocusedOverride,
            focusRingColor: InteractiveButtonVisuals.rowFocusRingColor(
                prominence: prominence,
                isSelected: isSelected
            )
        ) { state in
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let bgFill = InteractiveButtonVisuals.rowBackgroundFill(
                prominence: prominence,
                isSelected: isSelected,
                isHovered: state.activeHover,
                isPressed: state.activePress
            )
            let filledOverlay = InteractiveButtonVisuals.rowSelectedFilledOverlay(
                prominence: prominence,
                isSelected: isSelected,
                isHovered: state.activeHover,
                isPressed: state.activePress
            )

            configuration.label
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                .background(shape.fill(bgFill))
                .overlay(shape.fill(filledOverlay).allowsHitTesting(false))
                .contentShape(Rectangle())
        }
    }
}

// MARK: - ButtonStyle Convenience Accessors

extension ButtonStyle where Self == InteractivePillButtonStyle {
    public static var interactivePill: InteractivePillButtonStyle {
        InteractivePillButtonStyle()
    }

    public static func interactivePill(
        cornerRadius: CGFloat = 7,
        tone: InteractiveControlTone = .neutral,
        isHighlighted: Bool = false,
        minWidth: CGFloat = InteractivePillButtonStyle.defaultMinWidth,
        minHeight: CGFloat = InteractivePillButtonStyle.defaultMinHeight,
        isFocused: Bool? = nil
    ) -> InteractivePillButtonStyle {
        InteractivePillButtonStyle(
            cornerRadius: cornerRadius,
            tone: tone,
            isHighlighted: isHighlighted,
            minWidth: minWidth,
            minHeight: minHeight,
            isFocused: isFocused
        )
    }
}

extension ButtonStyle where Self == InteractiveSubtleButtonStyle {
    public static var interactiveSubtle: InteractiveSubtleButtonStyle {
        InteractiveSubtleButtonStyle()
    }

    public static func interactiveSubtle(
        cornerRadius: CGFloat = 6,
        isSelected: Bool = false,
        minWidth: CGFloat? = nil,
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil,
        focusRingColor: Color = KeylooTheme.focusRing
    ) -> InteractiveSubtleButtonStyle {
        InteractiveSubtleButtonStyle(
            cornerRadius: cornerRadius,
            isSelected: isSelected,
            minWidth: minWidth,
            minHeight: minHeight,
            isFocused: isFocused,
            focusRingColor: focusRingColor
        )
    }
}

extension ButtonStyle where Self == InteractiveIconButtonStyle {
    public static var interactiveIcon: InteractiveIconButtonStyle {
        InteractiveIconButtonStyle()
    }

    public static func interactiveIcon(
        cornerRadius: CGFloat = 6,
        minWidth: CGFloat = 24,
        minHeight: CGFloat = 24,
        ringPadding: CGFloat = 0,
        isFocused: Bool? = nil
    ) -> InteractiveIconButtonStyle {
        InteractiveIconButtonStyle(
            cornerRadius: cornerRadius,
            minWidth: minWidth,
            minHeight: minHeight,
            ringPadding: ringPadding,
            isFocused: isFocused
        )
    }
}

extension ButtonStyle where Self == InteractiveChipButtonStyle {
    public static var interactiveChip: InteractiveChipButtonStyle {
        InteractiveChipButtonStyle()
    }

    public static func interactiveChip(
        cornerRadius: CGFloat = 5,
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil
    ) -> InteractiveChipButtonStyle {
        InteractiveChipButtonStyle(
            cornerRadius: cornerRadius,
            minHeight: minHeight,
            isFocused: isFocused
        )
    }
}

extension ButtonStyle where Self == InteractiveRowButtonStyle {
    public static var interactiveRow: InteractiveRowButtonStyle {
        InteractiveRowButtonStyle()
    }

    public static func interactiveRow(
        isSelected: Bool = false,
        cornerRadius: CGFloat = 6,
        prominence: InteractiveRowProminence = .standard,
        minHeight: CGFloat = InteractiveRowButtonStyle.defaultMinHeight,
        isFocused: Bool? = nil
    ) -> InteractiveRowButtonStyle {
        InteractiveRowButtonStyle(
            isSelected: isSelected,
            cornerRadius: cornerRadius,
            prominence: prominence,
            minHeight: minHeight,
            isFocused: isFocused
        )
    }
}
