import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

public final class FloatingHUDPanel: FloatingHostingPanel {
    private let appState: AppState
    private var hasPositioned: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: NSSize(
                width: KeylooLayoutBounds.hudIdealWidth,
                height: KeylooLayoutBounds.hudMinHeight
            ),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            sizingOptions: [.intrinsicContentSize],
            makePlaceholderContent: {
                AnyView(
                    EmptyView().frame(
                        minWidth: KeylooLayoutBounds.hudMinWidth,
                        idealWidth: KeylooLayoutBounds.hudIdealWidth,
                        minHeight: KeylooLayoutBounds.hudMinHeight
                    )
                )
            }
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
                    },
                    onOpenAccessibility: { [weak appState] in
                        appState?.permissions.openAccessibilitySettings()
                    },
                    onOpenAutomationSettings: { [weak appState] in
                        appState?.openAutomationSettingsFromNotice()
                    },
                    onDismissBrowserScopeNotice: { [weak appState] in
                        appState?.dismissBrowserScopeNotice()
                    },
                    onRepickElement: { [weak appState] failure in
                        appState?.repickFailedElement(failure)
                    },
                    onRetryFailure: { [weak appState] failure in
                        appState?.retryFailedMacro(failure)
                    },
                    onInspectFailure: { [weak appState] failure in
                        appState?.inspectFailure(failure)
                    },
                    onDismissFailure: { [weak appState] in
                        appState?.dismissRunFailure()
                    },
                    onErrorHUDHoverChanged: { [weak appState] hovering in
                        appState?.setErrorHUDHovering(hovering)
                    },
                    canRepickElement: { [weak appState] failure in
                        appState?.canRepickFailedAction(for: failure) ?? false
                    }
                )
            )
        }
        layoutHostedViewIfNeeded(resizeToFittingSize: true)
        let needsPosition = Self.shouldPositionNearTopCenter(
            hasPositioned: hasPositioned,
            frame: frame,
            visibleFrames: NSScreen.screens.map(\.visibleFrame)
        )
        if needsPosition {
            positionNearTopCenter()
        }
        orderFrontRegardless()
    }

    public nonisolated static func isFrameVisible(_ frame: NSRect, on visibleFrames: [NSRect]) -> Bool {
        guard !frame.isEmpty else { return false }
        return visibleFrames.contains { visibleFrame in
            frame.intersects(visibleFrame)
        }
    }

    public nonisolated static func shouldPositionNearTopCenter(
        hasPositioned: Bool,
        frame: NSRect,
        visibleFrames: [NSRect]
    ) -> Bool {
        !hasPositioned || !isFrameVisible(frame, on: visibleFrames)
    }

    public func isVisibleOnAnyScreen(screens: [NSScreen] = NSScreen.screens) -> Bool {
        Self.isFrameVisible(frame, on: screens.map(\.visibleFrame))
    }

    public func positionNearTopCenter() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - frame.width / 2
        let y = visible.maxY - frame.height - 28
        setFrameOrigin(NSPoint(x: x, y: y))
        hasPositioned = true
    }
}

@MainActor
private struct FloatingHUDView: View {
    @ObservedObject var recorder: MacroRecorder
    @ObservedObject var runner: MacroRunner
    @ObservedObject var preferencesStore: PreferencesStore
    @ObservedObject var feedbackStore: FeedbackStore
    let onStopRecording: @MainActor () -> Void
    let onOpenAccessibility: @MainActor () -> Void
    let onOpenAutomationSettings: @MainActor () -> Void
    let onDismissBrowserScopeNotice: @MainActor () -> Void
    let onRepickElement: @MainActor (MacroRunFailure) -> Void
    let onRetryFailure: @MainActor (MacroRunFailure) -> Void
    let onInspectFailure: @MainActor (MacroRunFailure) -> Void
    let onDismissFailure: @MainActor () -> Void
    let onErrorHUDHoverChanged: @MainActor (Bool) -> Void
    let canRepickElement: @MainActor (MacroRunFailure) -> Bool
    private var metrics = KeylooScaledMetrics()

    private var isShowingFailure: Bool {
        !recorder.isRecording && !runner.isWaitingForCyborg && !runner.isRunning && runner.lastFailure != nil
    }

