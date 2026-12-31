import Combine
import KeylooCore
import SwiftUI

public struct MainWindowView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var permissions: KeylooEnginePermissionsProxy

    public init(appState: AppState) {
        self.appState = appState
        self.permissions = KeylooEnginePermissionsProxy(appState: appState)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView {
                MacroListSidebar(appState: appState)
                    .navigationSplitViewColumnWidth(min: 258, ideal: 296, max: 360)
            } detail: {
                VStack(spacing: 0) {
                    if !permissions.isTrusted {
                        permissionBanner
                    }
                    if appState.isPersistenceBlocked {
                        storeCorruptionBanner
                    }
                    if let saveError = appState.persistenceErrorMessage {
                        persistenceErrorBanner(message: saveError)
                    }
                    if let selectedID = appState.selectedMacroID,
                       appState.macros.contains(where: { $0.id == selectedID }) {
                        MacroDetailView(appState: appState, macroID: selectedID)
                    } else {
                        emptyDetailState
                    }
                }
            }

            if let toast = appState.statusMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.statusMessage)
        .sheet(isPresented: $appState.isRepeatSheetVisible) {
            if let id = appState.repeatTargetMacroID,
               let macro = appState.macros.first(where: { $0.id == id }) {
                RepeatMacroSheet(appState: appState, macro: macro)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { appState.pendingImportPlan != nil },
                set: { if !$0 { appState.cancelPendingImport() } }
            )
        ) {
            if let plan = appState.pendingImportPlan {
                ImportConfirmationSheet(
                    appState: appState,
                    plan: plan,
                    sourceName: appState.pendingImportSourceName ?? "Macro Bundle"
                )
            }
        }
        .alert(
            appState.alertTitle ?? "Notice",
            isPresented: Binding(
                get: { appState.alertMessage != nil },
                set: { if !$0 { appState.alertMessage = nil; appState.alertTitle = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(appState.alertMessage ?? "")
        }
    }

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 16))
                .foregroundColor(Color.keylooAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility permission is needed for recording & global hotkeys")
                    .font(.system(size: 12, weight: .semibold))
                Text("You can still create, edit, import, export, and run AppleScript/URL macros.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Grant Access") {
                appState.permissions.requestAccessibilityPrompt()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("Open Settings") {
                appState.permissions.openAccessibilitySettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.keylooAccent.opacity(0.10))
        .overlay(Divider(), alignment: .bottom)
    }

    private var storeCorruptionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Macro library could not be loaded cleanly — automatic saving is paused")
                    .font(.system(size: 12, weight: .semibold))
                let skippedText = appState.storeSkippedEntryCount > 0
                    ? " Skipped \(appState.storeSkippedEntryCount) unreadable macro(s)."
                    : ""
                let backupText = appState.storeCorruptionBackupURL != nil
                    ? " A backup copy was saved."
                    : ""
                Text("Your original macros.json file is protected from being overwritten.\(skippedText)\(backupText)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            if appState.storeCorruptionBackupURL != nil {
                Button("Reveal Backup") {
                    appState.revealCorruptedBackupInFinder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("Retry Load") {
                appState.retryLoadMacros()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button("Resume Saving") {
                appState.acceptRecoveryAndResumeSaving()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("Reset Defaults") {
                appState.resetStoreToStarterDefaults()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
        .overlay(Divider(), alignment: .bottom)
    }

    private func persistenceErrorBanner(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 16))
                .foregroundColor(.red)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Spacer()
            Button("Retry Save") {
                appState.persistMacrosImmediately()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button("Dismiss") {
                appState.persistenceErrorMessage = nil
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.10))
        .overlay(Divider(), alignment: .bottom)
    }

    private var emptyDetailState: some View {
        VStack(spacing: 16) {
            Image(systemName: "command.square.fill")
                .font(.system(size: 48))
                .foregroundColor(Color.keylooAccent.opacity(0.85))
            Text("Create or record a macro")
                .font(.title2.weight(.semibold))
            Text("Turn repetitive clicks, keystrokes, text snippets, menus, and scripts into instant global shortcuts.")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: 12) {
                Button {
                    appState.createMacro()
                } label: {
                    Label("New Macro", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    appState.toggleQuickRecord()
                } label: {
                    Label("Record Macro", systemImage: "record.circle")
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

/// Bridges `PermissionsManager.$isAccessibilityTrusted` directly to SwiftUI updates.
@MainActor
public final class KeylooEnginePermissionsProxy: ObservableObject {
    @Published var isTrusted: Bool

    private var cancellable: AnyCancellable?

    init(appState: AppState) {
        self.isTrusted = appState.permissions.isAccessibilityTrusted
        self.cancellable = appState.permissions.$isAccessibilityTrusted
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self = self, self.isTrusted != value else { return }
                self.isTrusted = value
            }
    }
}

private struct ImportConfirmationSheet: View {
    @ObservedObject var appState: AppState
    let plan: MacroImportPlan
    let sourceName: String

    @State private var keepSafeHotkeys: Bool

    init(appState: AppState, plan: MacroImportPlan, sourceName: String) {
        self.appState = appState
        self.plan = plan
        self.sourceName = sourceName
        self._keepSafeHotkeys = State(initialValue: !plan.hasHighRiskActions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: plan.hasHighRiskActions ? "exclamationmark.shield.fill" : "square.and.arrow.down")
                    .font(.system(size: 24))
                    .foregroundColor(plan.hasHighRiskActions ? .orange : .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Review Macro Bundle Import")
                        .font(.headline)
                    Text("\(sourceName) — \(plan.importedMacros.count) macro(s)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !plan.securityWarnings.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Actions to Review")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.orange)
                            ForEach(plan.securityWarnings) { warning in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(warning.macroName) · \(warningTitle(warning.kind))")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(warning.detail)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .lineLimit(4)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.08)))
                            }
                        }
                    }

                    if !plan.strippedHotkeys.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Disabled Unsafe or Conflicting Hotkeys")
                                .font(.system(size: 12, weight: .semibold))
                            ForEach(plan.strippedHotkeys) { stripped in
                                Text("• \(stripped.macroName) (\(stripped.hotkeyDisplay)): \(stripped.reason)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Macros to Import")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(plan.importedMacros) { macro in
                            HStack {
                                Text(macro.name)
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                if let shortcut = macro.keyboardShortcut, keepSafeHotkeys {
                                    Text(shortcut.displayString)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Text("\(macro.actions.count) step(s)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    if !plan.missingAppBundleIDs.isEmpty {
                        Text("Apps not installed: \(plan.missingAppBundleIDs.joined(separator: ", "))")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .frame(maxHeight: 280)

            Toggle("Keep non-conflicting hotkeys from this bundle", isOn: $keepSafeHotkeys)
                .font(.system(size: 12))

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    appState.cancelPendingImport()
                }
                .keyboardShortcut(.cancelAction)

                Button("Import \(plan.importedMacros.count) Macro(s)") {
                    appState.confirmPendingImport(keepSafeHotkeys: keepSafeHotkeys)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func warningTitle(_ kind: MacroImportSecurityWarning.Kind) -> String {
        switch kind {
        case .appleScript: return "AppleScript"
        case .appleShortcut: return "Apple Shortcut"
        case .openURL: return "Open URL"
        case .invalidURL: return "Blocked Invalid URL"
        case .unverifiedBrowser: return "Stripped Unverified Browser"
        }
    }
}
