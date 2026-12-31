import AppKit
import KeylooEngine
import SwiftUI

public final class FloatingHUDPanel: NSPanel {
    private let appState: AppState
    private let hostingController: NSHostingController<AnyView>
    private var isContentMounted: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self.hostingController = NSHostingController(
            rootView: AnyView(EmptyView().frame(width: 340, height: 84))
        )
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

        contentViewController = hostingController
    }

    public func showPanel() {
        if !isContentMounted {
            let appState = self.appState
            hostingController.rootView = AnyView(
                FloatingHUDView(
                    recorder: appState.recorder,
                    runner: appState.runner,
                    preferencesStore: appState.preferencesStore,
                    onStopRecording: { [weak appState] in
                        appState?.stopRecording()
                    }
                )
            )
            isContentMounted = true
        }
        hostingController.view.layoutSubtreeIfNeeded()
        positionNearTopCenter()
        orderFrontRegardless()
    }

    public func hidePanel() {
        orderOut(nil)
        if isContentMounted {
            hostingController.rootView = AnyView(EmptyView().frame(width: 340, height: 84))
            isContentMounted = false
        }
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
    let onStopRecording: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if recorder.isRecording {
                recordingContent
            } else if runner.isWaitingForCyborg {
                cyborgWaitContent
            } else if runner.isRunning {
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
