import KeylooCore
import SwiftUI

public struct DateFormatEditorPopover: View {
    @Binding var spec: DateFormatSpec
    @State private var customLiteral: String = "-"
    private var metrics = KeylooScaledMetrics()

    public init(spec: Binding<DateFormatSpec>) {
        self._spec = spec
    }

    private let tokenOptions: [DateFormatPart] = [
        .yearFull,
        .yearTwoDigit,
        .monthPadded,
        .monthNumeric,
        .monthShort,
        .monthFull,
        .dayPadded,
        .dayNumeric,
        .weekdayShort,
        .weekdayFull,
        .hour24,
        .hour12,
        .minute,
        .second,
        .amPm
    ]

    public static func previewText(
        for spec: DateFormatSpec,
        date: Date = Date(),
        locale: Locale = Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone = .current
    ) -> String? {
        guard !spec.parts.isEmpty else { return nil }
        let formatted = spec.format(date, locale: locale, timeZone: timeZone)
        return formatted.isEmpty ? nil : formatted
    }

    public static func canAppendCustomLiteral(_ literal: String) -> Bool {
        !literal.isEmpty
    }

    public static func appendCustomLiteral(_ literal: String, to spec: inout DateFormatSpec) {
        guard canAppendCustomLiteral(literal) else { return }
        spec.parts.append(.literal(literal))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        SectionHeading(
                            "Date Format",
                            font: KeylooTypography.popoverTitle,
                            level: .h1
                        )
                        Spacer()
                        previewBadge
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(
                            "Date Format",
                            font: KeylooTypography.popoverTitle,
                            level: .h1
                        )
                        previewBadge
                    }
                }

                // Presets
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeading(
                        "Presets",
                        font: KeylooTypography.footnoteMedium,
                        color: .secondary,
                        level: .h2
                    )
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.presetGridMinimum), spacing: 6)],
                        spacing: 6
                    ) {
                        ForEach(DateFormatSpec.presets, id: \.name) { preset in
                            presetButton(for: preset)
                        }
                    }
                }

                Divider()

                // Active tokens
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionHeading(
                            "Current Pattern",
                            font: KeylooTypography.footnoteMedium,
                            color: .secondary,
                            level: .h2
                        )
                        Spacer()
                        Button("Clear") {
                            spec = DateFormatSpec(parts: [])
                        }
                        .buttonStyle(.link)
                        .font(KeylooTypography.footnote)
                        .disabled(spec.parts.isEmpty)
                    }

                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 4) {
                            if spec.parts.isEmpty {
                                Text("Click tokens below to build a format")
                                    .font(KeylooTypography.footnote)
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(Array(spec.parts.enumerated()), id: \.offset) { idx, part in
                                    AccessibleTokenChipButton(
                                        displayText: part.displayLabel.isEmpty ? "␣" : part.displayLabel,
                                        accessibilityLabel: "Remove \(part.accessibleTokenName) token"
                                    ) {
                                        spec.parts.remove(at: idx)
                                    }
                                }
                            }
                        }
                        .frame(minHeight: 24, alignment: .leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .keylooInputSurface(cornerRadius: KeylooTheme.CornerRadius.control)
                }

                // Token palette
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeading(
                        "Add Token",
                        font: KeylooTypography.footnoteMedium,
                        color: .secondary,
                        level: .h2
                    )
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.tokenGridMinimum), spacing: 6)],
                        spacing: 6
                    ) {
                        ForEach(tokenOptions, id: \.self) { part in
                            Button(part.displayLabel) {
                                spec.parts.append(part)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 24)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.compactSpacing) {
                            TextField("Separator (e.g. -, /, space)", text: $customLiteral)
                                .textFieldStyle(.roundedBorder)
                                .font(KeylooTypography.footnote)
                            addTextButton
                            spaceButton
                        }
                        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                            TextField("Separator (e.g. -, /, space)", text: $customLiteral)
                                .textFieldStyle(.roundedBorder)
                                .font(KeylooTypography.footnote)
                            HStack(spacing: metrics.compactSpacing) {
                                addTextButton
                                spaceButton
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .frame(
            minWidth: KeylooLayoutBounds.datePopoverMinWidth,
            idealWidth: KeylooLayoutBounds.datePopoverIdealWidth,
            maxWidth: KeylooLayoutBounds.datePopoverMaxWidth,
            minHeight: KeylooLayoutBounds.datePopoverMinHeight,
            idealHeight: KeylooLayoutBounds.datePopoverIdealHeight,
            maxHeight: KeylooLayoutBounds.datePopoverMaxHeight
        )
    }

    @ViewBuilder
    private var previewBadge: some View {
        if let preview = Self.previewText(for: spec) {
            StatusBadge(
                preview,
                tone: .accent,
                font: KeylooTypography.calloutMonospacedSemibold,
                horizontalPadding: 8,
                verticalPadding: 3
            )
        } else {
            Text("Empty format")
                .font(KeylooTypography.footnote)
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
        }
    }

    private var addTextButton: some View {
        Button("Add Text") {
            Self.appendCustomLiteral(customLiteral, to: &spec)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!Self.canAppendCustomLiteral(customLiteral))
    }

    private var spaceButton: some View {
        Button("Space") {
            spec.parts.append(.literal(" "))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    @ViewBuilder
    private func presetButton(for preset: (name: String, spec: DateFormatSpec)) -> some View {
        if spec == preset.spec {
            Button {
                spec = preset.spec
            } label: {
                HStack(spacing: 4) {
                    Text(preset.name)
                    Image(systemName: "checkmark")
                        .font(KeylooTypography.smallIconSemibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityAddTraits(.isSelected)
        } else {
            Button {
                spec = preset.spec
            } label: {
                Text(preset.name)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
