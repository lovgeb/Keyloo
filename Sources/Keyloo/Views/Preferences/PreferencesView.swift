import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct PreferencesView: View {
    private let appState: AppState
    @ObservedObject private var preferencesStore: PreferencesStore
    private var metrics = KeylooScaledMetrics()

    public init(appState: AppState) {
        self.appState = appState
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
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
    }

    private var generalTab: some View {
        Form {
            Toggle("Show Keyloo icon in the menu bar", isOn: $preferencesStore.preferences.showMenuBarIcon)
            Toggle("Keep running in menu bar when editor window is closed", isOn: $preferencesStore.preferences.hideMainWindowOnClose)
                .disabled(!preferencesStore.preferences.showMenuBarIcon)
            Toggle("Abort running macro when wiggling the mouse rapidly", isOn: $preferencesStore.preferences.enableMouseWiggleAbort)

            Divider()

            Toggle("Insert wait actions for long pauses while recording", isOn: $preferencesStore.preferences.insertWaitThresholdEnabled)
            if preferencesStore.preferences.insertWaitThresholdEnabled {
                HStack {
                    Text("Pause threshold")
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
                }
            }

            Divider()

            Toggle("Allow external keyloo:// URL triggers", isOn: $preferencesStore.preferences.enableURLTriggers)
            if preferencesStore.preferences.enableURLTriggers {
                Toggle("Ask for confirmation before running URL triggers", isOn: $preferencesStore.preferences.confirmURLTriggers)
                HStack {
                    Text("URL authorization token")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Regenerate Token") {
                        appState.regenerateURLTriggerSecret()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var hotkeysTab: some View {
        Form {
            hotkeyRow("Quick Launcher", keystroke: Binding(
                get: { preferencesStore.preferences.quickLauncherHotkey },
                set: { if let k = $0 { preferencesStore.preferences.quickLauncherHotkey = k } }
            ))
            hotkeyRow("Quick Record / Stop", keystroke: Binding(
                get: { preferencesStore.preferences.quickRecordHotkey },
                set: { if let k = $0 { preferencesStore.preferences.quickRecordHotkey = k } }
            ))
            hotkeyRow("Run Last Recorded Macro", keystroke: Binding(
                get: { preferencesStore.preferences.runLastRecordedHotkey },
                set: { if let k = $0 { preferencesStore.preferences.runLastRecordedHotkey = k } }
            ))
            hotkeyRow("Repeat Last Recorded Macro", keystroke: Binding(
                get: { preferencesStore.preferences.repeatLastRecordedHotkey },
                set: { if let k = $0 { preferencesStore.preferences.repeatLastRecordedHotkey = k } }
            ))
            hotkeyRow("Continue Cyborg Wait", keystroke: Binding(
                get: { preferencesStore.preferences.cyborgContinueHotkey },
                set: { if let k = $0 { preferencesStore.preferences.cyborgContinueHotkey = k } }
            ))

            let cyborgConflicts = HotkeyValidator.validate(
                preferencesStore.preferences.cyborgContinueHotkey,
                scope: .global,
                forMacroID: nil,
                against: appState.macros,
                globalActions: preferencesStore.globalActionDefinitions.filter { $0.name != "Continue Cyborg Wait" }
            )
            if !cyborgConflicts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(cyborgConflicts.enumerated()), id: \.offset) { _, conflict in
                        HStack(spacing: 5) {
                            Image(systemName: conflict.isSevere ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .font(KeylooTypography.smallIcon)
                                .foregroundColor(conflict.isSevere ? .red : .orange)
                            Text(conflict.message)
                                .font(KeylooTypography.footnoteMedium)
                                .foregroundColor(conflict.isSevere ? .red : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func hotkeyRow(_ label: String, keystroke: Binding<Keystroke?>) -> some View {
        HStack {
            Text(label)
            Spacer()
            HotkeyRecorderView(keystroke: keystroke) { isRec in
                appState.isRecordingHotkey = isRec
            }
        }
    }
}

@MainActor
private struct PermissionsTabView: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                permissionCard(
                    title: "Accessibility",
                    description: "Required to record keystrokes/clicks, detect global hotkeys, and inspect UI elements.",
                    granted: permissions.isAccessibilityTrusted,
                    primaryTitle: "Prompt",
                    secondaryTitle: "Open Settings",
                    onPrimary: { permissions.requestAccessibilityPrompt() },
                    onSecondary: { permissions.openAccessibilitySettings() }
                )

                permissionCard(
                    title: "Automation (AppleEvents)",
                    description: "Needed when running AppleScript steps or matching website scopes in Safari, Chrome, Arc, Brave, or Edge.",
                    granted: nil,
                    primaryTitle: "Open Settings",
                    secondaryTitle: nil,
                    onPrimary: { permissions.openAutomationSettings() },
                    onSecondary: nil
                )
            }
            .padding(8)
        }
    }

    private func permissionCard(
        title: String,
        description: String,
        granted: Bool?,
        primaryTitle: String,
        secondaryTitle: String?,
        onPrimary: @escaping () -> Void,
        onSecondary: (() -> Void)?
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted == true ? "checkmark.shield.fill" : (granted == false ? "exclamationmark.shield.fill" : "shield"))
                .font(KeylooTypography.cardIcon)
                .foregroundColor(granted == true ? KeylooTheme.successText : (granted == false ? KeylooTheme.warningText : KeylooTheme.accentText))

            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(title)
                            .font(KeylooTypography.sectionHeader)
                        if let granted = granted {
                            StatusBadge(
                                granted ? "Granted" : "Not Granted",
                                tone: granted ? .success : .warning
                            )
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(KeylooTypography.sectionHeader)
                            .fixedSize(horizontal: false, vertical: true)
                        if let granted = granted {
                            StatusBadge(
                                granted ? "Granted" : "Not Granted",
                                tone: granted ? .success : .warning
                            )
                        }
                    }
                }
                Text(description)
                    .font(KeylooTypography.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Button(primaryTitle, action: onPrimary)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        if let sec = secondaryTitle, let onSec = onSecondary {
                            Button(sec, action: onSec)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Button(primaryTitle, action: onPrimary)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        if let sec = secondaryTitle, let onSec = onSecondary {
                            Button(sec, action: onSec)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(NSColor.separatorColor), lineWidth: 0.6))
    }
}

@MainActor
private struct BackupTabView: View {
    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Macro Library Backup")
                        .font(KeylooTypography.sectionHeader)
                    Text("Your macros are stored locally at:")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                    Text(appState.persistence.fileURL.path)
                        .font(KeylooTypography.footnoteMonospaced)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.controlBackgroundColor)))
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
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
                            Label("Import .keyloo Bundle…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                    }
                    VStack(alignment: .leading, spacing: 8) {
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
                            Label("Import .keyloo Bundle…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(12)
        }
    }
}
