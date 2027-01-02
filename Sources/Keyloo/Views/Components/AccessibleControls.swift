import AppKit
import SwiftUI

/// Accessible icon-only button wrapping native SwiftUI `Button` and `Image(systemName:)`.
/// Requires a non-empty `label` at compile time and hides the decorative icon from VoiceOver.
public struct AccessibleIconButton: View {
    private let systemImage: String
    private let label: String
    private let help: String?
    private let iconFont: Font?
    private let iconColor: Color?
    private let iconPadding: CGFloat
    private let action: () -> Void

    public init(
        systemImage: String,
        label: String,
        help: String? = nil,
        iconFont: Font? = nil,
        iconColor: Color? = nil,
        iconPadding: CGFloat = 0,
        action: @escaping () -> Void
    ) {
        assert(
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleIconButton requires a non-empty label.")
        self.systemImage = systemImage
        self.label = label
        self.help = help
        self.iconFont = iconFont
        self.iconColor = iconColor
        self.iconPadding = iconPadding
        self.action = action
    }

    public var body: some View {
        buttonView
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var buttonView: some View {
        if let help {
            baseButton.help(help)
        } else {
            baseButton
        }
    }

    private var baseButton: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(iconFont)
                .foregroundColor(iconColor)
                .padding(iconPadding)
                .accessibilityHidden(true)
        }
    }
}

/// Accessible icon-only menu wrapping native SwiftUI `Menu` with `.borderlessButton` style.
/// Requires a non-empty `label` at compile time and hides the decorative icon from VoiceOver.
public struct AccessibleIconMenu<Content: View>: View {
    private let systemImage: String
    private let label: String
    private let help: String?
    private let iconFont: Font?
    private let iconColor: Color?
    private let iconSize: CGSize?
    private let content: Content

