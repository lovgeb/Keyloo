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
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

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
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - frame.width / 2
            let y = visible.midY + visible.height * 0.12 - frame.height / 2
            setFrameOrigin(NSPoint(x: x, y: y))
        }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
    private var metrics = KeylooScaledMetrics()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Repeat \"\(macro.name)\"")
                    .font(KeylooTypography.popoverTitle)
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
                        .focused($isCountFocused)
                        .onSubmit {
                            runRepeated()
                        }
                    AccessibleLabeledStepper(
                        label: "Repeat count",
                        value: $count,
                        in: 1...500
                    ) { currentCount in
                        "\(currentCount) \(currentCount == 1 ? "time" : "times")"
                    }
                    Text("times")
                        .font(KeylooTypography.body)
                    Spacer()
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
                            .focused($isCountFocused)
                            .onSubmit {
                                runRepeated()
                            }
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
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 0.8)
        )
        .onAppear {
            isCountFocused = true
        }
    }

    private func runRepeated() {
        let targetCount = max(1, min(count, 500))
        appState.runRepeatedMacroFromPanel(macro, count: targetCount)
    }
}
