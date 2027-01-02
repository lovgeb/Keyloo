import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct MacroListSidebar: View {
    private let appState: AppState
    @ObservedObject private var libraryStore: MacroLibraryStore
    @ObservedObject private var selectionStore: MacroSelectionStore
    @ObservedObject private var searchStore: MacroSearchStore
    @ObservedObject private var preferencesStore: PreferencesStore

    public init(appState: AppState) {
        self.appState = appState
        self._libraryStore = ObservedObject(wrappedValue: appState.libraryStore)
        self._selectionStore = ObservedObject(wrappedValue: appState.selectionStore)
        self._searchStore = ObservedObject(wrappedValue: appState.searchStore)
        self._preferencesStore = ObservedObject(wrappedValue: appState.preferencesStore)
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
                    .buttonStyle(.interactiveIcon(cornerRadius: 6))
                }
            }
            .frame(minHeight: 24)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .keylooInputSurface()
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            if filteredMacros.isEmpty {
                if libraryStore.macros.isEmpty {
                    emptyLibraryState
                } else {
                    emptySearchState
                }
            } else {
                List(selection: $selectionStore.selectedMacroID) {
                    ForEach(filteredMacros) { macro in
                        let canMoveUp = appState.canMoveMacro(id: macro.id, offset: -1)
                        let canMoveDown = appState.canMoveMacro(id: macro.id, offset: 1)
                        let conflicts = macro.keyboardShortcut != nil ? appState.hotkeyConflicts(for: macro) : []

                        MacroSidebarRow(
                            macro: macro,
                            isSelected: selectionStore.selectedMacroID == macro.id,
                            conflicts: conflicts
                        )
                        .tag(macro.id)
                        .accessibilityAction(named: Text(macro.isEnabled ? "Disable Macro" : "Enable Macro")) {
                            appState.toggleMacroEnabled(id: macro.id)
                        }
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
                            Button(macro.isEnabled ? "Disable Macro" : "Enable Macro") {
                                appState.toggleMacroEnabled(id: macro.id)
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
                            Button(
                                preferencesStore.preferences.enableURLTriggers
                                    ? "Copy Run URL"
                                    : "Copy Run URL (URL Triggers Off)"
                            ) {
                                Task {
                                    _ = await appState.copyRunURL(for: macro)
                                }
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
            }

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

                SidebarRecordButton(
                    recorder: appState.recorder,
                    recordingStore: appState.recordingStore
                ) {
                    appState.toggleQuickRecord()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.6))
        }
    }

    private var emptyLibraryState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(KeylooTypography.bannerIcon)
                .foregroundColor(.secondary)
                .frame(width: 40, height: 40)
                .keylooCardSurface()
                .accessibilityHidden(true)

            SectionHeading(
                "No macros yet",
                font: KeylooTypography.sectionHeader,
                level: .h2
            )

            Text("Click New or Record New below to create your first macro.")
                .font(KeylooTypography.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySearchState: some View {
        let trimmedQuery = searchStore.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(KeylooTypography.bannerIcon)
                .foregroundColor(.secondary)
                .frame(width: 40, height: 40)
                .keylooCardSurface()
                .accessibilityHidden(true)

            SectionHeading(
                "No matching macros",
                font: KeylooTypography.sectionHeader,
                level: .h2
            )

            Text("No macros match \"\(trimmedQuery)\".")
                .font(KeylooTypography.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("Clear Search") {
                searchStore.searchQuery = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    @ObservedObject var recordingStore: RecordingStore
    let action: () -> Void
    @State private var isRecording: Bool

    init(recorder: MacroRecorder, recordingStore: RecordingStore, action: @escaping () -> Void) {
        self.recorder = recorder
        self.recordingStore = recordingStore
        self.action = action
        self._isRecording = State(initialValue: recorder.isRecording)
    }

    private var isActiveTarget: Bool {
        isRecording && recordingStore.activeTarget == .newMacro
    }

    private var isDisabled: Bool {
        isRecording && recordingStore.activeTarget != .newMacro
    }

    var body: some View {
        Button(action: action) {
            Label(
                isActiveTarget ? "Stop" : "Record New",
                systemImage: isActiveTarget ? "stop.fill" : "circle.fill"
            )
            .font(KeylooTypography.calloutSemibold)
            .foregroundColor(KeylooTheme.onAccentText)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(KeylooTheme.recordFill)
        .controlSize(.small)
        .disabled(isDisabled)
        .help(isActiveTarget ? "Stop recording" : "Record a new macro")
        .onReceive(recorder.$isRecording.removeDuplicates()) { recording in
            isRecording = recording
        }
    }
}

private struct MacroSidebarRow: View {
    private enum ConflictBadgeKind {
        case globalActionCollision
        case sharedPaletteTie
        case missingModifier

        var iconName: String {
            switch self {
            case .globalActionCollision:
                return "exclamationmark.triangle.fill"
            case .sharedPaletteTie:
                return "square.stack.fill"
            case .missingModifier:
                return "info.circle.fill"
            }
        }

        func iconColor(isActiveSelection: Bool) -> Color {
            if isActiveSelection {
                return KeylooTheme.onAccentText
            }
            switch self {
            case .globalActionCollision:
                return KeylooTheme.recordIcon
            case .sharedPaletteTie, .missingModifier:
                return KeylooTheme.statusWarning
            }
        }

        func borderColor(isActiveSelection: Bool) -> Color {
            if isActiveSelection {
                return KeylooTheme.onAccentText.opacity(0.45)
            }
            switch self {
            case .globalActionCollision:
                return KeylooTheme.recordIcon.opacity(0.75)
            case .sharedPaletteTie, .missingModifier:
                return KeylooTheme.statusWarning.opacity(0.75)
            }
        }

        var accessibilitySummary: String {
            switch self {
            case .globalActionCollision:
                return "global hotkey collision"
            case .sharedPaletteTie:
                return "shared hotkey opens Conflict Palette"
            case .missingModifier:
                return "missing modifier warning"
            }
        }
    }

    @Environment(\.controlActiveState) private var controlActiveState
    let macro: Macro
    let isSelected: Bool
    let conflicts: [HotkeyConflict]
    var metrics = KeylooScaledMetrics()

    private var isActiveSelection: Bool {
        isSelected && controlActiveState != .inactive
    }

    private var isInactiveSelection: Bool {
        isSelected && controlActiveState == .inactive
    }

    private var conflictBadgeKind: ConflictBadgeKind? {
        guard !conflicts.isEmpty else { return nil }
        if conflicts.contains(where: {
            if case .reservedGlobalAction = $0 { return true }
            return false
        }) {
            return .globalActionCollision
        }
        if conflicts.contains(where: {
            if case .duplicateMacro = $0 { return true }
            return false
        }) {
            return .sharedPaletteTie
        }
        return .missingModifier
    }

    private var conflictTooltip: String {
        var lines = conflicts.map(\.message)
        if conflictBadgeKind == .sharedPaletteTie {
            lines.append("Pressing this hotkey opens the Conflict Palette.")
        }
        return lines.joined(separator: "\n")
    }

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
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                        .fill(
                            isActiveSelection
                                ? KeylooTheme.selectedRowPillFill
                                : (isInactiveSelection
                                    ? KeylooTheme.inactiveSelectedRowPillFill
                                    : KeylooTheme.accentSubtleFill)
                        )
                        .frame(width: metrics.appIconRow, height: metrics.appIconRow)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(KeylooTypography.smallIconSemibold)
                                .foregroundColor(
                                    isActiveSelection ? KeylooTheme.onAccentText : KeylooTheme.selectedAccent
                                )
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(macro.name)
                    .font(KeylooTypography.bodyMedium)
                    .foregroundColor(
                        isActiveSelection
                            ? KeylooTheme.onAccentText
                            : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowText : .primary)
                    )
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(macro.isEnabled ? macro.name : "\(macro.name), disabled")
                HStack(spacing: 6) {
                    Text("\(macro.actions.count) \(macro.actions.count == 1 ? "step" : "steps")")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(
                            isActiveSelection
                                ? KeylooTheme.selectedRowSubtitle
                                : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowSubtitle : .secondary)
                        )
                    if !macro.isEnabled {
                        Text("· Disabled")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(
                                isActiveSelection
                                    ? KeylooTheme.selectedRowSubtitle
                                    : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowSubtitle : .secondary)
                            )
                    }
                    if !macro.keyboardShortcutScope.isGlobal {
                        Text("· \(macro.keyboardShortcutScope.displayName)")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(
                                isActiveSelection
                                    ? KeylooTheme.selectedRowSubtitle
                                    : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowSubtitle : .secondary)
                            )
                            .lineLimit(2)
                    }
                }
            }

            Spacer(minLength: 4)

            if let shortcut = macro.keyboardShortcut {
                let badgeKind = conflictBadgeKind
                HStack(spacing: 4) {
                    if let badgeKind {
                        Image(systemName: badgeKind.iconName)
                            .font(KeylooTypography.caption2Semibold)
                            .foregroundColor(badgeKind.iconColor(isActiveSelection: isActiveSelection))
                            .accessibilityHidden(true)
                    }
                    Text(shortcut.displayString)
                        .font(KeylooTypography.captionRoundedSemibold)
                        .foregroundColor(
                            isActiveSelection
                                ? KeylooTheme.onAccentText
                                : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowText : .secondary)
                        )
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(
                            isActiveSelection
                                ? KeylooTheme.selectedRowPillFill
                                : (isInactiveSelection
                                    ? KeylooTheme.inactiveSelectedRowPillFill
                                    : Color(nsColor: NSColor.textBackgroundColor))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(
                            badgeKind?.borderColor(isActiveSelection: isActiveSelection)
                                ?? (isActiveSelection
                                    ? KeylooTheme.onAccentText.opacity(0.28)
                                    : (isInactiveSelection
                                        ? KeylooTheme.controlBorder
                                        : Color(nsColor: NSColor.separatorColor))),
                            lineWidth: badgeKind != nil ? 1.0 : 0.6
                        )
                )
                .help(badgeKind != nil ? conflictTooltip : shortcut.displayString)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    badgeKind.map { "Shortcut \(shortcut.displayString), \($0.accessibilitySummary)" }
                        ?? "Shortcut \(shortcut.displayString)"
                )
            }
        }
        .opacity(macro.isEnabled ? 1.0 : 0.55)
        .padding(.vertical, 3)
    }
}
