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
                    .font(KeylooTypography.controlIcon)
                    .foregroundColor(.secondary)
                TextField("Search name or hotkey", text: $searchStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(KeylooTypography.callout)
                if !searchStore.searchQuery.isEmpty {
                    AccessibleIconButton(
                        systemImage: "xmark.circle.fill",
                        label: "Clear search",
                        help: "Clear search",
                        iconFont: KeylooTypography.smallIcon,
                        iconColor: .secondary
                    ) {
                        searchStore.searchQuery = ""
                    }
                    .buttonStyle(.accessibleIcon(cornerRadius: 6))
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
                        .font(KeylooTypography.calloutMedium)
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
            .font(KeylooTypography.calloutSemibold)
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
    private var metrics = KeylooScaledMetrics()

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
                    AppIconView(bundleID: bundleID, size: metrics.appIconSidebar)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            isSelected
                                ? KeylooTheme.selectedRowPillFill
                                : KeylooTheme.accentSubtleFill
                        )
                        .frame(width: metrics.appIconRow, height: metrics.appIconRow)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(KeylooTypography.smallIconSemibold)
                                .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(macro.name)
                    .font(KeylooTypography.bodyMedium)
                    .foregroundColor(isSelected ? .white : .primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text("\(macro.actions.count) \(macro.actions.count == 1 ? "step" : "steps")")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(isSelected ? .white.opacity(0.82) : .secondary)
                    if !macro.keyboardShortcutScope.isGlobal {
                        Text("· \(macro.keyboardShortcutScope.displayName)")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(isSelected ? .white.opacity(0.82) : .secondary)
                            .lineLimit(2)
                    }
                }
            }

            Spacer(minLength: 4)

            if let shortcut = macro.keyboardShortcut {
                Text(shortcut.displayString)
                    .font(KeylooTypography.captionRoundedSemibold)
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
