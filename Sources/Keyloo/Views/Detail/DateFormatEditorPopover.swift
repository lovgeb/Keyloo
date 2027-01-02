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
                        StatusBadge(
                            spec.format(Date()),
                            tone: .accent,
                            font: KeylooTypography.calloutMonospacedSemibold,
                            horizontalPadding: 8,
                            verticalPadding: 3
                        )
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(
                            "Date Format",
                            font: KeylooTypography.popoverTitle,
                            level: .h1
                        )
                        StatusBadge(
                            spec.format(Date()),
                            tone: .accent,
                            font: KeylooTypography.calloutMonospacedSemibold,
                            horizontalPadding: 8,
                            verticalPadding: 3
                        )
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
                    }
                }

                // Token palette
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeading(
                        "Add Token",
                        font: KeylooTypography.footnoteMedium,
                        color: .secondary,
                        level: .h2
                    )
                    let previewDate = Date()
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.tokenGridMinimum), spacing: 6)],
                        spacing: 6
                    ) {
                        ForEach(tokenOptions, id: \.self) { part in
                            let example = part.liveExample(for: previewDate)
                            Button {
                                spec.parts.append(part)
                            } label: {
                                VStack(spacing: 1) {
                                    Text(part.tokenLabel)
                                        .font(KeylooTypography.captionMedium)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    Text(example)
                                        .font(KeylooTypography.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: 28)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(part.tokenTooltip)
                            .accessibilityLabel("Add \(part.accessibleTokenName) token")
                            .accessibilityValue(example)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.compactSpacing) {
                            TextField("Separator (e.g. -, /, space)", text: $customLiteral)
                                .textFieldStyle(.roundedBorder)
                                .font(KeylooTypography.footnote)
                            Button("Add Text") {
                                spec.parts.append(.literal(customLiteral))
                            }
                            .controlSize(.small)
                            Button("Space") {
                                spec.parts.append(.literal(" "))
                            }
                            .controlSize(.small)
                        }
                        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                            TextField("Separator (e.g. -, /, space)", text: $customLiteral)
                                .textFieldStyle(.roundedBorder)
                                .font(KeylooTypography.footnote)
                            HStack(spacing: metrics.compactSpacing) {
                                Button("Add Text") {
                                    spec.parts.append(.literal(customLiteral))
                                }
                                .controlSize(.small)
                                Button("Space") {
                                    spec.parts.append(.literal(" "))
                                }
                                .controlSize(.small)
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
