import AppKit
import SwiftUI

public final class FloatingHUDPanel: NSPanel {
    public init(appState: AppState) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 84),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false

        let hosting = NSHostingController(rootView: FloatingHUDView(appState: appState))
        contentViewController = hosting
    }

    public func positionNearTopCenter() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - frame.width / 2
        let y = visible.maxY - frame.height - 28
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct FloatingHUDView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if appState.recorder.isRecording {
                recordingContent
            } else if appState.runner.isWaitingForCyborg {
                cyborgWaitContent
            } else if appState.runner.isRunning {
                runningContent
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

    private var recordingContent: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.red)
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording Macro")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(appState.recorder.liveActions.count) step(s) captured")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Stop") {
                appState.stopRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
        }
    }

    private var runningContent: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(appState.runner.runningMacroName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                let iterText = appState.runner.totalIterations > 1
                    ? " · Run \(appState.runner.currentIteration)/\(appState.runner.totalIterations)"
                    : ""
                Text("Step \(appState.runner.currentStepIndex) of \(max(1, appState.runner.totalSteps))\(iterText)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Abort") {
                appState.runner.abort()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var cyborgWaitContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundColor(Color(red: 0.18, green: 0.50, blue: 0.93))
                Text(appState.runner.cyborgPrompt.isEmpty ? "Paused for your input" : appState.runner.cyborgPrompt)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(3)
            }
            HStack {
                Text(appState.runner.cyborgContinueOnEnter ? "Press Return to continue" : "Click Continue when ready")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Button("Abort") {
                    appState.runner.abort()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Continue") {
                    appState.runner.resumeCyborgWait()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }
}
