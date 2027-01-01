import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct PreferencesView: View {
    private let appState: AppState
    @ObservedObject private var preferencesStore: PreferencesStore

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
        .frame(width: 560, height: 420)
        .onAppear {
            appState.refreshLoginItemStatus()
        }
    }

    private var generalTab: some View {
        Form {
            Toggle("Launch Keyloo at login", isOn: Binding(
                get: { preferencesStore.preferences.launchAtLogin },
                set: { appState.setLaunchAtLogin($0) }
            ))
            loginItemStatusNotice

            Toggle("Show Keyloo icon in the menu bar", isOn: $preferencesStore.preferences.showMenuBarIcon)
                .disabled(!BackgroundModePolicy.canDisableMenuBarIcon(
                    hideMainWindowOnClose: preferencesStore.preferences.hideMainWindowOnClose
                ))
            Toggle("Keep running in menu bar when editor window is closed", isOn: $preferencesStore.preferences.hideMainWindowOnClose)
                .disabled(!preferencesStore.preferences.showMenuBarIcon)

            if preferencesStore.preferences.hideMainWindowOnClose {
                Text("Turn off \"Keep running in menu bar when editor window is closed\" before hiding the menu bar icon.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if !preferencesStore.preferences.showMenuBarIcon {
                Text("Closing the editor window will quit Keyloo and stop global hotkeys while the menu bar icon is hidden.")
                    .font(.caption)
                    .foregroundColor(KeylooTheme.warningText)
            }

            Toggle("Abort running macro when wiggling the mouse rapidly", isOn: $preferencesStore.preferences.enableMouseWiggleAbort)

            Divider()

            Toggle("Insert wait actions for long pauses while recording", isOn: $preferencesStore.preferences.insertWaitThresholdEnabled)
            if preferencesStore.preferences.insertWaitThresholdEnabled {
                HStack {
                    Text("Pause threshold")
                    Slider(value: $preferencesStore.preferences.insertWaitThresholdSeconds, in: 0.5...10.0, step: 0.5)
                    Text(String(format: "%.1fs", preferencesStore.preferences.insertWaitThresholdSeconds))
                        .frame(width: 44, alignment: .trailing)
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

    @ViewBuilder
    private var loginItemStatusNotice: some View {
        switch preferencesStore.loginItemState {
        case .requiresApproval:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(KeylooTheme.warningText)
                    .accessibilityHidden(true)
                Text("Approval required in System Settings → Login Items.")
                    .font(.caption)
                    .foregroundColor(KeylooTheme.warningText)
                Spacer()
                Button("Open Login Items") {
                    appState.openLoginItemsSettings()
                }
                .controlSize(.small)
            }
        case .unavailable(let reason):
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                Text(reason)
                    .font(.caption)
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
                                .font(.system(size: 11))
                                .foregroundColor(conflict.isSevere ? .red : .orange)
                            Text(conflict.message)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(conflict.isSevere ? .red : .orange)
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

            Spacer()
        }
        .padding(8)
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
                .font(.system(size: 24))
                .foregroundColor(granted == true ? KeylooTheme.successText : (granted == false ? KeylooTheme.warningText : KeylooTheme.accentText))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    if let granted = granted {
                        StatusBadge(
                            granted ? "Granted" : "Not Granted",
                            tone: granted ? .success : .warning
                        )
                    }
                }
                Text(description)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                .padding(.top, 4)
            }
            Spacer()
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Macro Library Backup")
                    .font(.headline)
                Text("Your macros are stored locally at:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(appState.persistence.fileURL.path)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.controlBackgroundColor)))
            }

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

            Spacer()
        }
        .padding(12)
    }
}
