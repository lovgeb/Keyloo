import AppKit
import KeylooCore
import SwiftUI

public final class RepeatMacroPanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: NSSize(width: 360, height: 156),
            styleMask: [.titled, .fullSizeContentView]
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
        layoutHostedViewIfNeeded()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Repeat \"\(macro.name)\"")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let targetApp = targetApp {
                    HStack(spacing: 5) {
                        AppIconView(bundleID: targetApp.bundleID, size: 13)
                        Text("Target: \(targetApp.name)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            HStack(spacing: 10) {
                Text("Run")
                TextField("Count", value: $count, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .focused($isCountFocused)
                    .onSubmit {
                        runRepeated()
                    }
                Stepper("", value: $count, in: 1...500)
                    .labelsHidden()
                Text("times")
                Spacer()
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
        .frame(width: 360)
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
