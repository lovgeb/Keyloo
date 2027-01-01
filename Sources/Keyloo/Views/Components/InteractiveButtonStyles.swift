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

private enum InteractiveMotion {
    static func transition(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }

    static func pressedScale(isPressed: Bool, isEnabled: Bool, reduceMotion: Bool) -> CGFloat {
        guard isPressed && isEnabled && !reduceMotion else {
            return 1.0
        }
        return 0.985
    }
}

// MARK: - Pill Button Style

/// Shared interactive button style for pill triggers (scope picker, date format pill,
/// app picker, hotkey recorder, and modifier toggles).
public struct InteractivePillButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat
    private let tone: InteractiveControlTone
    private let isHighlighted: Bool
    private let minHeight: CGFloat
    private let isFocusedOverride: Bool?

    public init(
        cornerRadius: CGFloat = 7,
        tone: InteractiveControlTone = .neutral,
        isHighlighted: Bool = false,
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.tone = tone
        self.isHighlighted = isHighlighted
        self.minHeight = minHeight
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractivePillButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            tone: tone,
            isHighlighted: isHighlighted,
            minHeight: minHeight,
            isFocusedOverride: isFocusedOverride
        )
    }
}

private struct InteractivePillButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let tone: InteractiveControlTone
    let isHighlighted: Bool
    let minHeight: CGFloat
    let isFocusedOverride: Bool?

    var body: some View {
        let isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        let activeHover = isEnabled && isHovered
        let activePress = isEnabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .frame(minHeight: minHeight)
            .overlay(
                shape
                    .fill(overlayFill(isHovered: activeHover, isPressed: activePress))
                    .allowsHitTesting(false)
            )
            .overlay(
                shape
                    .strokeBorder(
                        hoverBorderColor(isHovered: activeHover, isPressed: activePress),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(shape)
            .scaleEffect(
                InteractiveMotion.pressedScale(
                    isPressed: activePress,
                    isEnabled: isEnabled,
                    reduceMotion: reduceMotion
                )
            )
            .accessibleFocusRing(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activePress)
    }

    private func overlayFill(isHovered: Bool, isPressed: Bool) -> Color {
        if isPressed {
            switch tone {
            case .neutral:
                return isHighlighted ? KeylooTheme.accentPressedFill : KeylooTheme.interactivePressedFill
            case .accent:
                return KeylooTheme.accentPressedFill
            }
        }
        if isHovered {
            switch tone {
            case .neutral:
                return isHighlighted ? KeylooTheme.accentHoverFill : KeylooTheme.interactiveHoverFill
            case .accent:
                return KeylooTheme.accentHoverFill
            }
        }
        return .clear
    }

    private func hoverBorderColor(isHovered: Bool, isPressed: Bool) -> Color {
        guard isHovered || isPressed else {
            return .clear
        }
        return KeylooTheme.selectedAccent.opacity(isPressed ? 0.55 : 0.35)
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
        InteractiveSubtleButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            isSelected: isSelected,
            minWidth: minWidth,
            minHeight: minHeight,
            isFocusedOverride: isFocusedOverride,
            focusRingColor: focusRingColor
        )
    }
}

private struct InteractiveSubtleButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let isSelected: Bool
    let minWidth: CGFloat?
    let minHeight: CGFloat
    let isFocusedOverride: Bool?
    let focusRingColor: Color

    var body: some View {
        let isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        let activeHover = isEnabled && isHovered
        let activePress = isEnabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .frame(minWidth: minWidth, minHeight: minHeight)
            .background(shape.fill(backgroundFill(isHovered: activeHover, isPressed: activePress)))
            .overlay(
                shape
                    .fill(activePress ? KeylooTheme.interactivePressedFill : .clear)
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .opacity(activePress ? 0.85 : 1.0)
            .accessibleFocusRing(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2,
                color: focusRingColor
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activePress)
    }

    private func backgroundFill(isHovered: Bool, isPressed: Bool) -> Color {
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
        InteractiveIconButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            minWidth: minWidth,
            minHeight: minHeight,
            ringPadding: ringPadding,
            isFocusedOverride: isFocusedOverride
        )
    }
}

