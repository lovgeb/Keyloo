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
                .foregroundColor(Color(red: 0.18, green: 0.50, blue: 0.93))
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
        .background(Color(red: 0.18, green: 0.50, blue: 0.93).opacity(0.10))
        .overlay(Divider(), alignment: .bottom)
    }

    private var emptyDetailState: some View {
        VStack(spacing: 16) {
            Image(systemName: "command.square.fill")
                .font(.system(size: 48))
                .foregroundColor(Color(red: 0.18, green: 0.50, blue: 0.93).opacity(0.85))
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

    private var cancellable: Any?

    init(appState: AppState) {
        self.isTrusted = appState.permissions.isAccessibilityTrusted
        self.cancellable = appState.permissions.$isAccessibilityTrusted
            .sink { [weak self] value in
                self?.isTrusted = value
            }
    }
}
