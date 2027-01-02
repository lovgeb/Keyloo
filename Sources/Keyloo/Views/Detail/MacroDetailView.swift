import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct MacroDetailView: View {
    private let appState: AppState
    @ObservedObject private var libraryStore: MacroLibraryStore
    @ObservedObject private var selectionStore: MacroSelectionStore
    @ObservedObject private var preferencesStore: PreferencesStore
    @ObservedObject private var searchStore: MacroSearchStore
    @ObservedObject private var recordingStore: RecordingStore
    public let macroID: UUID

    @State private var showScopePicker = false
    @State private var showRunHistory = false
    @FocusState private var focusedActionID: UUID?
    private var metrics = KeylooScaledMetrics()

    public init(appState: AppState, macroID: UUID) {
        self.appState = appState
        self._libraryStore = ObservedObject(wrappedValue: appState.libraryStore)
        self._selectionStore = ObservedObject(wrappedValue: appState.selectionStore)
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
        self._searchStore = ObservedObject(wrappedValue: appState.searchStore)
        self._recordingStore = ObservedObject(wrappedValue: appState.recordingStore)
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
            .background(Color(nsColor: NSColor.windowBackgroundColor))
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
                appState.clearActionSelection()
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
        let nameBinding = Binding<String>(
            get: { macro.name },
            set: { newName in
                var updated = macro
                updated.name = newName
                appState.updateMacro(updated, coalescingKey: "macro:\(macro.id.uuidString):name")
            }
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                TextField("Macro Name", text: nameBinding)
                    .textFieldStyle(.plain)
                    .font(KeylooTypography.macroTitle)

                Spacer()

                Button {
                    appState.runMacro(macro)
                } label: {
                    Label("Run", systemImage: "play.fill")
                        .font(KeylooTypography.calloutSemibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.regular)

                DetailRecordButton(
                    macroID: macro.id,
                    recorder: appState.recorder,
                    recordingStore: appState.recordingStore
                ) {
                    if appState.activeRecordingTarget?.macroID == macro.id {
                        appState.stopRecording()
                    } else {
                        appState.startRecording(into: macro.id)
                    }
                }

                AccessibleIconMenu(
                    systemImage: "ellipsis.circle",
                    label: "Macro actions",
                    iconFont: KeylooTypography.bannerIcon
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
                .frame(minWidth: max(28, metrics.menuButtonMinWidth), minHeight: 24)
            }

            let hotkeyControls = HStack(spacing: 10) {
                LabeledFieldRow(
                    "Hotkey",
                    labelFont: KeylooTypography.footnoteMedium,
                    labelColor: .secondary,
                    spacing: 6
                ) {
                    HotkeyRecorderView(
                        keystroke: binding.keyboardShortcut,
                        coordinator: appState.hotkeyCaptureCoordinator
                    )
                }

                LabeledFieldRow(
                    "in",
                    labelFont: KeylooTypography.footnote,
                    labelColor: .secondary,
                    spacing: 10
                ) {
                    Button {
                        showScopePicker.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            scopeIcon(macro.keyboardShortcutScope)
                            Text(macro.keyboardShortcutScope.displayName)
                                .font(KeylooTypography.calloutMedium)
                            Image(systemName: "chevron.down")
                                .font(KeylooTypography.caption2Semibold)
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .keylooInputSurface()
                    }
                    .buttonStyle(.interactivePill(cornerRadius: 7))
                    .accessibilityLabel("Hotkey scope")
                    .accessibilityValue(macro.keyboardShortcutScope.displayName)
                    .popover(isPresented: $showScopePicker, arrowEdge: .bottom) {
                        ScopePickerPopover(
                            scope: binding.keyboardShortcutScope,
                            browserHostCache: appState.browserHostCache,
                            permissions: appState.permissions
                        )
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    hotkeyControls
                    Spacer()
                    if !macro.runLogs.isEmpty {
                        runHistoryButton(logs: macro.runLogs, macro: macro)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    hotkeyControls
                    if !macro.runLogs.isEmpty {
                        runHistoryButton(logs: macro.runLogs, macro: macro)
                    }
                }
            }

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(conflicts.enumerated()), id: \.offset) { _, conflict in
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: conflict.isSevere ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .font(KeylooTypography.smallIcon)
                                .foregroundColor(conflict.isSevere ? KeylooTheme.recordIcon : KeylooTheme.statusWarning)
                            Text(conflict.message)
                                .font(KeylooTypography.footnoteMedium)
                                .foregroundColor(conflict.isSevere ? KeylooTheme.recordText : KeylooTheme.warningText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.45))
    }

    private func actionsListView(macro: Macro) -> some View {
        Group {
            if macro.actions.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(KeylooTypography.emptyStateIcon)
                        .foregroundColor(.secondary.opacity(0.6))
                    SectionHeading(
                        "No steps yet",
                        font: KeylooTypography.sectionHeader,
                        level: .h2
                    )
                    Text("Click Record Steps to capture your actions automatically, or add a step below.")
                        .font(KeylooTypography.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        Button("Record Steps") {
                            appState.startRecording(into: macro.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(recordingStore.activeTarget != nil)
                        addStepMenu(macroID: macro.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let hasExecuteMacroAction = macro.actions.contains {
                    if case .executeMacro = $0.kind { return true }
                    return false
                }
                let defaultShortcutName = libraryStore.availableShortcuts.first ?? ""
                let firstOtherMacroID = libraryStore.macros.first(where: { $0.id != macro.id })?.id
                let otherMacros: [MacroReference] =
                    hasExecuteMacroAction
                    ? libraryStore.macros.compactMap { m in
                        m.id == macro.id ? nil : MacroReference(id: m.id, name: m.name)
                    }
                    : []

                let latestFailedLog: MacroRunLog? = {
                    guard let latest = macro.runLogs.first,
                        !latest.succeeded,
                        !latest.aborted
                    else {
                        return nil
                    }
                    return latest
                }()

                let selectedInMacro = macro.actions.filter { selectionStore.selectedActionIDs.contains($0.id) }
                let canPasteSteps: Bool = {
                    _ = selectionStore.clipboardRevision
                    return appState.canPasteActions
                }()
                let isRecordingActive = recordingStore.activeTarget != nil

                VStack(spacing: 0) {
                    if selectedInMacro.count > 1 {
                        bulkSelectionBar(macro: macro, selectedActions: selectedInMacro)
                        Divider()
                    }

                    ScrollViewReader { scrollProxy in
                        List(selection: $selectionStore.selectedActionIDs) {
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
                                let stepFailureInfo: ActionStepFailureInfo? = {
                                    guard let failedLog = latestFailedLog,
                                        failedLog.failedActionID == action.id
                                    else {
                                        return nil
                                    }
                                    return ActionStepFailureInfo(
                                        errorKind: failedLog.errorKind ?? .unknown,
                                        message: failedLog.errorMessage ?? "Step failed"
                                    )
                                }()
                                let isHighlighted = selectionStore.highlightedActionID == action.id
                                let isSelected = selectionStore.selectedActionIDs.contains(action.id)

                                ActionRowView(
                                    index: index,
                                    totalCount: macro.actions.count,
                                    action: action,
                                    availableShortcuts: rowShortcuts,
                                    otherMacros: rowOtherMacros,
                                    defaultShortcutName: defaultShortcutName,
                                    firstOtherMacroID: firstOtherMacroID,
                                    failureInfo: stepFailureInfo,
                                    isHighlighted: isHighlighted,
                                    isSelected: isSelected,
                                    canPaste: canPasteSteps,
                                    isRecording: isRecordingActive,
                                    onUpdate: { updated in
                                        appState.updateAction(updated, in: macro.id)
                                    },
                                    onCoalescedUpdate: { updated, coalescingKey in
                                        appState.updateAction(updated, in: macro.id, coalescingKey: coalescingKey)
                                    },
                                    onDelete: {
                                        appState.deleteAction(id: action.id, from: macro.id)
                                    },
                                    onDuplicate: {
                                        appState.duplicateAction(id: action.id, in: macro.id)
                                    },
                                    onToggleEnabled: {
                                        appState.toggleActionEnabled(id: action.id, in: macro.id)
                                    },
                                    onMoveUp: {
                                        if appState.moveActionUp(id: action.id, in: macro.id) {
                                            AccessibilityAnnouncer.shared.announce(
                                                "Moved step \(index + 1) up", priority: .medium)
                                        }
                                    },
                                    onMoveDown: {
                                        if appState.moveActionDown(id: action.id, in: macro.id) {
                                            AccessibilityAnnouncer.shared.announce(
                                                "Moved step \(index + 1) down", priority: .medium)
                                        }
                                    },
                                    onCopy: {
                                        appState.copyAction(id: action.id, in: macro.id)
                                    },
                                    onCut: {
                                        appState.cutAction(id: action.id, in: macro.id)
                                    },
                                    onPasteBelow: {
                                        appState.pasteActions(into: macro.id, at: index + 1)
                                    },
                                    onRecordAbove: {
                                        appState.startRecording(into: macro.id, at: index)
                                    },
                                    onRecordBelow: {
                                        appState.startRecording(into: macro.id, at: index + 1)
                                    },
                                    onInsertAbove: { kind in
                                        appState.insertAction(kind, in: macro.id, at: index)
                                    },
                                    onInsertBelow: { kind in
                                        appState.insertAction(kind, in: macro.id, at: index + 1)
                                    },
                                    onMissingOtherMacro: {
                                        appState.showToast("Create another macro first")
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
                                    hotkeyCaptureCoordinator: appState.hotkeyCaptureCoordinator,
                                    onRefreshShortcuts: {
                                        appState.refreshShortcutsList()
                                    },
                                    onOpenAccessibility: {
                                        appState.permissions.openAccessibilitySettings()
                                    },
                                    onRetryMacro: {
                                        appState.runMacro(macro)
                                    }
                                )
                                .equatable()
                                .id(action.id)
                                .tag(action.id)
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
                        .onAppear {
                            if let targetID = selectionStore.highlightedActionID,
                                macro.actions.contains(where: { $0.id == targetID })
                            {
                                scrollProxy.scrollTo(targetID, anchor: .center)
                                focusedActionID = targetID
                            }
                        }
                        .onChange(of: selectionStore.highlightRevision) { _ in
                            guard let targetID = selectionStore.highlightedActionID,
                                macro.actions.contains(where: { $0.id == targetID })
                            else {
                                return
                            }
                            withAnimation(.easeInOut(duration: 0.2)) {
                                scrollProxy.scrollTo(targetID, anchor: .center)
                            }
                            focusedActionID = targetID
                        }
                    }
                }
            }
        }
    }

    private func bulkSelectionBar(macro: Macro, selectedActions: [MacroAction]) -> some View {
        let selectedIDs = Set(selectedActions.map(\.id))
        let shouldEnable = selectedActions.contains(where: { !$0.isEnabled })
        let canMoveUp = appState.canMoveSelectedActions(in: macro.id, offset: -1)
        let canMoveDown = appState.canMoveSelectedActions(in: macro.id, offset: 1)

        let controls = HStack(spacing: 6) {
            Button(shouldEnable ? "Enable" : "Disable") {
                appState.setActionsEnabled(shouldEnable, ids: selectedIDs, in: macro.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Duplicate") {
                appState.duplicateActions(ids: selectedIDs, in: macro.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            AccessibleIconButton(
                systemImage: "arrow.up",
                label: "Move Selected Steps Up",
                help: "Move Selected Steps Up (⌥⌘↑)"
            ) {
                appState.moveSelectedActions(in: macro.id, offset: -1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!canMoveUp)

            AccessibleIconButton(
                systemImage: "arrow.down",
                label: "Move Selected Steps Down",
                help: "Move Selected Steps Down (⌥⌘↓)"
            ) {
                appState.moveSelectedActions(in: macro.id, offset: 1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!canMoveDown)

            Button("Delete", role: .destructive) {
                appState.deleteActions(ids: selectedIDs, from: macro.id)
            }
            .buttonStyle(.bordered)
            .tint(KeylooTheme.recordFill)
            .controlSize(.small)

            Button("Clear") {
                appState.clearActionSelection()
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel("Clear Selection")
        }

        let countLabel = Text("\(selectedActions.count) steps selected")
            .font(KeylooTypography.footnoteSemibold)
            .foregroundColor(KeylooTheme.accentText)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                countLabel
                Spacer()
                controls
            }
            VStack(alignment: .leading, spacing: 6) {
                countLabel
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(KeylooTheme.accentSubtleFill)
    }

    private func footerBar(macro: Macro) -> some View {
        let controls = HStack(spacing: 10) {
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
                    .font(KeylooTypography.footnoteMedium)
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
        }

        let abortHint = Text(
            "Abort: Esc × 2\(preferencesStore.preferences.enableMouseWiggleAbort ? " or wiggle mouse" : "")"
        )
        .font(KeylooTypography.footnote)
        .foregroundColor(.secondary)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                controls
                Spacer()
                abortHint
            }
            VStack(alignment: .leading, spacing: 6) {
                controls
                abortHint
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.45))
    }

    private func addStepMenu(macroID: UUID) -> some View {
        Menu {
            StepCreationMenuItems(
                defaultShortcutName: libraryStore.availableShortcuts.first ?? "",
                firstOtherMacroID: libraryStore.macros.first(where: { $0.id != macroID })?.id,
                onRefreshShortcuts: {
                    appState.refreshShortcutsList()
                },
                onMissingOtherMacro: {
                    appState.showToast("Create another macro first")
                },
                onSelectKind: { kind in
                    appState.addAction(kind, to: macroID)
                }
            )
        } label: {
            Label("Add Step", systemImage: "plus.circle.fill")
                .font(KeylooTypography.calloutMedium)
        }
        .menuStyle(.borderedButton)
        .fixedSize()
    }

    private func runHistoryButton(logs: [MacroRunLog], macro: Macro) -> some View {
        Button {
            showRunHistory.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                Text("History (\(logs.count))")
            }
            .font(KeylooTypography.footnoteMedium)
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)
        }
        .buttonStyle(.interactiveSubtle(cornerRadius: 6))
        .popover(isPresented: $showRunHistory, arrowEdge: .bottom) {
            runHistoryPopover(logs: logs, macro: macro)
        }
    }

    @ViewBuilder
    private func scopeIcon(_ scope: ShortcutScope) -> some View {
        switch scope {
        case .global:
            Image(systemName: "globe")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(KeylooTheme.accentText)
        case .app(let bundleID, _):
            AppIconView(bundleID: bundleID, size: metrics.appIconSmall)
        case .website:
            Image(systemName: "link")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(KeylooTheme.accentText)
        }
    }

    private func runHistoryPopover(logs: [MacroRunLog], macro: Macro) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(
                "Recent Runs",
                font: KeylooTypography.popoverTitle,
                level: .h1
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(logs) { log in
                        let isFailure = !log.succeeded && !log.aborted
                        let matchingFailedActionID: UUID? = {
                            guard isFailure,
                                let failedID = log.failedActionID,
                                macro.actions.contains(where: { $0.id == failedID })
                            else {
                                return nil
                            }
                            return failedID
                        }()

                        let detailText =
                            log.errorMessage
                            ?? "\(log.executedActionCount) steps · \(String(format: "%.2fs", log.durationSeconds))"
                        let logSummary = HStack(alignment: .top, spacing: 8) {
                            Image(
                                systemName: log.succeeded
                                    ? "checkmark.circle.fill" : (log.aborted ? "stop.circle.fill" : "xmark.circle.fill")
                            )
                            .foregroundColor(
                                log.succeeded
                                    ? KeylooTheme.statusSuccess
                                    : (log.aborted ? KeylooTheme.statusWarning : KeylooTheme.recordIcon)
                            )
                            .font(KeylooTypography.controlIcon)
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(log.startedAt, style: .time)
                                        .font(KeylooTypography.footnoteMedium)
                                    if isFailure, let stepIndex = log.failedStepIndex {
                                        Text("Step \(stepIndex)")
                                            .font(KeylooTypography.captionSemibold)
                                            .foregroundColor(KeylooTheme.recordText)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(KeylooTheme.destructiveSubtleFill))
                                    }
                                }
                                if isFailure,
                                    let actionSummary = log.failedActionSummary?.trimmingCharacters(
                                        in: .whitespacesAndNewlines
                                    ),
                                    !actionSummary.isEmpty
                                {
                                    Text(actionSummary)
                                        .font(KeylooTypography.captionMedium)
                                        .foregroundColor(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text(detailText)
                                    .font(KeylooTypography.caption)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }

                        HStack(alignment: .center, spacing: 8) {
                            if let failedID = matchingFailedActionID {
                                Button {
                                    showRunHistory = false
                                    appState.highlightAction(id: failedID, in: macro.id)
                                } label: {
                                    logSummary
                                }
                                .buttonStyle(.interactiveRow(cornerRadius: 6))
                                .help("Highlight failing step")
                                .accessibilityLabel(
                                    log.failedStepIndex.map { "Inspect failed step \($0)" } ?? "Inspect failed step"
                                )
                            } else {
                                logSummary
                            }

                            if isFailure {
                                Button("Retry") {
                                    showRunHistory = false
                                    appState.runMacro(macro)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .accessibilityLabel("Retry \(macro.name)")
                            }
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                                .fill(Color(nsColor: NSColor.controlBackgroundColor))
                        )
                    }
                }
            }
            .frame(
                minHeight: KeylooLayoutBounds.runHistoryPopoverListMinHeight,
                maxHeight: KeylooLayoutBounds.runHistoryPopoverListMaxHeight
            )
        }
        .padding(12)
        .frame(
            minWidth: KeylooLayoutBounds.runHistoryPopoverMinWidth,
            idealWidth: KeylooLayoutBounds.runHistoryPopoverIdealWidth,
            maxWidth: KeylooLayoutBounds.runHistoryPopoverMaxWidth
        )
    }
}

@MainActor
private struct DetailRecordButton: View {
    let macroID: UUID
    let recorder: MacroRecorder
    @ObservedObject var recordingStore: RecordingStore
    let onToggle: () -> Void
    @State private var isRecording: Bool

    init(
        macroID: UUID,
        recorder: MacroRecorder,
        recordingStore: RecordingStore,
        onToggle: @escaping () -> Void
    ) {
        self.macroID = macroID
        self.recorder = recorder
        self.recordingStore = recordingStore
        self.onToggle = onToggle
        self._isRecording = State(initialValue: recorder.isRecording)
    }

    private var isActiveTarget: Bool {
        isRecording && recordingStore.activeTarget?.macroID == macroID
    }

    private var isDisabled: Bool {
        isRecording && recordingStore.activeTarget?.macroID != macroID
    }

    var body: some View {
        Button(action: onToggle) {
            Label {
                Text(isActiveTarget ? "Stop" : "Record Steps")
            } icon: {
                Image(systemName: isActiveTarget ? "stop.fill" : "record.circle")
                    .foregroundColor(isActiveTarget ? KeylooTheme.onAccentText : KeylooTheme.recordIcon)
            }
            .font(KeylooTypography.calloutMedium)
            .foregroundColor(isActiveTarget ? KeylooTheme.onAccentText : KeylooTheme.recordText)
        }
        .buttonStyle(.bordered)
        .tint(isActiveTarget ? KeylooTheme.recordFill : nil)
        .controlSize(.regular)
        .disabled(isDisabled)
        .help(isActiveTarget ? "Stop recording" : "Record and append steps to this macro")
        .onReceive(recorder.$isRecording.removeDuplicates()) { recording in
            isRecording = recording
        }
    }
}
