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
            sizingOptions: [],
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
                    recordingStore: appState.recordingStore,
                    libraryStore: appState.libraryStore,
                    runner: appState.runner,
                    preferencesStore: appState.preferencesStore,
                    feedbackStore: appState.feedbackStore,
                    onStopRecording: { [weak appState] in
                        appState?.stopRecording()
                    },
                    onDiscardRecording: { [weak appState] in
                        appState?.discardRecording()
                    },
                    onCancelElementPicking: { [weak appState] in
                        appState?.cancelElementPicking()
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
                    canRepickElement: { [weak appState] failure in
                        appState?.canRepickFailedAction(for: failure) ?? false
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
                    onContentSizeChanged: { [weak self] size in
                        self?.handleContentSizeChanged(size)
                    },
                    maxPanelHeight: { [weak self] in
                        KeylooLayoutBounds.hudMaxHeight(for: self?.activeVisibleFrame?.height ?? 0)
                    }
                )
            )
        }
        let rawFittingSize = hostedFittingSize
        let fittingSize: NSSize
        if rawFittingSize.width > 0 && rawFittingSize.height > 0 {
            fittingSize = Self.clampedContentSize(rawFittingSize, within: activeVisibleFrame)
        } else {
            fittingSize = .zero
        }
        let needsPosition = Self.shouldPositionNearTopCenter(
            hasPositioned: hasPositioned,
            frame: frame,
            visibleFrames: NSScreen.screens.map(\.visibleFrame)
        )
        if needsPosition {
            if fittingSize.width > 0 && fittingSize.height > 0 {
                setContentSize(fittingSize)
            }
            positionNearTopCenter()
        } else if fittingSize.width > 0 && fittingSize.height > 0 {
            resizeKeepingTopAnchored(to: fittingSize)
        }
        orderFrontRegardless()
    }

    private var activeVisibleFrame: NSRect? {
        (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    }

    private func handleContentSizeChanged(_ size: CGSize) {
        guard isContentMounted, size.width > 0, size.height > 0 else { return }
        let targetSize = Self.clampedContentSize(
            NSSize(width: size.width, height: size.height),
            within: activeVisibleFrame
        )
        Task { @MainActor [weak self] in
            self?.resizeKeepingTopAnchored(to: targetSize)
        }
    }

    private func resizeKeepingTopAnchored(to newSize: NSSize) {
        guard newSize.width > 0, newSize.height > 0 else { return }
        let updatedFrame = Self.topAnchoredFrame(from: frame, to: newSize, within: activeVisibleFrame)
        let widthChanged = abs(updatedFrame.width - frame.width) > 0.5
        let heightChanged = abs(updatedFrame.height - frame.height) > 0.5
        let originChanged =
            abs(updatedFrame.origin.x - frame.origin.x) > 0.5
            || abs(updatedFrame.origin.y - frame.origin.y) > 0.5
        guard widthChanged || heightChanged || originChanged else { return }
        setFrame(updatedFrame, display: true)
    }

    public nonisolated static func clampedContentSize(
        _ size: NSSize,
        within visibleFrame: NSRect? = nil
    ) -> NSSize {
        let width = min(max(ceil(size.width), KeylooLayoutBounds.hudMinWidth), KeylooLayoutBounds.hudMaxWidth)
        let rawHeight = max(1, ceil(size.height))
        let height: CGFloat
        if let visible = visibleFrame, !visible.isEmpty {
            height = min(rawHeight, KeylooLayoutBounds.hudMaxHeight(for: visible.height))
        } else {
            height = rawHeight
        }
        return NSSize(width: width, height: height)
    }

    public nonisolated static func topAnchoredFrame(
        from currentFrame: NSRect,
        to newSize: NSSize,
        within visibleFrame: NSRect? = nil
    ) -> NSRect {
        let clampedWidth = max(1, ceil(newSize.width))
        var clampedHeight = max(1, ceil(newSize.height))
        if let visible = visibleFrame, !visible.isEmpty {
            clampedHeight = min(clampedHeight, KeylooLayoutBounds.hudMaxHeight(for: visible.height))
        }
        var originX = round(currentFrame.midX - clampedWidth / 2)
        var originY = round(currentFrame.maxY - clampedHeight)

        if let visible = visibleFrame, !visible.isEmpty {
            let maxX = max(visible.minX, visible.maxX - clampedWidth)
            originX = min(max(originX, visible.minX), maxX)
            if clampedHeight <= visible.height {
                let maxY = visible.maxY - clampedHeight
                originY = min(max(originY, visible.minY), maxY)
            } else {
                originY = visible.minY
            }
        }

        return NSRect(x: originX, y: originY, width: clampedWidth, height: clampedHeight)
    }

    public nonisolated static func recordingTargetLabel(
        for target: RecordingTarget?,
        macros: [Macro]
    ) -> String {
        switch target {
        case .appendToMacro(let macroID):
            if let macro = macros.first(where: { $0.id == macroID }) {
                let trimmed = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = trimmed.isEmpty ? "Untitled Macro" : trimmed
                return "Appending to \(displayName)"
            }
            return "New Macro"
        case .newMacro, .none:
            return "New Macro"
        }
    }

    public nonisolated static func failureStepSubtitle(for failure: MacroRunFailure) -> String {
        let summary = failure.failedActionSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSummary = summary.map { !$0.isEmpty } ?? false

        if let stepIndex = failure.failedStepIndex {
            let stepPart: String
            if let totalSteps = failure.totalSteps, totalSteps >= stepIndex {
                stepPart = "Step \(stepIndex) of \(totalSteps)"
            } else {
                stepPart = "Step \(stepIndex)"
            }
            if hasSummary, let summary {
                return "\(stepPart) · \(summary)"
            }
            return "\(stepPart) failed"
        }

        if hasSummary, let summary {
            return summary
        }
        return "Macro failed"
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

    public func positionNearTopCenter() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let x = round(visible.midX - frame.width / 2)
        let y = round(visible.maxY - frame.height - 28)
        setFrameOrigin(NSPoint(x: x, y: y))
        hasPositioned = true
    }
}

