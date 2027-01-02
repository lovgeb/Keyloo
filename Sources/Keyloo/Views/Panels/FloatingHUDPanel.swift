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

public enum HUDActionRole: Equatable, Sendable {
    case secondary
    case primary
}

public struct HUDActionDescriptor: Equatable, Sendable {
    public let title: String
    public let role: HUDActionRole
    public let accessibilityLabel: String
    public let isDestructive: Bool

    public init(
        title: String,
        role: HUDActionRole,
        accessibilityLabel: String,
        isDestructive: Bool = false
    ) {
        self.title = title
        self.role = role
        self.accessibilityLabel = accessibilityLabel
        self.isDestructive = isDestructive
    }
}

/// Shared layout tokens and macOS HIG action-ordering helpers for `FloatingHUDPanel`.
public enum FloatingHUDLayout {
    public static let iconTypographyRole: KeylooTypographyRole = .bannerIcon

    /// Places all secondary/dismiss actions to the left of prominent primary actions
    /// while preserving relative order within each group.
    public static func orderedActions(_ actions: [HUDActionDescriptor]) -> [HUDActionDescriptor] {
        let secondary = actions.filter { $0.role == .secondary }
        let primary = actions.filter { $0.role == .primary }
        return secondary + primary
    }

    public static func browserScopeNoticeActions(
        showsOpenSettingsButton: Bool
    ) -> [HUDActionDescriptor] {
        var actions = [
            HUDActionDescriptor(
                title: "Dismiss",
                role: .secondary,
                accessibilityLabel: "Dismiss browser scope notice"
            )
        ]
        if showsOpenSettingsButton {
            actions.append(
                HUDActionDescriptor(
                    title: "Open Settings",
                    role: .primary,
                    accessibilityLabel: "Open macOS Automation Settings"
                )
            )
        }
        return orderedActions(actions)
    }

    public static func errorActions(for failure: MacroRunFailure) -> [HUDActionDescriptor] {
        var actions = [
            HUDActionDescriptor(
                title: "Dismiss",
                role: .secondary,
                accessibilityLabel: "Dismiss macro error"
            )
        ]
        if failure.errorKind == .accessibilityPermissionMissing {
            actions.append(
                HUDActionDescriptor(
                    title: "Open Settings",
                    role: .primary,
                    accessibilityLabel: "Open Accessibility Settings"
                )
            )
        } else {
            actions.append(
                HUDActionDescriptor(
                    title: "Open Macro",
                    role: .secondary,
                    accessibilityLabel: "Open \(failure.macroName) in editor"
                )
            )
            actions.append(
                HUDActionDescriptor(
                    title: "Retry",
                    role: .primary,
                    accessibilityLabel: "Retry \(failure.macroName)"
                )
            )
        }
        return orderedActions(actions)
    }

    public static func cyborgWaitActions(continueShortcut: String) -> [HUDActionDescriptor] {
        orderedActions([
            HUDActionDescriptor(
                title: "Abort",
                role: .secondary,
                accessibilityLabel: "Abort running macro"
            ),
            HUDActionDescriptor(
                title: "Continue",
                role: .primary,
                accessibilityLabel: "Continue macro (\(continueShortcut))"
            )
        ])
    }
}

private struct HUDContentSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

@MainActor
private struct HUDActionItem: Identifiable {
    let descriptor: HUDActionDescriptor
    let handler: @MainActor () -> Void

    var id: String { descriptor.title }
}

@MainActor
private struct HUDContentLayout<Leading: View, Content: View>: View {
    let leadingAlignment: VerticalAlignment
    let leading: Leading
    let content: Content
    var metrics = KeylooScaledMetrics()

    init(
        leadingAlignment: VerticalAlignment = .top,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder content: () -> Content
    ) {
        self.leadingAlignment = leadingAlignment
        self.leading = leading()
        self.content = content()
    }

