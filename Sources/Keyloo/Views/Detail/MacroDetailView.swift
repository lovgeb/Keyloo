import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct MacroDetailView: View {
    private let appState: AppState
    @ObservedObject private var libraryStore: MacroLibraryStore
    @ObservedObject private var preferencesStore: PreferencesStore
    @ObservedObject private var searchStore: MacroSearchStore
    public let macroID: UUID

    @State private var showScopePicker = false
    @State private var showRunHistory = false
    @FocusState private var focusedActionID: UUID?

    public init(appState: AppState, macroID: UUID) {
        self.appState = appState
        self._libraryStore = ObservedObject(wrappedValue: appState.libraryStore)
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
        self._searchStore = ObservedObject(wrappedValue: appState.searchStore)
        self.macroID = macroID
    }

    private var macroBinding: Binding<Macro>? {
        guard libraryStore.macros.contains(where: { $0.id == macroID }) else { return nil }
        return Binding(
            get: {
                guard let i = libraryStore.macros.firstIndex(where: { $0.id == macroID }) else {
                    return Macro(name: "")
                }
                return libraryStore.macros[i]
            },
            set: { updated in
                appState.updateMacro(updated)
            }
        )
    }

    public var body: some View {
        if let binding = macroBinding {
            let macro = binding.wrappedValue
            let conflicts = appState.hotkeyConflicts(for: macro)

            VStack(spacing: 0) {
                headerView(binding: binding, macro: macro, conflicts: conflicts)
                Divider()
                actionsListView(macro: macro)
                Divider()
                footerBar(macro: macro)
            }
            .background(Color(NSColor.windowBackgroundColor))
            .onChange(of: conflicts) { newConflicts in
                guard !newConflicts.isEmpty else { return }
                let hasSevere = newConflicts.contains(where: \.isSevere)
                let summary = newConflicts.map(\.message).joined(separator: " ")
                AccessibilityAnnouncer.shared.announce(
                    "Hotkey conflict: \(summary)",
                    priority: hasSevere ? .high : .medium
                )
            }
            .onChange(of: focusedActionID) { newValue in
                appState.focusedActionID = newValue
            }
            .onChange(of: macroID) { _ in
                focusedActionID = nil
                appState.focusedActionID = nil
            }
            .onDisappear {
                appState.focusedActionID = nil
            }
        } else {
            Text("Macro not found")
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func headerView(binding: Binding<Macro>, macro: Macro, conflicts: [HotkeyConflict]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                TextField("Macro Name", text: binding.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .bold))

                Spacer()

                Button {
                    appState.runMacro(macro)
                } label: {
                    Label("Run", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.regular)

                DetailRecordButton(recorder: appState.recorder) {
                    if appState.recorder.isRecording {
                        appState.stopRecording()
                    } else {
                        appState.startRecording(into: macro.id)
                    }
                }

                AccessibleIconMenu(
                    systemImage: "ellipsis.circle",
                    label: "Macro actions",
                    iconFont: .system(size: 16)
                ) {
                    Button("Repeat Macro…") {
                        appState.promptRepeatMacro(macro)
                    }
                    Button("Copy Run URL") {
                        appState.copyRunURL(for: macro)
                    }
                    Toggle(
                        "Allow URL Trigger",
                        isOn: binding.allowURLTrigger
                    )
                    Button("Export Macro…") {
                        appState.exportMacros([macro], suggestedName: macro.name)
                    }
                    Button("Duplicate Macro") {
                        appState.duplicateMacro(macro)
                    }
                    Divider()
                    Button("Move Up") {
                        if appState.moveMacro(id: macro.id, offset: -1) {
                            AccessibilityAnnouncer.shared.announce("Moved \(macro.name) up", priority: .medium)
                        }
                    }
                    .disabled(!appState.canMoveMacro(id: macro.id, offset: -1))
                    Button("Move Down") {
                        if appState.moveMacro(id: macro.id, offset: 1) {
                            AccessibilityAnnouncer.shared.announce("Moved \(macro.name) down", priority: .medium)
                        }
                    }
                    .disabled(!appState.canMoveMacro(id: macro.id, offset: 1))
                    Divider()
                    Toggle(
                        "Resize Windows Before Coordinate Clicks",
                        isOn: binding.shouldResizeWindowsBeforeActions
                    )
                    Toggle(
                        "Convert All Clicks to Coordinates",
                        isOn: binding.shouldConvertAllClicksToCoordinate
                    )
                    Divider()
                    Button("Delete Macro", role: .destructive) {
                        appState.deleteMacro(macro)
                    }
                }
                .frame(minWidth: 28, minHeight: 24)
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text("Hotkey")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    HotkeyRecorderView(keystroke: binding.keyboardShortcut) { isRec in
                        appState.isRecordingHotkey = isRec
                    }
                }

                Text("in")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Button {
                    showScopePicker.toggle()
                } label: {
                    HStack(spacing: 5) {
                        scopeIcon(macro.keyboardShortcutScope)
                        Text(macro.keyboardShortcutScope.displayName)
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(NSColor.controlBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color(NSColor.separatorColor), lineWidth: 0.8))
                }
                .buttonStyle(.accessibleIcon(cornerRadius: 7))
                .popover(isPresented: $showScopePicker, arrowEdge: .bottom) {
                    ScopePickerPopover(scope: binding.keyboardShortcutScope)
                }

                Spacer()

                if !macro.runLogs.isEmpty {
                    Button {
                        showRunHistory.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("History (\(macro.runLogs.count))")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.accessibleIcon(cornerRadius: 6))
                    .popover(isPresented: $showRunHistory, arrowEdge: .bottom) {
                        runHistoryPopover(logs: macro.runLogs)
                    }
                }
            }

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(conflicts.enumerated()), id: \.offset) { _, conflict in
                        HStack(spacing: 5) {
                            Image(systemName: conflict.isSevere ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(conflict.isSevere ? KeylooTheme.recordText : KeylooTheme.warningText)
                            Text(conflict.message)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(conflict.isSevere ? KeylooTheme.recordText : KeylooTheme.warningText)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.45))
    }

    private func actionsListView(macro: Macro) -> some View {
        Group {
            if macro.actions.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("No steps yet")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Click Record to capture your actions automatically, or add a step below.")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    HStack(spacing: 10) {
                        Button("Record Steps") {
                            appState.startRecording(into: macro.id)
                        }
                        .buttonStyle(.borderedProminent)
                        addStepMenu(macroID: macro.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let hasExecuteMacroAction = macro.actions.contains {
                    if case .executeMacro = $0.kind { return true }
                    return false
                }
                let otherMacros: [MacroReference] = hasExecuteMacroAction
                    ? libraryStore.macros.compactMap { m in
                        m.id == macro.id ? nil : MacroReference(id: m.id, name: m.name)
                    }
                    : []

                List {
                    ForEach(Array(macro.actions.enumerated()), id: \.element.id) { index, action in
                        let rowShortcuts: [String] = {
                            if case .executeAppleShortcut = action.kind {
                                return libraryStore.availableShortcuts
                            }
                            return []
                        }()
                        let rowOtherMacros: [MacroReference] = {
                            if case .executeMacro = action.kind {
                                return otherMacros
                            }
                            return []
                        }()

                        ActionRowView(
                            index: index,
                            totalCount: macro.actions.count,
                            action: action,
                            availableShortcuts: rowShortcuts,
                            otherMacros: rowOtherMacros,
                            onUpdate: { updated in
                                appState.updateAction(updated, in: macro.id)
                            },
                            onDelete: {
                                appState.deleteAction(id: action.id, from: macro.id)
                            },
                            onMoveUp: {
                                if appState.moveAction(id: action.id, in: macro.id, offset: -1) {
                                    AccessibilityAnnouncer.shared.announce("Moved step \(index + 1) up", priority: .medium)
                                }
                            },
                            onMoveDown: {
                                if appState.moveAction(id: action.id, in: macro.id, offset: 1) {
                                    AccessibilityAnnouncer.shared.announce("Moved step \(index + 1) down", priority: .medium)
                                }
                            },
                            onConvertTypedTextToPaste: {
                                appState.convertTypedTextToPaste(actionID: action.id, in: macro.id)
                            },
                            onConvertTypedTextToKeystrokes: {
                                appState.convertTypedTextToKeystrokes(actionID: action.id, in: macro.id)
                            },
                            onRepickClickElement: {
                                appState.repickClickElement(actionID: action.id, in: macro.id)
                            },
                            onConvertClickToCoordinate: {
                                appState.convertClickToCoordinate(actionID: action.id, in: macro.id)
                            },
                            onHotkeyRecordingChanged: { isRec in
                                appState.isRecordingHotkey = isRec
                            },
                            onRefreshShortcuts: {
                                appState.refreshShortcutsList()
                            }
                        )
                        .equatable()
                        .focused($focusedActionID, equals: action.id)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                    .onMove { source, destination in
                        appState.moveActions(in: macro.id, from: source, to: destination)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .padding(.vertical, 6)
            }
        }
    }

    private func footerBar(macro: Macro) -> some View {
        HStack(spacing: 10) {
            addStepMenu(macroID: macro.id)

            Divider().frame(height: 16)

            AccessibleIconButton(
                systemImage: "arrow.uturn.backward",
                label: "Undo",
                help: "Undo (⌘Z)"
            ) {
                appState.undo()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!appState.canUndo)

            AccessibleIconButton(
                systemImage: "arrow.uturn.forward",
                label: "Redo",
                help: "Redo (⇧⌘Z)"
            ) {
                appState.redo()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!appState.canRedo)

            Button {
                appState.showQuickLauncher()
            } label: {
                Label("Launcher", systemImage: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open Quick Launcher (⌘K)")

            AccessibleIconButton(
                systemImage: "gearshape",
                label: "Settings",
                help: "Settings (⌘,)"
            ) {
                appState.onShowPreferences?()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            Text("Abort: Esc × 2\(preferencesStore.preferences.enableMouseWiggleAbort ? " or wiggle mouse" : "")")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.45))
    }

    private func addStepMenu(macroID: UUID) -> some View {
        Menu {
            Section("Input") {
                Button("Press Key") {
                    appState.addAction(.systemKeystroke(Keystroke(key: .return, modifiers: [])), to: macroID)
                }
                Button("Type Text") {
                    appState.addAction(.typedText(text: ""), to: macroID)
                }
                Button("Paste Text") {
                    appState.addAction(.pasteText(text: "", strategy: .customText), to: macroID)
                }
                Button("Insert Date") {
                    appState.addAction(.insertDate(format: .isoDate), to: macroID)
                }
            }
            Section("Mouse & Menus") {
                Button("Click Element / Coordinate") {
                    appState.addAction(
                        .systemClick(
                            button: .left,
                            clickCount: 1,
                            modifiers: [],
                            strategy: .screenRelative,
                            elementTarget: nil,
                            windowRelative: nil,
                            screenPoint: CodablePoint(x: 400, y: 300),
                            originalWindowSize: nil
                        ),
                        to: macroID
                    )
                }
                Button("Click Menu Item") {
                    appState.addAction(.menuItemClick(menuPath: ["File", "New Window"]), to: macroID)
                }
                Button("Click Menu Bar Item") {
                    appState.addAction(.menuBarItemSelect(itemTitle: "", menuPath: []), to: macroID)
                }
                Button("Click Dock Item") {
                    appState.addAction(.dockItemClick(itemName: "Finder", targetBundleID: "com.apple.finder"), to: macroID)
                }
            }
            Section("Flow & Automation") {
                Button("Wait") {
                    appState.addAction(.manualWait(seconds: 1.0), to: macroID)
                }
                Button("Pause for User (Cyborg Wait)") {
                    appState.addAction(.cyborgWait(prompt: "Finish this step, then press Return", continueOnEnter: true), to: macroID)
                }
                Button("Activate App") {
                    let app = AppReference(bundleID: "com.apple.finder", name: "Finder")
                    appState.addAction(.activateApp(app: app, windowTitle: nil), to: macroID)
                }
                Button("Open URL") {
                    appState.addAction(.openURL(urlString: "https://example.com", browserBundleID: nil), to: macroID)
                }
            }
            Section("Scripts & Sub-Macros") {
                Button("Run AppleScript") {
                    appState.addAction(.executeAppleScript(script: "display notification \"Hello!\" with title \"Keyloo\""), to: macroID)
                }
                Button("Run Apple Shortcut") {
                    appState.refreshShortcutsList()
                    appState.addAction(.executeAppleShortcut(shortcutName: libraryStore.availableShortcuts.first ?? ""), to: macroID)
                }
                Button("Run Another Macro") {
                    if let other = libraryStore.macros.first(where: { $0.id != macroID }) {
                        appState.addAction(.executeMacro(macroID: other.id), to: macroID)
                    } else {
                        appState.showToast("Create another macro first")
                    }
                }
            }
        } label: {
            Label("Add Step", systemImage: "plus.circle.fill")
                .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderedButton)
        .fixedSize()
    }

    @ViewBuilder
    private func scopeIcon(_ scope: ShortcutScope) -> some View {
        switch scope {
        case .global:
            Image(systemName: "globe")
                .font(.system(size: 11))
                .foregroundColor(.accentColor)
        case .app(let bundleID, _):
            AppIconView(bundleID: bundleID, size: 14)
        case .website:
            Image(systemName: "link")
                .font(.system(size: 11))
                .foregroundColor(.accentColor)
        }
    }

    private func runHistoryPopover(logs: [MacroRunLog]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent Runs")
                .font(.system(size: 13, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(logs) { log in
                        HStack(spacing: 8) {
                            Image(systemName: log.succeeded ? "checkmark.circle.fill" : (log.aborted ? "stop.circle.fill" : "xmark.circle.fill"))
                                .foregroundColor(log.succeeded ? KeylooTheme.successText : (log.aborted ? KeylooTheme.warningText : KeylooTheme.recordText))
                                .font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(log.startedAt, style: .time)
                                    .font(.system(size: 11, weight: .medium))
                                Text(log.errorMessage ?? "\(log.executedActionCount) steps · \(String(format: "%.2fs", log.durationSeconds))")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.controlBackgroundColor)))
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(12)
        .frame(width: 280)
    }
}

@MainActor
private struct DetailRecordButton: View {
    let recorder: MacroRecorder
    let onToggle: () -> Void
    @State private var isRecording: Bool

    init(recorder: MacroRecorder, onToggle: @escaping () -> Void) {
        self.recorder = recorder
        self.onToggle = onToggle
        self._isRecording = State(initialValue: recorder.isRecording)
    }

    var body: some View {
        Button(action: onToggle) {
            Label(
                isRecording ? "Stop" : "Record",
                systemImage: isRecording ? "stop.fill" : "record.circle"
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(isRecording ? .white : KeylooTheme.recordText)
        }
        .buttonStyle(.bordered)
        .tint(isRecording ? KeylooTheme.recordFill : nil)
        .controlSize(.regular)
        .onReceive(recorder.$isRecording.removeDuplicates()) { recording in
            isRecording = recording
        }
    }
}
