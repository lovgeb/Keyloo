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
        let sections = searchStore.sections(from: libraryStore.macros) { macro in
            appState.hotkeyConflicts(for: macro)
        }

        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(KeylooTypography.controlIcon)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                TextField("Search name or hotkey", text: $searchStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(KeylooTypography.callout)
                    .accessibilityLabel("Search macros")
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
            .padding(.bottom, 6)

            // Compact filter, sort, and grouping control bar
            sidebarControlBar
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            if sections.isEmpty {
                if libraryStore.macros.isEmpty {
                    emptyLibraryState
                } else {
                    emptySearchState
                }
            } else {
                List(selection: $selectionStore.selectedMacroID) {
                    if sections.count == 1, let onlySection = sections.first, onlySection.kind == .flat {
                        ForEach(onlySection.macros) { macro in
                            sidebarRow(for: macro)
                        }
                        .onMove { source, destination in
                            if searchStore.canManuallyReorderMacros {
                                appState.moveMacros(
                                    inSectionMacroIDs: onlySection.macros.map(\.id),
                                    from: source,
                                    to: destination
                                )
                            }
                        }
                    } else {
                        ForEach(sections) { section in
                            let isCollapsed = searchStore.isSectionCollapsed(section.id)
                            Section {
                                if !isCollapsed {
                                    ForEach(section.macros) { macro in
                                        sidebarRow(for: macro)
                                    }
                                    .onMove { source, destination in
                                        if searchStore.canManuallyReorderMacros {
                                            appState.moveMacros(
                                                inSectionMacroIDs: section.macros.map(\.id),
                                                from: source,
                                                to: destination
                                            )
                                        }
                                    }
                                }
                            } header: {
                                SidebarSectionHeader(
                                    section: section,
                                    isCollapsed: isCollapsed
                                ) {
                                    searchStore.toggleSectionCollapsed(section.id)
                                }
                            }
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

    private var sidebarControlBar: some View {
        let isFilterActive = searchStore.scopeFilter != .all
        let isCustomSort = searchStore.sortOrder != .manual
        let isGrouped = searchStore.groupingMode == .byScope

        return HStack(spacing: 6) {
            Menu {
                Picker("Filter Macros", selection: $searchStore.scopeFilter) {
                    ForEach(MacroScopeFilter.allCases) { filter in
                        Label(filter.displayName, systemImage: filter.systemImage)
                            .tag(filter)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Image(
                        systemName: isFilterActive
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                    .font(KeylooTypography.smallIcon)
                    .foregroundColor(isFilterActive ? KeylooTheme.accentText : .secondary)
                    .accessibilityHidden(true)

                    Text(searchStore.scopeFilter.displayName)
                        .font(KeylooTypography.footnoteMedium)
                        .foregroundColor(isFilterActive ? KeylooTheme.accentText : .primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.pill, style: .continuous)
                        .fill(isFilterActive ? KeylooTheme.accentSubtleFill : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.pill, style: .continuous)
                        .stroke(
                            isFilterActive ? KeylooTheme.accentText.opacity(0.4) : KeylooTheme.controlBorder,
                            lineWidth: KeylooTheme.BorderWidth.hairline
                        )
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Filter macros by scope, pinned status, or hotkey conflicts")
            .accessibilityLabel("Filter macros")
            .accessibilityValue(searchStore.scopeFilter.displayName)

            Spacer(minLength: 4)

            AccessibleIconMenu(
                systemImage: "arrow.up.arrow.down",
                label: "Sort macros",
                help: "Sort macros (\(searchStore.sortOrder.displayName))",
                iconFont: KeylooTypography.smallIcon,
                iconColor: isCustomSort ? KeylooTheme.accentText : .secondary,
                iconSize: CGSize(width: 24, height: 22)
            ) {
                Picker("Sort Order", selection: $searchStore.sortOrder) {
                    ForEach(MacroSortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityValue(searchStore.sortOrder.displayName)

            AccessibleIconButton(
                systemImage: isGrouped ? "list.bullet.indent" : "list.bullet",
                label: "Group macros",
                help: isGrouped
                    ? "Grouped by scope — click to show flat list"
                    : "Flat list — click to group by scope",
                iconFont: KeylooTypography.smallIcon,
                iconColor: isGrouped ? KeylooTheme.accentText : .secondary
            ) {
                searchStore.groupingMode = isGrouped ? .flat : .byScope
            }
            .buttonStyle(.interactiveIcon(cornerRadius: 6, minWidth: 24, minHeight: 22))
            .accessibilityValue(searchStore.groupingMode.displayName)
        }
    }

    @ViewBuilder
    private func sidebarRow(for macro: Macro) -> some View {
        let canMoveUp = appState.canMoveMacro(id: macro.id, offset: -1)
        let canMoveDown = appState.canMoveMacro(id: macro.id, offset: 1)
        let conflicts = macro.keyboardShortcut != nil ? appState.hotkeyConflicts(for: macro) : []
        let pinActionTitle = macro.isPinned ? "Unpin Macro" : "Pin Macro"

        MacroSidebarRow(
            macro: macro,
            isSelected: selectionStore.selectedMacroID == macro.id,
            conflicts: conflicts
        )
        .tag(macro.id)
        .accessibilityAction(named: Text(pinActionTitle)) {
            togglePin(macro)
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
            Divider()
            Button(pinActionTitle) {
                togglePin(macro)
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
        let hasQuery = !trimmedQuery.isEmpty
        let hasScopeFilter = searchStore.scopeFilter != .all
        let message: String
        if hasQuery && hasScopeFilter {
            message = "No \(searchStore.scopeFilter.displayName.lowercased()) macros match \"\(trimmedQuery)\"."
        } else if hasScopeFilter {
            message = "No macros match the \(searchStore.scopeFilter.displayName) filter."
        } else {
            message = "No macros match \"\(trimmedQuery)\"."
        }
        let iconName = hasScopeFilter && !hasQuery ? "line.3.horizontal.decrease.circle" : "magnifyingglass"
        let buttonTitle = hasScopeFilter ? "Clear Filters" : "Clear Search"

        return VStack(spacing: 8) {
            Image(systemName: iconName)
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

            Text(message)
                .font(KeylooTypography.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button(buttonTitle) {
                searchStore.clearFilters()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)
            .help("Clear search query and reset sidebar filter")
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

    private func togglePin(_ macro: Macro) {
        let wasPinned = macro.isPinned
        appState.togglePinMacro(id: macro.id)
        let action = wasPinned ? "Unpinned" : "Pinned"
        AccessibilityAnnouncer.shared.announce("\(action) \(macro.name)", priority: .medium)
    }
}

private struct SidebarSectionHeader: View {
    let section: MacroSidebarSection
    let isCollapsed: Bool
    let onToggle: () -> Void

    var body: some View {
        let countLabel = "\(section.macros.count) \(section.macros.count == 1 ? "macro" : "macros")"

        Button(action: onToggle) {
            HStack(spacing: 5) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(KeylooTypography.caption2Semibold)
                    .foregroundColor(.secondary)
                    .frame(width: 10)
                    .accessibilityHidden(true)

                Image(systemName: section.systemImage)
                    .font(KeylooTypography.captionSemibold)
                    .foregroundColor(section.kind == .pinned ? KeylooTheme.accentText : .secondary)
                    .accessibilityHidden(true)

                Text(section.title)
                    .font(KeylooTypography.footnoteSemibold)
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(section.macros.count)")
                    .font(KeylooTypography.captionRoundedSemibold)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.interactiveSubtle(cornerRadius: 5, minHeight: 22))
        .help(isCollapsed ? "Expand \(section.title)" : "Collapse \(section.title)")
        .accessibilityLabel("\(section.title), \(countLabel)")
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
        .accessibilityHint(isCollapsed ? "Expand section" : "Collapse section")
        .semanticHeading(.h3)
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
                HStack(spacing: 4) {
                    if macro.isPinned {
                        Image(systemName: "pin.fill")
                            .font(KeylooTypography.caption2Semibold)
                            .foregroundColor(
                                isActiveSelection
                                    ? KeylooTheme.onAccentText
                                    : (isInactiveSelection
                                        ? KeylooTheme.inactiveSelectedRowText
                                        : KeylooTheme.accentText)
                            )
                            .help("Pinned macro")
                            .accessibilityLabel("Pinned")
                    }
                    Text(macro.name)
                        .font(KeylooTypography.bodyMedium)
                        .foregroundColor(
                            isActiveSelection
                                ? KeylooTheme.onAccentText
                                : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowText : .primary)
                        )
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Text("\(macro.actions.count) \(macro.actions.count == 1 ? "step" : "steps")")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(
                            isActiveSelection
                                ? KeylooTheme.selectedRowSubtitle
                                : (isInactiveSelection ? KeylooTheme.inactiveSelectedRowSubtitle : .secondary)
                        )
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
        .padding(.vertical, 3)
    }
}
