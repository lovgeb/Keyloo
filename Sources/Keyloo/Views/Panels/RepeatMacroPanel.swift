import AppKit
import KeylooCore
import SwiftUI

public final class RepeatMacroPanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: NSSize(width: KeylooLayoutBounds.repeatSheetIdealWidth, height: 156),
            styleMask: [.titled, .fullSizeContentView],
            sizingOptions: [.intrinsicContentSize],
            isInteractive: true,
            makePlaceholderContent: {
                AnyView(
                    EmptyView().frame(
                        minWidth: KeylooLayoutBounds.repeatSheetMinWidth,
                        idealWidth: KeylooLayoutBounds.repeatSheetIdealWidth,
                        maxWidth: KeylooLayoutBounds.repeatSheetMaxWidth,
                        minHeight: 156
                    )
                )
            }
        )
    }

    public func positionAndFocus(for macro: Macro) {
        let appState = self.appState
        let targetApp = appState.activeAppWhenRepeatOpened
        replaceMountedContent {
            AnyView(
                RepeatMacroPanelView(
                    appState: appState,
                    macro: macro,
                    targetApp: targetApp
                )
            )
        }
        layoutHostedViewIfNeeded(resizeToFittingSize: true)
        presentCenteredInUpperThird()
    }

    public override func resignKey() {
        super.resignKey()
        if appState.isRepeatSheetVisible {
            appState.hideRepeatPanel(restorePreviousApp: false)
        }
    }
}

@MainActor
private struct RepeatMacroPanelView: View {
    let appState: AppState
    let macro: Macro
    let targetApp: AppReference?

    @State private var count: Int = 3
    @State private var countText: String = "3"
    @FocusState private var isCountFocused: Bool
    var metrics = KeylooScaledMetrics()

    private var validationResult: Result<Int, RepeatCountValidationError> {
        RepeatCountValidator.validate(countText)
    }

    private var validatedCount: Int? {
        if case .success(let value) = validationResult {
            return value
        }
        return nil
    }

    private var validationErrorMessage: String? {
        if case .failure(let error) = validationResult {
            return error.message
        }
        return nil
    }

    private var countAccessibilityValue: String {
        if let validCount = validatedCount {
            return "\(validCount) \(validCount == 1 ? "time" : "times")"
        }
        let trimmed = countText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Empty" : trimmed
    }

    private var runButtonTitle: String {
        if let validCount = validatedCount {
            return "Run \(validCount)×"
        }
        return "Run"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeading(
                    "Repeat \"\(macro.name)\"",
                    font: KeylooTypography.popoverTitle,
                    level: .h1
                )
                .fixedSize(horizontal: false, vertical: true)

                if let targetApp = targetApp {
                    HStack(spacing: 5) {
                        AppIconView(bundleID: targetApp.bundleID, size: metrics.appIconSmall)
                        Text("Target: \(targetApp.name)")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            let countField = TextField("Count", text: $countText)
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.body)
                .frame(
                    minWidth: metrics.numericFieldWidth,
                    idealWidth: metrics.numericFieldWidth,
                    maxWidth: metrics.numericFieldWidth * 1.4
                )
                .focused($isCountFocused)
                .accessibilityLabel("Run count (times)")
                .accessibilityValue(countAccessibilityValue)
                .onSubmit {
                    runRepeated()
                }

            let countStepper = AccessibleLabeledStepper(
                label: "Run count (times)",
                value: $count,
                in: RepeatCountValidator.allowedRange
            ) { currentCount in
                "\(currentCount) \(currentCount == 1 ? "time" : "times")"
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    LabeledFieldRow(
                        "Run",
                        labelFont: KeylooTypography.body,
                        labelColor: nil,
                        spacing: metrics.controlSpacing
                    ) {
                        HStack(spacing: metrics.controlSpacing) {
                            countField
                            countStepper
                            Text("times")
                                .font(KeylooTypography.body)
                                .accessibilityHidden(true)
                        }
                    }
                    Spacer()
                }

                LabeledFieldRow(
                    "Run times",
                    labelFont: KeylooTypography.body,
                    labelColor: nil,
                    axis: .vertical,
                    spacing: metrics.controlSpacing
                ) {
                    HStack(spacing: metrics.controlSpacing) {
                        countField
                        countStepper
                    }
                }
            }

            if let validationErrorMessage {
                Text(validationErrorMessage)
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.recordText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    appState.hideRepeatPanel(restorePreviousApp: true)
                }
                .keyboardShortcut(.cancelAction)

                Button(runButtonTitle) {
                    runRepeated()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(validatedCount == nil)
            }
        }
        .padding(20)
        .frame(
            minWidth: KeylooLayoutBounds.repeatSheetMinWidth,
            idealWidth: KeylooLayoutBounds.repeatSheetIdealWidth,
            maxWidth: KeylooLayoutBounds.repeatSheetMaxWidth
        )
        .keylooFloatingPanelSurface(cornerRadius: 16, lineWidth: 0.8)
        .onAppear {
            isCountFocused = true
        }
        .onChange(of: countText) { newValue in
            if case .success(let parsed) = RepeatCountValidator.validate(newValue), count != parsed {
                count = parsed
            }
        }
        .onChange(of: count) { newCount in
            if validatedCount != newCount {
                countText = "\(newCount)"
            }
        }
    }

    private func runRepeated() {
        guard let targetCount = validatedCount else { return }
        appState.runRepeatedMacroFromPanel(macro, count: targetCount)
    }
}
