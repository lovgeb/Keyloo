import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct MacroListSidebar: View {
    private let appState: AppState
    @ObservedObject private var libraryStore: MacroLibraryStore
    @ObservedObject private var selectionStore: MacroSelectionStore
    @ObservedObject private var searchStore: MacroSearchStore

    public init(appState: AppState) {
        self.appState = appState
        self._libraryStore = ObservedObject(wrappedValue: appState.libraryStore)
        self._selectionStore = ObservedObject(wrappedValue: appState.selectionStore)
        self._searchStore = ObservedObject(wrappedValue: appState.searchStore)
    }

    public var body: some View {
        let filteredMacros = searchStore.filteredMacros(from: libraryStore.macros)

        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                TextField("Search name or hotkey", text: $searchStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchStore.searchQuery.isEmpty {
                    Button {
                        searchStore.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.accessibleIcon(cornerRadius: 6))
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(NSColor.separatorColor), lineWidth: 0.5))
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            List(selection: $selectionStore.selectedMacroID) {
                ForEach(filteredMacros) { macro in
                    let canMoveUp = appState.canMoveMacro(id: macro.id, offset: -1)
                    let canMoveDown = appState.canMoveMacro(id: macro.id, offset: 1)

                    MacroSidebarRow(macro: macro, isSelected: selectionStore.selectedMacroID == macro.id)
                        .tag(macro.id)
                        .accessibilityAction(named: Text("Move Up")) {
                            if canMoveUp {
                                moveMacro(macro, offset: -1)
                            }
                        }
                        .accessibilityAction(named: Text("Move Down")) {
                            if canMoveDown {
                                moveMacro(macro, offset: 1)
                            }
                        }
                        .contextMenu {
                            Button("Run Macro") {
                                appState.runMacro(macro)
                            }
                            Button("Repeat…") {
                                appState.promptRepeatMacro(macro)
                            }
                            Divider()
                            Button("Move Up") {
                                moveMacro(macro, offset: -1)
                            }
                            .disabled(!canMoveUp)
                            Button("Move Down") {
                                moveMacro(macro, offset: 1)
                            }
                            .disabled(!canMoveDown)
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
                    if searchStore.searchQuery.isEmpty {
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

                SidebarRecordButton(recorder: appState.recorder) {
                    appState.toggleQuickRecord()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
        }
    }

    private func moveMacro(_ macro: Macro, offset: Int) {
        if appState.moveMacro(id: macro.id, offset: offset) {
            let direction = offset < 0 ? "up" : "down"
            AccessibilityAnnouncer.shared.announce("Moved \(macro.name) \(direction)", priority: .medium)
        }
    }
}

@MainActor
private struct SidebarRecordButton: View {
    let recorder: MacroRecorder
    let action: () -> Void
    @State private var isRecording: Bool

    init(recorder: MacroRecorder, action: @escaping () -> Void) {
        self.recorder = recorder
        self.action = action
        self._isRecording = State(initialValue: recorder.isRecording)
    }

    var body: some View {
        Button(action: action) {
            Label(
                isRecording ? "Stop" : "Record",
                systemImage: isRecording ? "stop.fill" : "circle.fill"
            )
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(KeylooTheme.recordFill)
        .controlSize(.small)
        .onReceive(recorder.$isRecording.removeDuplicates()) { recording in
            isRecording = recording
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
                    AppIconView(bundleID: bundleID, size: 22)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isSelected
                                ? KeylooTheme.selectedRowPillFill
                                : KeylooTheme.accentSubtleFill
                        )
                        .frame(width: 24, height: 24)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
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
