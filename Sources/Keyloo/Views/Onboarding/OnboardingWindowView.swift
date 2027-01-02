import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

/// Discrete steps in Keyloo's guided first-launch onboarding flow.
public enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
    case welcome = 0
    case accessibility = 1
    case ready = 2

    public var id: Int { rawValue }

    public var stepNumber: Int { rawValue + 1 }

    public var title: String {
        switch self {
        case .welcome:
            return "Welcome"
        case .accessibility:
            return "Accessibility"
        case .ready:
            return "Ready"
        }
    }
}

/// Observable navigation state for the onboarding window so reopening resets cleanly to Step 1.
@MainActor
public final class OnboardingFlowState: ObservableObject {
    @Published public var currentStep: OnboardingStep

    public init(initialStep: OnboardingStep = .welcome) {
        self.currentStep = initialStep
    }

    public func reset() {
        currentStep = .welcome
    }
}

/// Native 3-step SwiftUI onboarding view guiding first-time users through menu bar presence,
/// default global hotkeys, live Accessibility permission setup, and Launch at Login.
@MainActor
public struct OnboardingWindowView: View {
    private let appState: AppState
    @ObservedObject private var flowState: OnboardingFlowState
    @ObservedObject private var permissions: PermissionsManager
    @ObservedObject private var preferencesStore: PreferencesStore
    private let onOpenEditor: () -> Void
    private let onStayInMenuBar: () -> Void
    private var metrics = KeylooScaledMetrics()

    public init(
        appState: AppState,
        flowState: OnboardingFlowState,
        onOpenEditor: @escaping () -> Void,
        onStayInMenuBar: @escaping () -> Void
    ) {
        self.appState = appState
        self._flowState = ObservedObject(wrappedValue: flowState)
        self._permissions = ObservedObject(wrappedValue: appState.permissions)
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
        self.onOpenEditor = onOpenEditor
        self.onStayInMenuBar = onStayInMenuBar
    }

