import KeylooCore
import SwiftUI

public struct MacroListSidebar: View {
    @ObservedObject var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                TextField("Search name or hotkey", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !appState.searchQuery.isEmpty {
                    Button {
                        appState.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(NSColor.separatorColor), lineWidth: 0.5))
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            List(selection: $appState.selectedMacroID) {
                ForEach(appState.filteredMacros) { macro in
                    MacroSidebarRow(macro: macro, isSelected: appState.selectedMacroID == macro.id)
                        .tag(macro.id)
                        .contextMenu {
                            Button("Run Macro") {
                                appState.runMacro(macro)
                            }
                            Button("Repeat…") {
                                appState.promptRepeatMacro(macro)
                            }
                            Divider()
                            Button("Duplicate") {
                                appState.duplicateMacro(macro)
                            }
                            Button("Copy Run URL") {
                                appState.copyRunURL(for: macro)
                            }
                            Button("Export…") {
                                appState.exportMacros([macro], suggestedName: macro.name)
                            }
                            Divider()
                            Button("Delete", role: .destructive) {
                                appState.deleteMacro(macro)
                            }
                        }
                }
                .onMove { source, destination in
                    if appState.searchQuery.isEmpty {
                        appState.moveMacros(from: source, to: destination)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            // Footer action buttons
            HStack(spacing: 8) {
                Button {
                    appState.createMacro()
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.toggleQuickRecord()
                } label: {
                    Label(
                        appState.recorder.isRecording ? "Stop" : "Record",
                        systemImage: appState.recorder.isRecording ? "stop.fill" : "circle.fill"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.recorder.isRecording ? .red : Color(red: 0.86, green: 0.27, blue: 0.29))
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
        }
    }
}

private struct MacroSidebarRow: View {
    let macro: Macro
    let isSelected: Bool

    private var iconBundleID: String? {
        if case .app(let bundleID, _) = macro.keyboardShortcutScope {
            return bundleID
        }
        return macro.startingAppBundleID
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if let bundleID = iconBundleID {
                    Image(nsImage: AppIconCache.shared.icon(forBundleID: bundleID))
                        .resizable()
                        .frame(width: 22, height: 22)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isSelected
                                ? Color.white.opacity(0.24)
                                : Color(red: 0.18, green: 0.50, blue: 0.93).opacity(0.16)
                        )
                        .frame(width: 24, height: 24)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(isSelected ? .white : Color(red: 0.24, green: 0.56, blue: 0.96))
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(macro.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected ? .white : .primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(macro.actions.count) \(macro.actions.count == 1 ? "step" : "steps")")
                        .font(.system(size: 11))
                        .foregroundColor(isSelected ? .white.opacity(0.82) : .secondary)
                    if !macro.keyboardShortcutScope.isGlobal {
                        Text("· \(macro.keyboardShortcutScope.displayName)")
                            .font(.system(size: 11))
                            .foregroundColor(isSelected ? .white.opacity(0.82) : .secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            if let shortcut = macro.keyboardShortcut {
                Text(shortcut.displayString)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(isSelected ? .white : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isSelected ? Color.white.opacity(0.22) : Color(NSColor.textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(isSelected ? Color.white.opacity(0.28) : Color(NSColor.separatorColor), lineWidth: 0.6)
                    )
            }
        }
        .padding(.vertical, 3)
    }
}
