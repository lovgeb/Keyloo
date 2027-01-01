import KeylooCore
import SwiftUI

public struct DateFormatEditorPopover: View {
    @Binding var spec: DateFormatSpec
    @State private var customLiteral: String = "-"
    private var metrics = KeylooScaledMetrics()

    public init(spec: Binding<DateFormatSpec>) {
        self._spec = spec
    }

    private let tokenOptions: [(label: String, part: DateFormatPart)] = [
        ("YYYY", .yearFull),
        ("YY", .yearTwoDigit),
        ("MM", .monthPadded),
        ("M", .monthNumeric),
        ("Dec", .monthShort),
        ("December", .monthFull),
        ("DD", .dayPadded),
        ("D", .dayNumeric),
        ("Mon", .weekdayShort),
        ("Monday", .weekdayFull),
        ("HH", .hour24),
        ("h", .hour12),
        ("mm", .minute),
        ("ss", .second),
        ("AM/PM", .amPm)
    ]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text("Date Format")
                            .font(KeylooTypography.popoverTitle)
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
                        Text("Date Format")
                            .font(KeylooTypography.popoverTitle)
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
                    Text("Presets")
                        .font(KeylooTypography.footnoteMedium)
                        .foregroundColor(.secondary)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.presetGridMinimum), spacing: 6)],
                        spacing: 6
                    ) {
                        ForEach(DateFormatSpec.presets, id: \.name) { preset in
                            Button(preset.name) {
                                spec = preset.spec
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                Divider()

                // Active tokens
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Current Pattern")
                            .font(KeylooTypography.footnoteMedium)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Clear") {
                            spec = DateFormatSpec(parts: [])
                        }
                        .buttonStyle(.link)
                        .font(KeylooTypography.footnote)
                        .disabled(spec.parts.isEmpty)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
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
                    Text("Add Token")
                        .font(KeylooTypography.footnoteMedium)
                        .foregroundColor(.secondary)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.tokenGridMinimum), spacing: 6)],
                        spacing: 6
                    ) {
                        ForEach(tokenOptions, id: \.label) { opt in
                            Button(opt.label) {
                                spec.parts.append(opt.part)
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
}
