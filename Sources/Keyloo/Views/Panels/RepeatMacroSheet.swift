import KeylooCore
import SwiftUI

@MainActor
public struct RepeatMacroSheet: View {
    private let appState: AppState
    public let macro: Macro

    @State private var count: Int = 3
    @Environment(\.dismiss) private var dismiss

    public init(appState: AppState, macro: Macro) {
        self.appState = appState
        self.macro = macro
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Repeat \"\(macro.name)\"")
                .font(.headline)

            HStack(spacing: 10) {
                Text("Run")
                TextField("Count", value: $count, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                AccessibleLabeledStepper(
                    label: "Repeat count",
                    value: $count,
                    in: 1...500
                ) { currentCount in
                    "\(currentCount) \(currentCount == 1 ? "time" : "times")"
                }
                Text("times")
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
        .frame(width: 340)
    }
}
