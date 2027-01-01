import KeylooCore
import SwiftUI

@MainActor
public struct RepeatMacroSheet: View {
    private let appState: AppState
    public let macro: Macro

    @State private var count: Int = 3
    @Environment(\.dismiss) private var dismiss
    private var metrics = KeylooScaledMetrics()

    public init(appState: AppState, macro: Macro) {
        self.appState = appState
        self.macro = macro
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Repeat \"\(macro.name)\"")
                .font(KeylooTypography.popoverTitle)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    Text("Run")
                        .font(KeylooTypography.body)
                    TextField("Count", value: $count, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(KeylooTypography.body)
                        .frame(
                            minWidth: metrics.numericFieldWidth,
                            idealWidth: metrics.numericFieldWidth,
                            maxWidth: metrics.numericFieldWidth * 1.4
                        )
                    AccessibleLabeledStepper(
                        label: "Repeat count",
                        value: $count,
                        in: 1...500
                    ) { currentCount in
                        "\(currentCount) \(currentCount == 1 ? "time" : "times")"
                    }
                    Text("times")
                        .font(KeylooTypography.body)
                }

                VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                    Text("Run times")
                        .font(KeylooTypography.body)
                    HStack(spacing: metrics.controlSpacing) {
                        TextField("Count", value: $count, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(KeylooTypography.body)
                            .frame(
                                minWidth: metrics.numericFieldWidth,
                                idealWidth: metrics.numericFieldWidth,
                                maxWidth: metrics.numericFieldWidth * 1.4
                            )
                        AccessibleLabeledStepper(
                            label: "Repeat count",
                            value: $count,
                            in: 1...500
                        ) { currentCount in
                            "\(currentCount) \(currentCount == 1 ? "time" : "times")"
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Run \(max(1, count))×") {
                    let targetCount = max(1, min(count, 500))
                    dismiss()
                    appState.runMacro(macro, repeatCount: targetCount)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(
            minWidth: KeylooLayoutBounds.repeatSheetMinWidth,
            idealWidth: KeylooLayoutBounds.repeatSheetIdealWidth,
            maxWidth: KeylooLayoutBounds.repeatSheetMaxWidth
        )
    }
}