private struct HUDContentSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

@MainActor
private struct FloatingHUDView: View {
    @ObservedObject var recorder: MacroRecorder
    @ObservedObject var recordingStore: RecordingStore
    @ObservedObject var libraryStore: MacroLibraryStore
    @ObservedObject var runner: MacroRunner
    @ObservedObject var preferencesStore: PreferencesStore
    @ObservedObject var feedbackStore: FeedbackStore
    let onStopRecording: @MainActor () -> Void
    let onDiscardRecording: @MainActor () -> Void
    let onCancelElementPicking: @MainActor () -> Void
    let onOpenAccessibility: @MainActor () -> Void
    let onOpenAutomationSettings: @MainActor () -> Void
    let onDismissBrowserScopeNotice: @MainActor () -> Void
    let canRepickElement: @MainActor (MacroRunFailure) -> Bool
    let onRepickElement: @MainActor (MacroRunFailure) -> Void
    let onRetryFailure: @MainActor (MacroRunFailure) -> Void
    let onInspectFailure: @MainActor (MacroRunFailure) -> Void
    let onDismissFailure: @MainActor () -> Void
    let onErrorHUDHoverChanged: @MainActor (Bool) -> Void
    let onContentSizeChanged: @MainActor (CGSize) -> Void
    let maxPanelHeight: @MainActor () -> CGFloat
    @State private var isHoveringErrorHUD: Bool = false
    var metrics = KeylooScaledMetrics()

    private var isShowingFailure: Bool {
        !recorder.isRecording
            && !recorder.isPickingElement
            && !runner.isWaitingForCyborg
            && !runner.isRunning
            && runner.lastFailure != nil
    }

    private var isShowingBrowserScopeWarning: Bool {
        !recorder.isRecording
            && !recorder.isPickingElement
            && !runner.isWaitingForCyborg
            && !runner.isRunning
            && runner.lastFailure == nil
            && feedbackStore.browserScopeNotice?.showsOpenSettingsButton == true
    }

    private var isShowingEmphasizedBorder: Bool {
        isShowingFailure || isShowingBrowserScopeWarning
    }

