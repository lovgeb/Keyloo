import AppKit
import KeylooCore
import SwiftUI

public final class RepeatMacroPanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            title: "Repeat Macro",
            contentSize: NSSize(width: KeylooLayoutBounds.repeatSheetIdealWidth, height: 156),
            styleMask: [.titled, .fullSizeContentView],
            sizingOptions: [.intrinsicContentSize],
            isInteractive: true,
            hideTitleBarChrome: true,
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
    @FocusState private var isCountFocused: Bool
    var metrics = KeylooScaledMetrics()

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
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            let countField = TextField("Count", value: $count, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.body)
                .frame(
                    minWidth: metrics.numericFieldWidth,
                    idealWidth: metrics.numericFieldWidth,
                    maxWidth: metrics.numericFieldWidth * 1.4
                )
                .focused($isCountFocused)
                .accessibilityLabel("Run count (times)")
                .accessibilityValue("\(count) \(count == 1 ? "time" : "times")")
                .onSubmit {
                    runRepeated()
                }

            let countStepper = AccessibleLabeledStepper(
                label: "Run count (times)",
                value: $count,
                in: 1...500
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

            HStack {
                Spacer()
                Button("Cancel") {
                    appState.hideRepeatPanel(restorePreviousApp: true)
                }
                .keyboardShortcut(.cancelAction)

                Button("Run \(max(1, min(count, 500)))×") {
                    runRepeated()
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
        .keylooFloatingPanelSurface(cornerRadius: 16, lineWidth: 0.8)
        .onAppear {
            isCountFocused = true
        }
    }

    private func runRepeated() {
        let targetCount = max(1, min(count, 500))
        appState.runRepeatedMacroFromPanel(macro, count: targetCount)
    }
}
