import KeylooCore
import SwiftUI

public struct PreferencesView: View {
    @ObservedObject var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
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

            permissionsTab
                .tabItem {
                    Label("Permissions", systemImage: "lock.shield")
                }

            backupTab
                .tabItem {
                    Label("Import / Export", systemImage: "arrow.up.arrow.down")
                }
        }
        .padding(16)
        .frame(width: 560, height: 420)
    }

    private var generalTab: some View {
        Form {
            Toggle("Show Keyloo icon in the menu bar", isOn: $appState.preferences.showMenuBarIcon)
            Toggle("Keep running in menu bar when editor window is closed", isOn: $appState.preferences.hideMainWindowOnClose)
                .disabled(!appState.preferences.showMenuBarIcon)
            Toggle("Abort running macro when wiggling the mouse rapidly", isOn: $appState.preferences.enableMouseWiggleAbort)

            Divider()

            Toggle("Insert wait actions for long pauses while recording", isOn: $appState.preferences.insertWaitThresholdEnabled)
            if appState.preferences.insertWaitThresholdEnabled {
                HStack {
                    Text("Pause threshold")
                    Slider(value: $appState.preferences.insertWaitThresholdSeconds, in: 0.5...10.0, step: 0.5)
                    Text(String(format: "%.1fs", appState.preferences.insertWaitThresholdSeconds))
                        .frame(width: 44, alignment: .trailing)
                        .monospacedDigit()
                }
            }

            Divider()

            Toggle("Allow external keyloo:// URL triggers", isOn: $appState.preferences.enableURLTriggers)
            if appState.preferences.enableURLTriggers {
                Toggle("Ask for confirmation before running URL triggers", isOn: $appState.preferences.confirmURLTriggers)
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
                get: { appState.preferences.quickLauncherHotkey },
                set: { if let k = $0 { appState.preferences.quickLauncherHotkey = k } }
            ))
            hotkeyRow("Quick Record / Stop", keystroke: Binding(
                get: { appState.preferences.quickRecordHotkey },
                set: { if let k = $0 { appState.preferences.quickRecordHotkey = k } }
            ))
            hotkeyRow("Run Last Recorded Macro", keystroke: Binding(
                get: { appState.preferences.runLastRecordedHotkey },
                set: { if let k = $0 { appState.preferences.runLastRecordedHotkey = k } }
            ))
            hotkeyRow("Repeat Last Recorded Macro", keystroke: Binding(
                get: { appState.preferences.repeatLastRecordedHotkey },
                set: { if let k = $0 { appState.preferences.repeatLastRecordedHotkey = k } }
            ))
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

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            permissionCard(
                title: "Accessibility",
                description: "Required to record keystrokes/clicks, detect global hotkeys, and inspect UI elements.",
                granted: appState.permissions.isAccessibilityTrusted,
                primaryTitle: "Prompt",
                secondaryTitle: "Open Settings",
                onPrimary: { appState.permissions.requestAccessibilityPrompt() },
                onSecondary: { appState.permissions.openAccessibilitySettings() }
            )

            permissionCard(
                title: "Automation (AppleEvents)",
                description: "Needed when running AppleScript steps or matching website scopes in Safari, Chrome, Arc, Brave, or Edge.",
                granted: nil,
                primaryTitle: "Open Settings",
                secondaryTitle: nil,
                onPrimary: { appState.permissions.openAutomationSettings() },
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
                .foregroundColor(granted == true ? .green : (granted == false ? .orange : .accentColor))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    if let granted = granted {
                        Text(granted ? "Granted" : "Not Granted")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(granted ? .green : .orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill((granted ? Color.green : Color.orange).opacity(0.14)))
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

    private var backupTab: some View {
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
                    appState.exportMacros(appState.macros, suggestedName: "Keyloo-Macros")
                } label: {
                    Label("Export All Macros…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.macros.isEmpty)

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
