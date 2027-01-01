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
            rootView: AnyView(
                EmptyView().frame(
                    minWidth: KeylooLayoutBounds.hudMinWidth,
                    idealWidth: KeylooLayoutBounds.hudIdealWidth,
                    minHeight: KeylooLayoutBounds.hudMinHeight
                )
            )
        )
        self.hostingController.sizingOptions = [.intrinsicContentSize]
        super.init(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: KeylooLayoutBounds.hudIdealWidth,
                height: KeylooLayoutBounds.hudMinHeight
            ),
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
        let fittingSize = hostingController.view.fittingSize
        if fittingSize.width > 0 && fittingSize.height > 0 {
            setContentSize(fittingSize)
        }
        positionNearTopCenter()
        orderFrontRegardless()
    }

    public func hidePanel() {
        orderOut(nil)
        if isContentMounted {
            hostingController.rootView = AnyView(
                EmptyView().frame(
                    minWidth: KeylooLayoutBounds.hudMinWidth,
                    idealWidth: KeylooLayoutBounds.hudIdealWidth,
                    minHeight: KeylooLayoutBounds.hudMinHeight
                )
            )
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
    private var metrics = KeylooScaledMetrics()

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.controlSpacing) {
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
        .frame(
            minWidth: KeylooLayoutBounds.hudMinWidth,
            idealWidth: KeylooLayoutBounds.hudIdealWidth,
            maxWidth: KeylooLayoutBounds.hudMaxWidth
        )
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
        let header = HStack(spacing: metrics.sectionSpacing) {
            Circle()
                .fill(Color.red)
                .frame(width: metrics.recordingDotSize, height: metrics.recordingDotSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording Macro")
                    .font(KeylooTypography.bodySemibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(recorder.liveActionCount) step(s) captured")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let stopButton = Button("Stop") {
            onStopRecording()
        }
        .buttonStyle(.borderedProminent)
        .tint(KeylooTheme.recordFill)
        .controlSize(.small)
        .accessibilityLabel("Stop recording macro")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.sectionSpacing) {
                header
                Spacer(minLength: metrics.controlSpacing)
                stopButton
            }
            VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                header
                HStack {
                    Spacer()
                    stopButton
                }
            }
        }
    }

    private var runningContent: some View {
        let iterText = runner.totalIterations > 1
            ? " · Run \(runner.currentIteration)/\(runner.totalIterations)"
            : ""

        let header = HStack(spacing: metrics.sectionSpacing) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(runner.runningMacroName)
                    .font(KeylooTypography.bodySemibold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Step \(runner.currentStepIndex) of \(max(1, runner.totalSteps))\(iterText)")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let abortButton = Button("Abort") {
            runner.abort()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Abort running macro")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.sectionSpacing) {
                header
                Spacer(minLength: metrics.controlSpacing)
                abortButton
            }
            VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                header
                HStack {
                    Spacer()
                    abortButton
                }
            }
        }
    }

    private var cyborgWaitContent: some View {
        let continueShortcut = preferencesStore.preferences.cyborgContinueHotkey.displayString
        let instructionText = runner.cyborgContinueOnEnter
            ? "Press Return or \(continueShortcut) to continue"
            : "Press \(continueShortcut) to continue"

        let actionButtons = HStack(spacing: metrics.controlSpacing) {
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

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HStack(alignment: .top, spacing: metrics.controlSpacing) {
                Image(systemName: "hand.raised.fill")
                    .font(KeylooTypography.controlIcon)
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)
                Text(runner.cyborgPrompt.isEmpty ? "Paused for your input" : runner.cyborgPrompt)
                    .font(KeylooTypography.calloutSemibold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    Text(instructionText)
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                    Spacer(minLength: metrics.controlSpacing)
                    actionButtons
                }
                VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                    Text(instructionText)
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        actionButtons
                    }
                }
            }
        }
    }
}