    public init(
        systemImage: String,
        label: String,
        help: String? = nil,
        iconFont: Font? = nil,
        iconColor: Color? = nil,
        iconSize: CGSize? = nil,
        @ViewBuilder content: () -> Content
    ) {
        assert(
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleIconMenu requires a non-empty label.")
        self.systemImage = systemImage
        self.label = label
        self.help = help
        self.iconFont = iconFont
        self.iconColor = iconColor
        self.iconSize = iconSize
        self.content = content()
    }

    public var body: some View {
        menuView
            .menuStyle(.borderlessButton)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var menuView: some View {
        if let help {
            baseMenu.help(help)
        } else {
            baseMenu
        }
    }

    private var baseMenu: some View {
        Menu {
            content
        } label: {
            Image(systemName: systemImage)
                .font(iconFont)
                .foregroundColor(iconColor)
                .frame(width: iconSize?.width, height: iconSize?.height)
                .accessibilityHidden(true)
        }
    }
}

/// Accessible stepper wrapping native SwiftUI `Stepper` with a descriptive title,
/// `.labelsHidden()`, `.accessibilityLabel(...)`, and `.accessibilityValue(...)`.
public struct AccessibleLabeledStepper<Value: Strideable>: View {
    private let label: String
    @Binding private var value: Value
    private let bounds: ClosedRange<Value>
    private let step: Value.Stride
    private let valueDescription: (Value) -> String

    public init(
        label: String,
        value: Binding<Value>,
        in bounds: ClosedRange<Value>,
        step: Value.Stride = 1,
        valueDescription: @escaping (Value) -> String
    ) {
        assert(
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleLabeledStepper requires a non-empty label.")
        self.label = label
        self._value = value
        self.bounds = bounds
        self.step = step
        self.valueDescription = valueDescription
    }

    public var body: some View {
        Stepper(label, value: $value, in: bounds, step: step)
            .labelsHidden()
            .accessibilityLabel(label)
            .accessibilityValue(valueDescription(value))
    }
}

/// Accessible slider wrapping native SwiftUI `Slider(value:in:step:label:)`
/// with `.accessibilityLabel(...)` and `.accessibilityValue(...)`.
public struct AccessibleLabeledSlider<Value: BinaryFloatingPoint>: View where Value.Stride: BinaryFloatingPoint {
    private let label: String
    @Binding private var value: Value
    private let bounds: ClosedRange<Value>
    private let step: Value.Stride
    private let hidesVisualLabel: Bool
    private let valueDescription: (Value) -> String

    public init(
        label: String,
        value: Binding<Value>,
        in bounds: ClosedRange<Value>,
        step: Value.Stride = 1,
        hidesVisualLabel: Bool = true,
        valueDescription: @escaping (Value) -> String
    ) {
        assert(
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleLabeledSlider requires a non-empty label.")
        self.label = label
        self._value = value
        self.bounds = bounds
        self.step = step
        self.hidesVisualLabel = hidesVisualLabel
        self.valueDescription = valueDescription
    }

    public var body: some View {
        sliderView
            .accessibilityLabel(label)
            .accessibilityValue(valueDescription(value))
    }

    @ViewBuilder
    private var sliderView: some View {
        if hidesVisualLabel {
            baseSlider.labelsHidden()
        } else {
            baseSlider
        }
    }

    private var baseSlider: some View {
        Slider(value: $value, in: bounds, step: step) {
            Text(label)
        }
    }
}

/// Accessible multiline text editor wrapping native SwiftUI `TextEditor`
/// with `.accessibilityLabel(...)`, optional placeholder text and `.accessibilityHint(...)`,
/// and shared rounded border and focus ring styling.
public struct AccessibleTextEditor: View {
    private let label: String
    @Binding private var text: String
    public let placeholder: String?
    private let hint: String?
    private let font: Font
    private let minHeight: CGFloat
    private let maxHeight: CGFloat
    @FocusState private var isFocused: Bool

    public init(
        label: String,
        text: Binding<String>,
        placeholder: String? = nil,
        hint: String? = nil,
        font: Font = KeylooTypography.callout,
        minHeight: CGFloat = 54,
        maxHeight: CGFloat = 110
    ) {
        assert(
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleTextEditor requires a non-empty label.")
        self.label = label
        self._text = text
        self.placeholder = placeholder
        self.hint = hint
        self.font = font
        self.minHeight = minHeight
        self.maxHeight = maxHeight
    }

    public var shouldShowPlaceholder: Bool {
        text.isEmpty && !(placeholder?.isEmpty ?? true)
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            editorView
                .font(font)
                .scrollContentBackground(.hidden)
                .focused($isFocused)
                .frame(minHeight: minHeight, maxHeight: maxHeight)

            if shouldShowPlaceholder, let placeholder {
                Text(placeholder)
                    .font(font)
                    .foregroundColor(Color(nsColor: NSColor.placeholderTextColor))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(4)
        .keylooInputSurface(
            cornerRadius: 6,
            fill: Color(nsColor: NSColor.textBackgroundColor),
            isHighlighted: isFocused
        )
        .accessibleFocusRing(isFocused: isFocused, cornerRadius: 6)
    }

    @ViewBuilder
    private var editorView: some View {
        if let hint {
            TextEditor(text: $text)
                .accessibilityLabel(label)
                .accessibilityHint(hint)
        } else {
            TextEditor(text: $text)
                .accessibilityLabel(label)
        }
    }
}

/// Accessible removable token chip button that hides decorative visual glyphs
/// (`displayText` and `xmark`) from VoiceOver and exposes a descriptive accessible name.
public struct AccessibleTokenChipButton: View {
    private let displayText: String
    private let accessibilityLabel: String
    private let help: String?
    private let action: () -> Void

    public init(
        displayText: String,
        accessibilityLabel: String,
        help: String? = "Remove token",
        action: @escaping () -> Void
    ) {
        assert(
            !accessibilityLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleTokenChipButton requires a non-empty accessibilityLabel.")
        self.displayText = displayText
        self.accessibilityLabel = accessibilityLabel
        self.help = help
        self.action = action
    }

    public var body: some View {
        buttonView
            .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var buttonView: some View {
        if let help {
            baseButton.help(help)
        } else {
            baseButton
        }
    }

    private var baseButton: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(displayText)
                    .font(KeylooTypography.footnoteMonospacedSemibold)
                    .accessibilityHidden(true)
                Image(systemName: "xmark")
                    .font(KeylooTypography.caption2)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(minHeight: 24)
            .keylooInputSurface(cornerRadius: KeylooTheme.CornerRadius.pill)
        }
        .buttonStyle(.interactiveChip(cornerRadius: 5))
    }
}

/// Accessible single-line search field wrapping native SwiftUI `TextField`
/// with a hidden decorative magnifying glass icon, a 24×24 pt clear button when non-empty,
/// highlighted input surface border, and high-contrast focus ring on keyboard focus.
public struct AccessibleSearchField: View {
    public static let defaultMinHeight: CGFloat = 24

    public let placeholder: String
    @Binding private var text: String
    public let accessibilityLabel: String
    public let clearButtonLabel: String
    private let clearButtonHelp: String?
    private let iconFont: Font
    private let font: Font
    private let cornerRadius: CGFloat
    let minHeight: CGFloat
    @FocusState private var isFocused: Bool

    public init(
        _ placeholder: String,
        text: Binding<String>,
        accessibilityLabel: String,
        clearButtonLabel: String = "Clear search",
        clearButtonHelp: String? = nil,
        iconFont: Font = KeylooTypography.smallIcon,
        font: Font = KeylooTypography.callout,
        cornerRadius: CGFloat = KeylooTheme.CornerRadius.control,
        minHeight: CGFloat = AccessibleSearchField.defaultMinHeight
    ) {
        assert(
            !accessibilityLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleSearchField requires a non-empty accessibilityLabel."
        )
        assert(
            !clearButtonLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "AccessibleSearchField requires a non-empty clearButtonLabel."
        )
        self.placeholder = placeholder
        self._text = text
        self.accessibilityLabel = accessibilityLabel
        self.clearButtonLabel = clearButtonLabel
        self.clearButtonHelp = clearButtonHelp
        self.iconFont = iconFont
        self.font = font
        self.cornerRadius = cornerRadius
        self.minHeight = minHeight
    }

    public var shouldShowClearButton: Bool {
        !text.isEmpty
    }

    public func clear() {
        text = ""
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(iconFont)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(font)
                .focused($isFocused)
                .accessibilityLabel(accessibilityLabel)
            if shouldShowClearButton {
                AccessibleIconButton(
                    systemImage: "xmark.circle.fill",
                    label: clearButtonLabel,
                    help: clearButtonHelp,
                    iconFont: KeylooTypography.smallIcon,
                    iconColor: .secondary
                ) {
                    clear()
                }
                .buttonStyle(.interactiveIcon(cornerRadius: 6))
            }
        }
        .frame(minHeight: minHeight)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .keylooInputSurface(cornerRadius: cornerRadius, isHighlighted: isFocused)
        .accessibleFocusRing(isFocused: isFocused, cornerRadius: cornerRadius)
    }
}