    private var surfaceBorderColor: Color? {
        if isShowingFailure {
            return KeylooTheme.recordIcon
        }
        if isShowingBrowserScopeWarning {
            return KeylooTheme.statusWarning
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            if recorder.isRecording {
                recordingContent
            } else if recorder.isPickingElement {
                pickingElementContent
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
        .padding(.vertical, 14)
        .frame(
            minWidth: KeylooLayoutBounds.hudMinWidth,
            idealWidth: KeylooLayoutBounds.hudIdealWidth,
            maxWidth: KeylooLayoutBounds.hudMaxWidth,
            maxHeight: maxPanelHeight(),
            alignment: .leading
        )
        .keylooFloatingPanelSurface(
            borderColor: surfaceBorderColor,
            isEmphasized: isShowingEmphasizedBorder,
            lineWidth: isShowingEmphasizedBorder ? 1.2 : 0.8
        )
        .background(
            GeometryReader { proxy in
                Color.clear
                    .preference(key: HUDContentSizePreferenceKey.self, value: proxy.size)
            }
        )
        .onPreferenceChange(HUDContentSizePreferenceKey.self) { size in
            onContentSizeChanged(size)
        }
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
                        ? KeylooTheme.statusWarning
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
        let stepSubtitle = FloatingHUDPanel.failureStepSubtitle(for: failure)
        let showRepickButton = canRepickElement(failure)
        let hoverHint = Text(isHoveringErrorHUD ? "Kept open while hovering" : "Hover to keep open")
            .font(KeylooTypography.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)

        let actionButtons = HStack(spacing: metrics.compactSpacing) {
            Button("Dismiss") {
                onDismissFailure()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Dismiss macro error")

            if failure.errorKind == .accessibilityPermissionMissing {
                Button("Open Settings") {
                    onOpenAccessibility()
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)
                .accessibilityLabel("Open Accessibility Settings")
            } else {
                if showRepickButton {
                    Button("Re-pick Element") {
                        onRepickElement(failure)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Re-pick click element for \(failure.macroName)")
                }

                Button("Open Macro") {
                    onInspectFailure(failure)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Open \(failure.macroName) in editor")

                Button("Retry") {
                    onRetryFailure(failure)
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)
                .accessibilityLabel("Retry \(failure.macroName)")
            }
        }

        let messageText = Text(failure.message)
            .font(KeylooTypography.callout)
            .foregroundColor(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 30)
        let maxMessageHeight = max(KeylooLayoutBounds.hudMinHeight, maxPanelHeight() - 128)

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HStack(alignment: .top, spacing: metrics.sectionSpacing) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(KeylooTheme.recordIcon)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.macroName)
                        .font(KeylooTypography.bodySemibold)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(stepSubtitle)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            ViewThatFits(in: .vertical) {
                messageText
                ScrollView {
                    messageText
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: maxMessageHeight)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    hoverHint
                    Spacer(minLength: metrics.compactSpacing)
                    actionButtons
                }
                VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                    hoverHint
                    HStack {
                        Spacer(minLength: 0)
                        actionButtons
                    }
                }
            }
            .padding(.top, 2)
        }
        .onHover { hovering in
            isHoveringErrorHUD = hovering
            onErrorHUDHoverChanged(hovering)
        }
        .onDisappear {
            isHoveringErrorHUD = false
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
        let targetLabel = FloatingHUDPanel.recordingTargetLabel(
            for: recordingStore.activeTarget,
            macros: libraryStore.macros
        )
        let header = HStack(spacing: metrics.sectionSpacing) {
            Circle()
                .fill(KeylooTheme.recordFill)
                .frame(width: metrics.recordingDotSize, height: metrics.recordingDotSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording · \(targetLabel)")
                    .font(KeylooTypography.bodySemibold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(recorder.liveActionCount) step(s) captured · Esc × 2 to discard")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let actionButtons = HStack(spacing: metrics.compactSpacing) {
            Button("Discard") {
                onDiscardRecording()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Discard recorded steps")

            Button("Stop & Save") {
                onStopRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(KeylooTheme.recordFill)
            .controlSize(.small)
            .accessibilityLabel("Stop and save recording")
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.sectionSpacing) {
                header
                Spacer(minLength: metrics.controlSpacing)
                actionButtons
            }
            VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                header
                HStack {
                    Spacer()
                    actionButtons
                }
            }
        }
    }

    private var pickingElementContent: some View {
        let header = HStack(spacing: metrics.sectionSpacing) {
            Image(systemName: "scope")
                .font(KeylooTypography.controlIcon)
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Picking UI Element")
                    .font(KeylooTypography.bodySemibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Click a target element · Esc × 2 to cancel")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let cancelButton = Button("Cancel") {
            onCancelElementPicking()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Cancel element picking")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.sectionSpacing) {
                header
                Spacer(minLength: metrics.controlSpacing)
                cancelButton
            }
            VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                header
                HStack {
                    Spacer()
                    cancelButton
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

        let promptText = Text(runner.cyborgPrompt.isEmpty ? "Paused for your input" : runner.cyborgPrompt)
            .font(KeylooTypography.calloutSemibold)
            .fixedSize(horizontal: false, vertical: true)
        let maxPromptHeight = max(KeylooLayoutBounds.hudMinHeight, maxPanelHeight() - 104)

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HStack(alignment: .top, spacing: metrics.controlSpacing) {
                Image(systemName: "hand.raised.fill")
                    .font(KeylooTypography.controlIcon)
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    promptText
                    ScrollView {
                        promptText
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: maxPromptHeight)
                }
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
