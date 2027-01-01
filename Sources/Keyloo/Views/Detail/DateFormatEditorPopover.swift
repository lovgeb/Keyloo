import KeylooCore
import SwiftUI

public struct DateFormatEditorPopover: View {
    @Binding var spec: DateFormatSpec
    @State private var customLiteral: String = "-"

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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Date Format")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                StatusBadge(
                    spec.format(Date()),
                    tone: .accent,
                    font: .system(size: 12, weight: .semibold, design: .monospaced),
                    horizontalPadding: 8,
                    verticalPadding: 3
                )
            }

            // Presets
            VStack(alignment: .leading, spacing: 4) {
                Text("Presets")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(DateFormatSpec.presets, id: \.name) { preset in
                        Button(preset.name) {
                            spec = preset.spec
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            // Active tokens
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Current Pattern")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Clear") {
                        spec = DateFormatSpec(parts: [])
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(spec.parts.isEmpty)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        if spec.parts.isEmpty {
                            Text("Click tokens below to build a format")
                                .font(.system(size: 11))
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
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
                    ForEach(tokenOptions, id: \.label) { opt in
                        Button(opt.label) {
                            spec.parts.append(opt.part)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: 24)
                    }
                }
                HStack(spacing: 6) {
                    TextField("Separator (e.g. -, /, space)", text: $customLiteral)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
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
        .padding(14)
        .frame(width: 340)
    }
}