    public var body: some View {
        VStack(spacing: 0) {
            stepHeader
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch flowState.currentStep {
                    case .welcome:
                        welcomeStep
                    case .accessibility:
                        accessibilityStep
                    case .ready:
                        readyStep
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footerBar
        }
        .frame(
            minWidth: KeylooLayoutBounds.onboardingMinSize.width,
            idealWidth: KeylooLayoutBounds.onboardingIdealSize.width,
            maxWidth: .infinity,
            minHeight: KeylooLayoutBounds.onboardingMinSize.height,
            idealHeight: KeylooLayoutBounds.onboardingIdealSize.height,
            maxHeight: .infinity
        )
        .onAppear {
            appState.refreshLoginItemStatus()
            permissions.refresh()
        }
        .onChange(of: permissions.isAccessibilityTrusted) { trusted in
            if trusted && flowState.currentStep == .accessibility {
                AccessibilityAnnouncer.shared.announce(
                    "Accessibility permission granted. Global hotkeys and recording are now active.",
                    priority: .medium
                )
            }
        }
    }

    // MARK: - Step Indicator Header

    private var stepHeader: some View {
        HStack(spacing: metrics.sectionSpacing) {
            ForEach(OnboardingStep.allCases) { step in
                stepPill(for: step)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: NSColor.windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Onboarding steps")
    }

    private func stepPill(for step: OnboardingStep) -> some View {
        let isCurrent = flowState.currentStep == step
        let isCompleted = step.rawValue < flowState.currentStep.rawValue

        return Button {
            flowState.currentStep = step
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(
                            isCurrent
                                ? KeylooTheme.accentFill
                                : (isCompleted ? KeylooTheme.successSubtleFill : Color(nsColor: NSColor.separatorColor))
                        )
                        .frame(width: metrics.stepBadgeSize, height: metrics.stepBadgeSize)

                    if isCompleted {
                        Image(systemName: "checkmark")
                            .font(KeylooTypography.smallIconSemibold)
                            .foregroundColor(KeylooTheme.successText)
                    } else {
                        Text("\(step.stepNumber)")
                            .font(KeylooTypography.footnoteRoundedBold)
                            .foregroundColor(isCurrent ? KeylooTheme.onAccentText : .secondary)
                    }
                }
                .accessibilityHidden(true)

                Text(step.title)
                    .font(isCurrent ? KeylooTypography.calloutSemibold : KeylooTypography.callout)
                    .foregroundColor(isCurrent ? .primary : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                    .fill(isCurrent ? KeylooTheme.accentSubtleFill : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(step.stepNumber) of \(OnboardingStep.allCases.count): \(step.title)")
        .accessibilityValue(isCurrent ? "Current step" : (isCompleted ? "Completed" : "Upcoming"))
    }

    // MARK: - Step 1: Welcome & Hotkeys

    private var welcomeStep: some View {
        let quickLauncherHotkey =
            preferencesStore.preferences.quickLauncherHotkey ?? KeylooPreferences.defaultQuickLauncherHotkey
        let quickRecordHotkey =
            preferencesStore.preferences.quickRecordHotkey ?? KeylooPreferences.defaultQuickRecordHotkey

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.card, style: .continuous)
                        .fill(KeylooTheme.accentSubtleFill)
                        .frame(width: 48, height: 48)
                    Image(systemName: "command.square.fill")
                        .font(KeylooTypography.emptyStateIcon)
                        .foregroundColor(KeylooTheme.accentText)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    SectionHeading("Welcome to Keyloo", font: KeylooTypography.emptyStateTitle, level: .h1)
                    Text("Fast, private macOS macros and keyboard shortcuts—always ready in your menu bar.")
                        .font(KeylooTypography.body)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "menubar.arrow.up.rectangle")
                        .font(KeylooTypography.cardIcon)
                        .foregroundColor(KeylooTheme.accentText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeading("Lives in Your Menu Bar", font: KeylooTypography.sectionHeader, level: .h2)
                        Text(
                            "Look for the Keyloo icon in the top-right macOS menu bar. "
                                + "When you close the editor window, Keyloo stays running quietly "
                                + "in the background so your hotkeys work anywhere."
                        )
                        .font(KeylooTypography.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .keylooCardSurface()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Default Global Hotkeys", font: KeylooTypography.sectionHeader, level: .h2)

                hotkeyHighlightRow(
                    title: "Quick Launcher",
                    subtitle: "Search and run any macro from anywhere on macOS.",
                    keystroke: quickLauncherHotkey
                )

                Divider()

                hotkeyHighlightRow(
                    title: "Quick Record / Stop",
                    subtitle: "Record keystrokes, clicks, and app switches into a new macro.",
                    keystroke: quickRecordHotkey
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .keylooCardSurface()
        }
    }

    private func hotkeyHighlightRow(title: String, subtitle: String, keystroke: Keystroke) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(KeylooTypography.bodySemibold)
                    Text(subtitle)
                        .font(KeylooTypography.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                KeycapBadge(keystroke.displayString, size: .regular, style: .standard)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(KeylooTypography.bodySemibold)
                Text(subtitle)
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                KeycapBadge(keystroke.displayString, size: .regular, style: .standard)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), shortcut \(keystroke.displayString). \(subtitle)")
    }

    // MARK: - Step 2: Accessibility Permission

    private var accessibilityStep: some View {
        let isTrusted = permissions.isAccessibilityTrusted

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeading("Enable Accessibility Permission", font: KeylooTypography.emptyStateTitle, level: .h1)
                Text(
                    "macOS requires Accessibility access so Keyloo can listen for global hotkeys, "
                        + "record actions, and run UI steps. Everything stays 100% local on your Mac."
                )
                .font(KeylooTypography.body)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 14) {
                Image(systemName: isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(KeylooTypography.cardIcon)
                    .foregroundColor(isTrusted ? KeylooTheme.statusSuccess : KeylooTheme.statusWarning)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            SectionHeading("Accessibility Access", font: KeylooTypography.sectionHeader, level: .h2)
                            StatusBadge(isTrusted ? "Granted" : "Not Granted", tone: isTrusted ? .success : .warning)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            SectionHeading("Accessibility Access", font: KeylooTypography.sectionHeader, level: .h2)
                            StatusBadge(isTrusted ? "Granted" : "Not Granted", tone: isTrusted ? .success : .warning)
                        }
                    }

                    Text(
                        isTrusted
                            ? "Accessibility permission is active. Global hotkeys and macro recording "
                                + "work immediately with no restart required."
                            : "Click Grant Access to trigger the macOS prompt, or Open Settings to enable "
                                + "Keyloo under Privacy & Security → Accessibility. Status updates automatically."
                    )
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            accessibilityActionButtons(isTrusted: isTrusted)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            accessibilityActionButtons(isTrusted: isTrusted)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .keylooCardSurface(
                fill: isTrusted ? KeylooTheme.successSubtleFill : Color(nsColor: NSColor.controlBackgroundColor),
                borderColor: isTrusted ? KeylooTheme.statusSuccess.opacity(0.5) : nil
            )

            if !isTrusted {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(KeylooTypography.rowIcon)
                        .foregroundColor(.secondary)
                        .accessibilityHidden(true)
                    Text(
                        "You can skip this step for now and still create, edit, import, or export macros. "
                            + "Global hotkeys and recording will stay paused until Accessibility permission "
                            + "is granted."
                    )
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .keylooCardSurface()
            }
        }
    }

    @ViewBuilder
    private func accessibilityActionButtons(isTrusted: Bool) -> some View {
        if !isTrusted {
            Button("Grant Access") {
                permissions.requestAccessibilityPrompt()
            }
            .buttonStyle(.borderedProminent)
        }
        Button("Open Settings") {
            permissions.openAccessibilitySettings()
        }
        .buttonStyle(.bordered)
    }

    // MARK: - Step 3: Ready to Automate

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.card, style: .continuous)
                        .fill(KeylooTheme.successSubtleFill)
                        .frame(width: 48, height: 48)
                    Image(systemName: "sparkles")
                        .font(KeylooTypography.emptyStateIcon)
                        .foregroundColor(KeylooTheme.successText)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    SectionHeading("Ready to Automate", font: KeylooTypography.emptyStateTitle, level: .h1)
                    Text(
                        "Open the editor to build or record your first macro, or keep Keyloo "
                            + "tucked away in your menu bar."
                    )
                    .font(KeylooTypography.body)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    "Launch Keyloo at login",
                    isOn: Binding(
                        get: { preferencesStore.preferences.launchAtLogin },
                        set: { appState.setLaunchAtLogin($0) }
                    )
                )
                .font(KeylooTypography.bodySemibold)

