import AppKit
import KeylooEngine
import SwiftUI

public final class FloatingHUDPanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: NSSize(width: 340, height: 84),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView]
        )
        hidesOnDeactivate = false
    }

    public func showPanel() {
        let appState = self.appState
        mountContentIfNeeded {
            AnyView(
                FloatingHUDView(
                    recorder: appState.recorder,
                    runner: appState.runner,
                    preferencesStore: appState.preferencesStore,
                    feedbackStore: appState.feedbackStore,
                    onStopRecording: { [weak appState] in
                        appState?.stopRecording()
                    }
                )
            )
        }
        layoutHostedViewIfNeeded()
        positionNearTopCenter()
        orderFrontRegardless()
    }

    public func positionNearTopCenter() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - frame.width / 2
        let y = visible.maxY - frame.height - 28
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

@MainActor
private struct FloatingHUDView: View {
    @ObservedObject var recorder: MacroRecorder
    @ObservedObject var runner: MacroRunner
    @ObservedObject var preferencesStore: PreferencesStore
    @ObservedObject var feedbackStore: FeedbackStore
    let onStopRecording: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if recorder.isRecording {
                recordingContent
            } else if runner.isWaitingForCyborg {
                cyborgWaitContent
            } else if runner.isRunning {
                runningContent
            } else if let toast = feedbackStore.statusMessage {
                toastContent(toast)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 340)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
        )
    }

    private func toastContent(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 14))
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var recordingContent: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.red)
                .frame(width: 11, height: 11)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording Macro")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(recorder.liveActionCount) step(s) captured")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Stop") {
                onStopRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(KeylooTheme.recordFill)
            .controlSize(.small)
            .accessibilityLabel("Stop recording macro")
        }
    }

    private var runningContent: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(runner.runningMacroName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                let iterText = runner.totalIterations > 1
                    ? " · Run \(runner.currentIteration)/\(runner.totalIterations)"
                    : ""
                Text("Step \(runner.currentStepIndex) of \(max(1, runner.totalSteps))\(iterText)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Abort") {
                runner.abort()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Abort running macro")
        }
    }

    private var cyborgWaitContent: some View {
        let continueShortcut = preferencesStore.preferences.cyborgContinueHotkey.displayString
        let instructionText = runner.cyborgContinueOnEnter
            ? "Press Return or \(continueShortcut) to continue"
            : "Press \(continueShortcut) to continue"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)
                Text(runner.cyborgPrompt.isEmpty ? "Paused for your input" : runner.cyborgPrompt)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(3)
            }
            HStack {
                Text(instructionText)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Button("Abort") {
                    runner.abort()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Abort running macro")
                Button("Continue") {
                    runner.resumeCyborgWait()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityLabel("Continue macro (\(continueShortcut))")
            }
        }
    }
}
