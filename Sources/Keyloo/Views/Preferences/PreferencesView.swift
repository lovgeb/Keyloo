import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct PreferencesView: View {
    private let appState: AppState
    @ObservedObject private var preferencesStore: PreferencesStore
    @ObservedObject private var libraryStore: MacroLibraryStore
    @State private var showRegenerateTokenConfirmation = false
    private var metrics = KeylooScaledMetrics()

    public init(appState: AppState) {
        self.appState = appState
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
        self._libraryStore = ObservedObject(wrappedValue: appState.libraryStore)
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            hotkeysTab
                .tabItem {
                    Label("Hotkeys", systemImage: "command")
                }

            PermissionsTabView(permissions: appState.permissions)
                .tabItem {
                    Label("Permissions", systemImage: "lock.shield")
                }

            BackupTabView(appState: appState, libraryStore: appState.libraryStore)
                .tabItem {
                    Label("Import / Export", systemImage: "arrow.up.arrow.down")
                }
        }
        .padding(16)
        .frame(
            minWidth: KeylooLayoutBounds.preferencesMinSize.width,
            idealWidth: KeylooLayoutBounds.preferencesIdealSize.width,
            maxWidth: .infinity,
            minHeight: KeylooLayoutBounds.preferencesMinSize.height,
            idealHeight: KeylooLayoutBounds.preferencesIdealSize.height,
            maxHeight: .infinity
        )
        .onAppear {
            appState.refreshLoginItemStatus()
        }
    }

    private var generalTab: some View {
        Form {
            Section("General") {
                Toggle(
                    "Launch Keyloo at login",
                    isOn: Binding(
                        get: { preferencesStore.preferences.launchAtLogin },
                        set: { appState.setLaunchAtLogin($0) }
                    ))
                loginItemStatusNotice

                Toggle("Show Keyloo icon in the menu bar", isOn: $preferencesStore.preferences.showMenuBarIcon)
                    .disabled(
                        !BackgroundModePolicy.canDisableMenuBarIcon(
                            hideMainWindowOnClose: preferencesStore.preferences.hideMainWindowOnClose
                        ))
                Toggle(
                    "Keep running in menu bar when editor window is closed",
                    isOn: $preferencesStore.preferences.hideMainWindowOnClose
                )
                .disabled(!preferencesStore.preferences.showMenuBarIcon)

                if preferencesStore.preferences.hideMainWindowOnClose {
                    Text(
                        "Turn off \"Keep running in menu bar when editor window is closed\" "
                            + "before hiding the menu bar icon."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else if !preferencesStore.preferences.showMenuBarIcon {
                    Text(
                        "Closing the editor window will quit Keyloo and stop global hotkeys "
                            + "while the menu bar icon is hidden."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(
                    "Abort running macro when wiggling the mouse rapidly",
                    isOn: $preferencesStore.preferences.enableMouseWiggleAbort)
            }

            Section("Recording") {
                Toggle(
                    "Insert wait actions for long pauses while recording",
                    isOn: $preferencesStore.preferences.insertWaitThresholdEnabled)
                if preferencesStore.preferences.insertWaitThresholdEnabled {
                    LabeledContent("Pause threshold") {
                        HStack(spacing: metrics.controlSpacing) {
                            AccessibleLabeledSlider(
                                label: "Pause threshold",
                                value: $preferencesStore.preferences.insertWaitThresholdSeconds,
                                in: 0.5...10.0,
                                step: 0.5
                            ) { seconds in
                                String(format: "%.1f seconds", seconds)
                            }
                            Text(String(format: "%.1fs", preferencesStore.preferences.insertWaitThresholdSeconds))
                                .frame(minWidth: metrics.trailingValueWidth, alignment: .trailing)
                                .monospacedDigit()
                                .accessibilityHidden(true)
                        }
                    }
                }
            }

            Section("External Triggers") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Apple Shortcuts & Siri") {
                        StatusBadge("Ready", tone: .success)
                    }
                    Text(
                        "Use the \"Run Macro\" and \"List Macros\" actions in Apple Shortcuts, Siri, or Spotlight."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Toggle(
                        "Allow AppleScript triggers",
                        isOn: $preferencesStore.preferences.enableAppleScriptTriggers
                    )
                    Text(
                        "Lets external scripts and launchers (Stream Deck, Raycast, LaunchBar) list and run "
                            + "macros via AppleScript. macOS prompts for Automation permission per app."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(
                    "Allow external keyloo:// URL triggers",
                    isOn: Binding(
                        get: { preferencesStore.preferences.enableURLTriggers },
                        set: { enabled in
                            Task {
                                _ = await appState.setEnableURLTriggers(enabled)
                            }
                        }
                    )
                )
                urlTriggerKeychainNotice
                if preferencesStore.preferences.enableURLTriggers {
                    Toggle(
                        "Ask for confirmation before running URL triggers",
                        isOn: $preferencesStore.preferences.confirmURLTriggers
                    )
                    LabeledContent {
                        Button("Regenerate Token") {
                            showRegenerateTokenConfirmation = true
                        }
                        .controlSize(.small)
                    } label: {
                        Text("URL trigger token")
                            .font(KeylooTypography.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Regenerate URL trigger token?",
            isPresented: $showRegenerateTokenConfirmation,
            titleVisibility: .visible
        ) {
            Button("Regenerate Token", role: .destructive) {
                Task {
                    _ = await appState.regenerateURLTriggerSecret()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Existing external keyloo:// links will stop working "
                    + "until you copy them again with the new URL trigger token."
            )
        }
    }

    @ViewBuilder
    private var urlTriggerKeychainNotice: some View {
        if let errorMessage = preferencesStore.urlTriggerKeychainError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.smallIcon)
                    .foregroundColor(KeylooTheme.warningText)
                    .accessibilityHidden(true)
                Text(errorMessage)
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Retry") {
                    Task {
                        _ = await appState.retryURLTriggerKeychainAccess()
                    }
                }
                .controlSize(.small)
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

    private var hotkeysTab: some View {
        let allGlobalActions = preferencesStore.globalActionDefinitions
        let macros = libraryStore.macros

        return Form {
            Section("Global Hotkeys") {
                hotkeyRow(
                    "Quick Launcher",
                    actionName: "Quick Launcher",
                    keystroke: $preferencesStore.preferences.quickLauncherHotkey,
                    currentKeystroke: preferencesStore.preferences.quickLauncherHotkey,
                    macros: macros,
                    globalActions: allGlobalActions
                )
                hotkeyRow(
                    "Quick Record / Stop",
                    actionName: "Quick Record",
                    keystroke: $preferencesStore.preferences.quickRecordHotkey,
                    currentKeystroke: preferencesStore.preferences.quickRecordHotkey,
                    macros: macros,
                    globalActions: allGlobalActions
                )
                hotkeyRow(
                    "Run Last Recorded Macro",
                    actionName: "Run Last Recorded",
                    keystroke: $preferencesStore.preferences.runLastRecordedHotkey,
                    currentKeystroke: preferencesStore.preferences.runLastRecordedHotkey,
                    macros: macros,
                    globalActions: allGlobalActions
                )
                hotkeyRow(
                    "Repeat Last Recorded Macro",
                    actionName: "Repeat Last Recorded",
                    keystroke: $preferencesStore.preferences.repeatLastRecordedHotkey,
                    currentKeystroke: preferencesStore.preferences.repeatLastRecordedHotkey,
                    macros: macros,
                    globalActions: allGlobalActions
                )
                requiredHotkeyRow(
                    "Continue Cyborg Wait",
                    actionName: "Continue Cyborg Wait",
                    keystroke: $preferencesStore.preferences.cyborgContinueHotkey,
                    currentKeystroke: preferencesStore.preferences.cyborgContinueHotkey,
                    macros: macros,
                    globalActions: allGlobalActions
                )
            }
        }
        .formStyle(.grouped)
    }

    private func hotkeyRow(
        _ label: String,
        actionName: String,
        keystroke: Binding<Keystroke?>,
        currentKeystroke: Keystroke?,
        macros: [Macro],
        globalActions: [(name: String, keystroke: Keystroke)]
    ) -> some View {
        let conflicts =
            currentKeystroke.map {
                HotkeyValidator.validateGlobalAction(
                    $0,
                    actionName: actionName,
                    against: macros,
                    globalActions: globalActions
                )
            } ?? []

        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(label) {
                HotkeyRecorderView(
                    keystroke: keystroke,
                    coordinator: appState.hotkeyCaptureCoordinator
                )
            }

            hotkeyConflictList(conflicts)
        }
    }

    private func requiredHotkeyRow(
        _ label: String,
        actionName: String,
        keystroke: Binding<Keystroke>,
        currentKeystroke: Keystroke,
        macros: [Macro],
        globalActions: [(name: String, keystroke: Keystroke)]
    ) -> some View {
        let conflicts = HotkeyValidator.validateGlobalAction(
            currentKeystroke,
            actionName: actionName,
            against: macros,
            globalActions: globalActions
        )

        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(label) {
                HotkeyRecorderView(
                    requiredKeystroke: keystroke,
                    coordinator: appState.hotkeyCaptureCoordinator
                )
            }

            hotkeyConflictList(conflicts)
        }
    }

    @ViewBuilder
    private func hotkeyConflictList(_ conflicts: [HotkeyConflict]) -> some View {
        if !conflicts.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(conflicts.enumerated()), id: \.offset) { _, conflict in
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: conflict.isSevere ? "exclamationmark.triangle.fill" : "info.circle.fill")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(conflict.isSevere ? KeylooTheme.recordIcon : KeylooTheme.statusWarning)
                            .accessibilityHidden(true)
                        Text(conflict.message)
                            .font(KeylooTypography.footnoteMedium)
                            .foregroundColor(conflict.isSevere ? KeylooTheme.recordText : KeylooTheme.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

@MainActor
private struct PermissionsTabView: View {
    private enum PermissionCardStatus {
        case granted
        case notGranted
        case perApp

        var iconName: String {
            switch self {
            case .granted:
                return "checkmark.shield.fill"
            case .notGranted:
                return "exclamationmark.shield.fill"
            case .perApp:
                return "shield"
            }
        }

        var iconColor: Color {
            switch self {
            case .granted:
                return KeylooTheme.statusSuccess
            case .notGranted:
                return KeylooTheme.statusWarning
            case .perApp:
                return KeylooTheme.selectedAccent
            }
        }

        var badgeTitle: String {
            switch self {
            case .granted:
                return "Granted"
            case .notGranted:
                return "Not Granted"
            case .perApp:
                return "Per-App"
            }
        }

        var badgeTone: StatusBadgeTone {
            switch self {
            case .granted:
                return .success
            case .notGranted:
                return .warning
            case .perApp:
                return .accent
            }
        }
    }

    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        Form {
            Section("Accessibility") {
                permissionRow(
                    title: "Accessibility",
                    description:
                        "Required to record keystrokes/clicks, detect global hotkeys, and inspect UI elements.",
                    status: permissions.isAccessibilityTrusted ? .granted : .notGranted,
                    primaryTitle: "Grant Access",
                    prominentPrimary: true,
                    secondaryTitle: "Open Settings",
                    onPrimary: { permissions.requestAccessibilityPrompt() },
                    onSecondary: { permissions.openAccessibilitySettings() }
                )
            }

            Section("Automation (AppleEvents)") {
                permissionRow(
                    title: "Automation (AppleEvents)",
                    description:
                        "Needed when running AppleScript steps or matching website scopes "
                        + "in Safari, Chrome, Arc, Brave, or Edge. macOS prompts per app on first use.",
                    status: .perApp,
                    primaryTitle: "Open Settings",
                    prominentPrimary: false,
                    secondaryTitle: nil,
                    onPrimary: { permissions.openAutomationSettings() },
                    onSecondary: nil
                )
            }
        }
        .formStyle(.grouped)
        .onAppear {
            permissions.refreshAutomationStatus()
        }
    }

    @ViewBuilder
    private func primaryButton(title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(title, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else {
            Button(title, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func permissionRow(
        title: String,
        description: String,
        status: PermissionCardStatus,
        primaryTitle: String,
        prominentPrimary: Bool,
        secondaryTitle: String?,
        onPrimary: @escaping () -> Void,
        onSecondary: (() -> Void)?
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: status.iconName)
                .font(KeylooTypography.cardIcon)
                .foregroundColor(status.iconColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        SectionHeading(
                            title,
                            font: KeylooTypography.sectionHeader,
                            level: .h2
                        )
                        StatusBadge(status.badgeTitle, tone: status.badgeTone)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeading(
                            title,
                            font: KeylooTypography.sectionHeader,
                            level: .h2
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        StatusBadge(status.badgeTitle, tone: status.badgeTone)
                    }
                }
                Text(description)
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        primaryButton(title: primaryTitle, prominent: prominentPrimary, action: onPrimary)
                        if let sec = secondaryTitle, let onSec = onSecondary {
                            Button(sec, action: onSec)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        primaryButton(title: primaryTitle, prominent: prominentPrimary, action: onPrimary)
                        if let sec = secondaryTitle, let onSec = onSecondary {
                            Button(sec, action: onSec)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

@MainActor
private struct BackupTabView: View {
    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore

    var body: some View {
        Form {
            Section("Macro Library Backup") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your macros are stored locally at:")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                    Text(appState.persistence.fileURL.path)
                        .font(KeylooTypography.footnoteMonospaced)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .keylooInputSurface()
                }
                .padding(.vertical, 2)
            }

            Section("Import / Export") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        backupButtons
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        backupButtons
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var backupButtons: some View {
        Button {
            appState.exportMacros(libraryStore.macros, suggestedName: "Keyloo-Macros")
        } label: {
            Label("Export All Macros…", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.borderedProminent)
        .disabled(libraryStore.macros.isEmpty)

        Button {
            appState.promptImportBundle()
        } label: {
            Label("Import .keyloo / .keysmith…", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.bordered)
    }
}