    private var isShowingBrowserScopeWarning: Bool {
        !recorder.isRecording
            && !runner.isWaitingForCyborg
            && !runner.isRunning
            && runner.lastFailure == nil
            && feedbackStore.browserScopeNotice?.showsOpenSettingsButton == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            if recorder.isRecording {
                recordingContent
            } else if runner.isWaitingForCyborg {
                cyborgWaitContent
            } else if runner.isRunning {
                runningContent
            } else if let failure = runner.lastFailure {
                errorContent(failure)
            } else if let notice = feedbackStore.browserScopeNotice {
                browserScopeNoticeContent(notice)
            } else if let toast = feedbackStore.statusMessage {
                toastContent(toast)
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
                .stroke(
                    isShowingFailure
                        ? Color.keylooRecordIcon.opacity(0.65)
                        : (isShowingBrowserScopeWarning
                            ? Color.keylooStatusWarning.opacity(0.65)
                            : Color.white.opacity(0.22)),
                    lineWidth: (isShowingFailure || isShowingBrowserScopeWarning) ? 1.2 : 0.8
                )
        )
    }

    private func browserScopeNoticeContent(_ notice: BrowserScopeNotice) -> some View {
        VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HStack(alignment: .top, spacing: metrics.sectionSpacing) {
                Image(
                    systemName: notice.showsOpenSettingsButton
                        ? "exclamationmark.triangle.fill"
                        : "info.circle.fill"
                )
                .font(KeylooTypography.bannerIcon)
                .foregroundColor(
                    notice.showsOpenSettingsButton
                        ? Color.keylooStatusWarning
                        : KeylooTheme.accentText
                )
                .padding(.top, 1)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(KeylooTypography.bodySemibold)
                        .lineLimit(1)
                    Text(notice.message)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: metrics.compactSpacing) {
                Spacer(minLength: 0)
                if notice.showsOpenSettingsButton {
                    Button("Open Settings") {
                        onOpenAutomationSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KeylooTheme.accentFill)
                    .controlSize(.small)
                    .accessibilityLabel("Open macOS Automation Settings")
                }
                Button("Dismiss") {
                    onDismissBrowserScopeNotice()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Dismiss browser scope notice")
            }
        }
    }

    private func errorContent(_ failure: MacroRunFailure) -> some View {
        let stepBadge = failure.failedStepIndex.map { "Step \($0) failed" } ?? "Macro failed"
        let showRepick = canRepickElement(failure)

        let actionButtons = HStack(spacing: metrics.compactSpacing) {
            if failure.errorKind == .accessibilityPermissionMissing {
                Button("Open Accessibility") {
                    onOpenAccessibility()
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)

                Button("Retry") {
                    onRetryFailure(failure)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if showRepick {
                Button("Re-pick Element") {
                    onRepickElement(failure)
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)

                Button("Inspect") {
                    onInspectFailure(failure)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Retry") {
                    onRetryFailure(failure)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Retry") {
                    onRetryFailure(failure)
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)

                Button("Inspect") {
                    onInspectFailure(failure)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button("Dismiss") {
                onDismissFailure()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Dismiss macro error")
        }

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HStack(alignment: .top, spacing: metrics.sectionSpacing) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(Color.keylooRecordIcon)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: metrics.compactSpacing) {
                        Text(failure.macroName)
                            .font(KeylooTypography.bodySemibold)
                            .lineLimit(1)
                        Text(stepBadge)
                            .font(KeylooTypography.footnoteSemibold)
                            .foregroundColor(KeylooTheme.recordText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(KeylooTheme.destructiveSubtleFill))
                    }
                    Text(failure.message)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack {
                Spacer(minLength: 0)
                actionButtons
            }
        }
        .onHover { hovering in
            onErrorHUDHoverChanged(hovering)
        }
    }

    private func toastContent(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(KeylooTypography.controlIcon)
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
            Text(message)
                .font(KeylooTypography.calloutMedium)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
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
        let iterText =
            runner.totalIterations > 1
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
        let instructionText =
            runner.cyborgContinueOnEnter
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