    var body: some View {
        HStack(alignment: leadingAlignment, spacing: metrics.sectionSpacing) {
            leading
            VStack(alignment: .leading, spacing: metrics.controlSpacing) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
private struct HUDActionRow<LeadingNote: View>: View {
    let actions: [HUDActionItem]
    let leadingNote: LeadingNote
    var metrics = KeylooScaledMetrics()

    init(
        actions: [HUDActionItem],
        @ViewBuilder leadingNote: () -> LeadingNote
    ) {
        self.actions = actions
        self.leadingNote = leadingNote()
    }

    private var orderedActionItems: [HUDActionItem] {
        let secondary = actions.filter { $0.descriptor.role == .secondary }
        let primary = actions.filter { $0.descriptor.role == .primary }
        return secondary + primary
    }

    private var buttonsStack: some View {
        HStack(spacing: metrics.compactSpacing) {
            ForEach(orderedActionItems) { item in
                actionButton(for: item)
            }
        }
    }

    @ViewBuilder
    private func actionButton(for item: HUDActionItem) -> some View {
        if item.descriptor.role == .primary {
            Button(item.descriptor.title) {
                item.handler()
            }
            .buttonStyle(.borderedProminent)
            .tint(item.descriptor.isDestructive ? KeylooTheme.recordFill : KeylooTheme.accentFill)
            .controlSize(.small)
            .accessibilityLabel(item.descriptor.accessibilityLabel)
        } else {
            Button(item.descriptor.title) {
                item.handler()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(item.descriptor.accessibilityLabel)
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.controlSpacing) {
                leadingNote
                Spacer(minLength: metrics.compactSpacing)
                buttonsStack
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                leadingNote
                HStack {
                    Spacer(minLength: 0)
                    buttonsStack
                }
            }
        }
    }
}

extension HUDActionRow where LeadingNote == EmptyView {
    init(actions: [HUDActionItem]) {
        self.init(actions: actions) { EmptyView() }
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
    let onRetryFailure: @MainActor (MacroRunFailure) -> Void
    let onInspectFailure: @MainActor (MacroRunFailure) -> Void
    let onDismissFailure: @MainActor () -> Void
    let onErrorHUDHoverChanged: @MainActor (Bool) -> Void
    let onContentSizeChanged: @MainActor (CGSize) -> Void
    let maxPanelHeight: @MainActor () -> CGFloat
    @State private var isHoveringErrorHUD: Bool = false
    var metrics = KeylooScaledMetrics()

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
            isEmphasized: isShowingEmphasizedBorder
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
        let descriptors = FloatingHUDLayout.browserScopeNoticeActions(
            showsOpenSettingsButton: notice.showsOpenSettingsButton
        )
        let actionItems = descriptors.map { descriptor in
            HUDActionItem(descriptor: descriptor) {
                if descriptor.role == .primary {
                    onOpenAutomationSettings()
                } else {
                    onDismissBrowserScopeNotice()
                }
            }
        }

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HUDContentLayout(
                leading: {
                    Image(
                        systemName: notice.showsOpenSettingsButton
                            ? "exclamationmark.triangle.fill"
                            : "info.circle.fill"
                    )
                    .font(KeylooTypography.font(for: FloatingHUDLayout.iconTypographyRole))
                    .foregroundColor(
                        notice.showsOpenSettingsButton
                            ? KeylooTheme.statusWarning
                            : KeylooTheme.accentText
                    )
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                },
                content: {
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
                }
            )

            HUDActionRow(actions: actionItems)
        }
    }

    private func errorContent(_ failure: MacroRunFailure) -> some View {
        let stepSubtitle = FloatingHUDPanel.failureStepSubtitle(for: failure)
        let hoverHint = Text(isHoveringErrorHUD ? "Kept open while hovering" : "Hover to keep open")
            .font(KeylooTypography.caption)
            .foregroundColor(.secondary)
            .lineLimit(1)

        let descriptors = FloatingHUDLayout.errorActions(for: failure)
        let actionItems = descriptors.map { descriptor in
            HUDActionItem(descriptor: descriptor) {
                switch descriptor.title {
                case "Dismiss":
                    onDismissFailure()
                case "Open Settings":
                    onOpenAccessibility()
                case "Open Macro":
                    onInspectFailure(failure)
                case "Retry":
                    onRetryFailure(failure)
                default:
                    break
                }
            }
        }

        let messageText = Text(failure.message)
            .font(KeylooTypography.callout)
            .foregroundColor(.primary)
            .fixedSize(horizontal: false, vertical: true)
        let maxMessageHeight = max(KeylooLayoutBounds.hudMinHeight, maxPanelHeight() - 128)

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HUDContentLayout(
                leading: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(KeylooTypography.font(for: FloatingHUDLayout.iconTypographyRole))
                        .foregroundColor(KeylooTheme.recordIcon)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                },
                content: {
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

                    ViewThatFits(in: .vertical) {
                        messageText
                        ScrollView {
                            messageText
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: maxMessageHeight)
                    }
                }
            )

            HUDActionRow(actions: actionItems) {
                hoverHint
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
        HUDContentLayout(
            leadingAlignment: .center,
            leading: {
                Image(systemName: "info.circle.fill")
                    .font(KeylooTypography.font(for: FloatingHUDLayout.iconTypographyRole))
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)
            },
            content: {
                Text(message)
                    .font(KeylooTypography.calloutMedium)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        )
    }

    private var recordingContent: some View {
        let header = HStack(spacing: metrics.sectionSpacing) {
            Circle()
                .fill(KeylooTheme.recordFill)
                .frame(width: metrics.recordingDotSize, height: metrics.recordingDotSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording Macro")
                    .font(KeylooTypography.bodySemibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(FloatingPanelChrome.stepCountLabel(recorder.liveActionCount)) captured")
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

        let descriptors = FloatingHUDLayout.cyborgWaitActions(continueShortcut: continueShortcut)
        let actionItems = descriptors.map { descriptor in
            HUDActionItem(descriptor: descriptor) {
                if descriptor.role == .primary {
                    runner.resumeCyborgWait()
                } else {
                    runner.abort()
                }
            }
        }

        let promptText = Text(runner.cyborgPrompt.isEmpty ? "Paused for your input" : runner.cyborgPrompt)
            .font(KeylooTypography.calloutSemibold)
            .fixedSize(horizontal: false, vertical: true)
        let maxPromptHeight = max(KeylooLayoutBounds.hudMinHeight, maxPanelHeight() - 104)

        return VStack(alignment: .leading, spacing: metrics.controlSpacing) {
            HUDContentLayout(
                leading: {
                    Image(systemName: "hand.raised.fill")
                        .font(KeylooTypography.font(for: FloatingHUDLayout.iconTypographyRole))
                        .foregroundColor(KeylooTheme.accentText)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                },
                content: {
                    ViewThatFits(in: .vertical) {
                        promptText
                        ScrollView {
                            promptText
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: maxPromptHeight)
                    }
                }
            )

            HUDActionRow(actions: actionItems) {
                Text(instructionText)
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