private struct InteractiveIconButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let minWidth: CGFloat
    let minHeight: CGFloat
    let ringPadding: CGFloat
    let isFocusedOverride: Bool?

    var body: some View {
        let isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        let activeHover = isEnabled && isHovered
        let activePress = isEnabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .frame(minWidth: minWidth, minHeight: minHeight)
            .background(shape.fill(backgroundFill(isHovered: activeHover, isPressed: activePress)))
            .contentShape(Rectangle())
            .opacity(activePress ? 0.78 : 1.0)
            .accessibleFocusRing(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2,
                padding: ringPadding
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activePress)
    }

    private func backgroundFill(isHovered: Bool, isPressed: Bool) -> Color {
        if isPressed {
            return KeylooTheme.interactivePressedFill
        }
        return isHovered ? KeylooTheme.interactiveHoverFill : .clear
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
        InteractiveChipButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            minHeight: minHeight,
            isFocusedOverride: isFocusedOverride
        )
    }
}

private struct InteractiveChipButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let minHeight: CGFloat
    let isFocusedOverride: Bool?

    var body: some View {
        let isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        let activeHover = isEnabled && isHovered
        let activePress = isEnabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .frame(minHeight: minHeight)
            .overlay(
                shape
                    .fill(overlayFill(isHovered: activeHover, isPressed: activePress))
                    .allowsHitTesting(false)
            )
            .overlay(
                shape
                    .strokeBorder(
                        hoverBorderColor(isHovered: activeHover, isPressed: activePress),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(shape)
            .scaleEffect(
                InteractiveMotion.pressedScale(
                    isPressed: activePress,
                    isEnabled: isEnabled,
                    reduceMotion: reduceMotion
                )
            )
            .accessibleFocusRing(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activePress)
    }

    private func overlayFill(isHovered: Bool, isPressed: Bool) -> Color {
        if isPressed {
            return KeylooTheme.interactivePressedFill
        }
        return isHovered ? KeylooTheme.interactiveHoverFill : .clear
    }

    private func hoverBorderColor(isHovered: Bool, isPressed: Bool) -> Color {
        guard isHovered || isPressed else {
            return .clear
        }
        return KeylooTheme.selectedAccent.opacity(isPressed ? 0.6 : 0.4)
    }
}

// MARK: - Selectable Row Button Style

/// Shared interactive button style for selectable rows in popovers and floating panels.
/// Guarantees a full rectangular hit target, hover/pressed highlights, and high-contrast focus rings.
public struct InteractiveRowButtonStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat
    private let prominence: InteractiveRowProminence
    private let isFocusedOverride: Bool?

    public init(
        isSelected: Bool = false,
        cornerRadius: CGFloat = 6,
        prominence: InteractiveRowProminence = .standard,
        isFocused: Bool? = nil
    ) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
        self.prominence = prominence
        self.isFocusedOverride = isFocused
    }

    public func makeBody(configuration: Configuration) -> some View {
        InteractiveRowButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            cornerRadius: cornerRadius,
            prominence: prominence,
            isFocusedOverride: isFocusedOverride
        )
    }
}

private struct InteractiveRowButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var environmentIsFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let cornerRadius: CGFloat
    let prominence: InteractiveRowProminence
    let isFocusedOverride: Bool?

    var body: some View {
        let isFocused = (isFocusedOverride ?? false) || environmentIsFocused
        let activeHover = isEnabled && isHovered
        let activePress = isEnabled && configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let focusRingColor: Color =
            (prominence == .filled && isSelected) ? KeylooTheme.onAccentText : KeylooTheme.focusRing

        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(backgroundFill(isHovered: activeHover, isPressed: activePress)))
            .overlay(
                shape
                    .fill(selectedFilledOverlay(isHovered: activeHover, isPressed: activePress))
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .accessibleFocusRing(
                isFocused: isFocused,
                cornerRadius: cornerRadius,
                lineWidth: 2,
                color: focusRingColor
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activeHover)
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: activePress)
    }

    private func backgroundFill(isHovered: Bool, isPressed: Bool) -> Color {
        switch prominence {
        case .standard:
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
            if isPressed {
                return KeylooTheme.interactivePressedFill
            }
            return isHovered ? KeylooTheme.interactiveHoverFill : .clear
        }
    }

    private func selectedFilledOverlay(isHovered: Bool, isPressed: Bool) -> Color {
        guard prominence == .filled && isSelected else {
            return .clear
        }
        if isPressed {
            return Color.black.opacity(0.16)
        }
        return isHovered ? Color.white.opacity(0.08) : .clear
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
        minHeight: CGFloat = 24,
        isFocused: Bool? = nil
    ) -> InteractivePillButtonStyle {
        InteractivePillButtonStyle(
            cornerRadius: cornerRadius,
            tone: tone,
            isHighlighted: isHighlighted,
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
        isFocused: Bool? = nil
    ) -> InteractiveRowButtonStyle {
        InteractiveRowButtonStyle(
            isSelected: isSelected,
            cornerRadius: cornerRadius,
            prominence: prominence,
            isFocused: isFocused
        )
    }
}