                Text("Automatically start Keyloo in your menu bar when you sign in to macOS.")
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                loginItemStatusNotice
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .keylooCardSurface()

            if !permissions.isAccessibilityTrusted {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(KeylooTypography.rowIcon)
                        .foregroundColor(KeylooTheme.statusWarning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Accessibility permission is still off")
                            .font(KeylooTypography.calloutSemibold)
                            .foregroundColor(KeylooTheme.warningText)
                        Text(
                            "Global hotkeys and recording will stay paused until you grant access. "
                                + "You can enable it anytime from the warning item in the Keyloo menu bar icon."
                        )
                        .font(KeylooTypography.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        Button("Back to Permission Setup") {
                            flowState.currentStep = .accessibility
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .keylooCardSurface(fill: KeylooTheme.warningSubtleFill)
            }
        }
    }

    @ViewBuilder
    private var loginItemStatusNotice: some View {
        switch preferencesStore.loginItemState {
        case .requiresApproval:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.smallIcon)
                    .foregroundColor(KeylooTheme.warningText)
                    .accessibilityHidden(true)
                Text("Approval required in System Settings → Login Items.")
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open Login Items") {
                    appState.openLoginItemsSettings()
                }
                .controlSize(.small)
            }
        case .unavailable(let reason):
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(KeylooTypography.smallIcon)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                Text(reason)
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Open Login Items") {
                    appState.openLoginItemsSettings()
                }
                .controlSize(.small)
            }
        case .disabled, .enabled:
            EmptyView()
        }
    }

    // MARK: - Footer Navigation Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            if flowState.currentStep != .welcome {
                Button("Back") {
                    goToPreviousStep()
                }
                .buttonStyle(.bordered)
            }

            Spacer()

            switch flowState.currentStep {
            case .welcome:
                Button("Continue") {
                    flowState.currentStep = .accessibility
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)

            case .accessibility:
                if permissions.isAccessibilityTrusted {
                    Button("Continue") {
                        flowState.currentStep = .ready
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Skip for Now") {
                        flowState.currentStep = .ready
                    }
                    .buttonStyle(.bordered)
                }

            case .ready:
                if preferencesStore.preferences.showMenuBarIcon {
                    Button("Stay in Menu Bar") {
                        onStayInMenuBar()
                    }
                    .buttonStyle(.bordered)
                }
                Button("Open Keyloo Editor") {
                    onOpenEditor()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color(nsColor: NSColor.windowBackgroundColor))
    }

    private func goToPreviousStep() {
        switch flowState.currentStep {
        case .welcome:
            break
        case .accessibility:
            flowState.currentStep = .welcome
        case .ready:
            flowState.currentStep = .accessibility
        }
    }
}
