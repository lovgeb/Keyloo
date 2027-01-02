import AppKit
import KeylooCore
import SwiftUI

public final class QuickLauncherPanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: KeylooLayoutBounds.quickLauncherIdealSize,
            styleMask: [.titled, .resizable, .fullSizeContentView],
            sizingOptions: [.minSize, .maxSize],
            isInteractive: true,
            makePlaceholderContent: {
                AnyView(
                    EmptyView().frame(
                        minWidth: KeylooLayoutBounds.quickLauncherMinSize.width,
                        idealWidth: KeylooLayoutBounds.quickLauncherIdealSize.width,
                        maxWidth: KeylooLayoutBounds.quickLauncherMaxSize.width,
                        minHeight: KeylooLayoutBounds.quickLauncherMinSize.height,
                        idealHeight: KeylooLayoutBounds.quickLauncherIdealSize.height,
                        maxHeight: KeylooLayoutBounds.quickLauncherMaxSize.height
                    )
                )
            }
        )
        minSize = KeylooLayoutBounds.quickLauncherMinSize
        maxSize = KeylooLayoutBounds.quickLauncherMaxSize
    }

    public func positionAndFocus() {
        let appState = self.appState
        mountContentIfNeeded {
            AnyView(
                QuickLauncherView(
                    appState: appState,
                    libraryStore: appState.libraryStore,
                    launcherStore: appState.launcherStore
                )
            )
        }
        presentCenteredInUpperThird()
    }

    public override func resignKey() {
        super.resignKey()
        if appState.isQuickLauncherVisible {
            appState.hideQuickLauncher(restorePreviousApp: false)
        }
    }
}

@MainActor
private struct QuickLauncherView: View {
    private enum FocusTarget: Hashable {
        case search
        case row(UUID)
        case closeButton
    }

    private static let previewAutoHideWidthThreshold: CGFloat = KeylooLayoutBounds.quickLauncherMinSize.width + 20
    private static let footerShortcutHint = "↑↓  ↩ Run  ⇧↩ Repeat  ⌘E Edit  ⌘I Preview  ⌘⇧C URL  ⎋"

    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore
    @ObservedObject var launcherStore: LauncherStore
    @State private var query: String = ""
    @State private var scopeFilter: QuickLauncherScopeFilter = .all
    @State private var isPreviewVisible: Bool = true
    @State private var selectedIndex: Int = 0
    @State private var cachedResults: [QuickLauncherResult] = []
    @State private var inlineStatusMessage: String?
    @State private var inlineStatusIsError: Bool = false
    @State private var inlineStatusTask: Task<Void, Never>?
    @FocusState private var focusedField: FocusTarget?
    var metrics = KeylooScaledMetrics()

    var body: some View {
        VStack(spacing: 0) {
            // Search box
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(KeylooTypography.searchInputIcon)
                    .foregroundColor(KeylooTheme.accentText)

                TextField("Search macros by name or hotkey…", text: $query)
                    .textFieldStyle(.plain)
                    .font(KeylooTypography.searchInput)
                    .focused($focusedField, equals: .search)
                    .onSubmit {
                        if focusedField == .search {
                            runSelected()
                        }
                    }
                    .onChange(of: query) { newQuery in
                        selectedIndex = 0
                        refreshResults(query: newQuery)
                    }

                Picker("Scope Filter", selection: $scopeFilter) {
                    ForEach(QuickLauncherScopeFilter.allCases) { filter in
                        Text(filter.displayName).tag(filter)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Scope filter")
                .onChange(of: scopeFilter) { newFilter in
                    selectedIndex = 0
                    refreshResults(scopeFilter: newFilter)
                }

                Button {
                    appState.hideQuickLauncher(restorePreviousApp: true)
                } label: {
                    KeycapBadge("ESC", size: .compact)
                }
                .buttonStyle(.interactiveSubtle(cornerRadius: 5, isFocused: focusedField == .closeButton))
                .focused($focusedField, equals: .closeButton)
                .accessibilityLabel("Close Quick Launcher")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if cachedResults.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: libraryStore.macros.isEmpty ? "bolt.slash" : "magnifyingglass")
                        .font(KeylooTypography.emptyStateIcon)
                        .foregroundColor(.secondary.opacity(0.5))
                        .accessibilityHidden(true)

                    if libraryStore.macros.isEmpty {
                        Text("No macros yet")
                            .font(KeylooTypography.bodyMedium)
                            .foregroundColor(.secondary)
                        Button("Create Macro") {
                            appState.hideQuickLauncher(restorePreviousApp: false)
                            appState.createMacro()
                            appState.onShowMainWindow?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Text(emptyStateTitle)
                            .font(KeylooTypography.bodyMedium)
                            .foregroundColor(.secondary)
                        if let subtitle = emptyStateSubtitle {
                            Text(subtitle)
                                .font(KeylooTypography.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Button(emptyStateResetButtonTitle) {
                            query = ""
                            scopeFilter = .all
                            focusedField = .search
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let showsPreview = isPreviewVisible && geometry.size.width > Self.previewAutoHideWidthThreshold
                    HStack(spacing: 0) {
                        resultsList
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if showsPreview, let macro = selectedMacro {
                            Divider()
                            previewPane(for: macro)
                                .frame(width: min(260, max(210, floor(geometry.size.width * 0.4))))
                                .frame(maxHeight: .infinity)
                        }
                    }
                }
            }

            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    footerLeading
                    Spacer(minLength: 8)
                    Text(Self.footerShortcutHint)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    footerLeading
                    Text(Self.footerShortcutHint)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(
            minWidth: KeylooLayoutBounds.quickLauncherMinSize.width,
            idealWidth: KeylooLayoutBounds.quickLauncherIdealSize.width,
            maxWidth: KeylooLayoutBounds.quickLauncherMaxSize.width,
            minHeight: KeylooLayoutBounds.quickLauncherMinSize.height,
            idealHeight: KeylooLayoutBounds.quickLauncherIdealSize.height,
            maxHeight: KeylooLayoutBounds.quickLauncherMaxSize.height
        )
        .keylooFloatingPanelSurface(cornerRadius: 16, lineWidth: 0.8)
        .onAppear {
            resetLauncherSession()
        }
        .onDisappear {
            inlineStatusTask?.cancel()
            inlineStatusTask = nil
        }
        .onChange(of: launcherStore.isQuickLauncherVisible) { isVisible in
            if isVisible {
                resetLauncherSession()
            } else {
                focusedField = nil
            }
        }
        .onChange(of: focusedField) { newFocus in
            if case .row(let id) = newFocus,
                let idx = cachedResults.firstIndex(where: { $0.id == id }),
                idx != selectedIndex
            {
                selectedIndex = idx
            }
        }
        .onChange(of: libraryStore.macros) { _ in
            refreshResults()
        }
        .onChange(of: launcherStore.activeAppWhenLauncherOpened) { _ in
            refreshResults()
        }
        .onChange(of: launcherStore.activeWebsiteWhenLauncherOpened) { _ in
            refreshResults()
        }
        .background(
            KeyHandlingBridge(isActive: launcherStore.isQuickLauncherVisible) { event in
                let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
                let mods = event.modifierFlags.intersection(relevantModifiers)
                let blockedModifiers: NSEvent.ModifierFlags = [.command, .control]
                let hasBlockedModifier = !event.modifierFlags.isDisjoint(with: blockedModifiers)

                switch event.keyCode {
                case KeyCode.downArrow.virtualKeyCode:
                    guard !hasBlockedModifier else { return false }
                    if !cachedResults.isEmpty {
                        selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                            from: selectedIndex,
                            direction: .down,
                            resultCount: cachedResults.count
                        )
                    }
                    return true
                case KeyCode.upArrow.virtualKeyCode:
                    guard !hasBlockedModifier else { return false }
                    if !cachedResults.isEmpty {
                        selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                            from: selectedIndex,
                            direction: .up,
                            resultCount: cachedResults.count
                        )
                    }
                    return true
                case KeyCode.escape.virtualKeyCode:
                    appState.hideQuickLauncher(restorePreviousApp: true)
                    return true
                case KeyCode.return.virtualKeyCode, KeyCode.keypadEnter.virtualKeyCode:
                    if mods == .shift {
                        repeatSelected()
                        return true
                    }
                    return false
                case KeyCode.e.virtualKeyCode:
                    if mods == .command {
                        editSelected()
                        return true
                    }
                    return false
                case KeyCode.i.virtualKeyCode:
                    if mods == .command {
                        isPreviewVisible.toggle()
                        return true
                    }
                    return false
                case KeyCode.c.virtualKeyCode:
                    if mods == [.command, .shift] {
                        copyRunURLSelected()
                        return true
                    }
                    return false
                default:
                    return false
                }
            }
        )
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(cachedResults.enumerated()), id: \.element.id) { idx, item in
                        let isSelected = idx == selectedIndex
                        let isFocused = focusedField == .row(item.id)
                        Button {
                            selectedIndex = idx
                            appState.runMacroFromLauncher(item.macro)
                        } label: {
                            launcherRow(item: item, isSelected: isSelected)
                        }
                        .buttonStyle(
                            InteractiveRowButtonStyle(
                                isSelected: isSelected,
                                cornerRadius: 9,
                                prominence: .filled,
                                isFocused: isFocused
                            )
                        )
                        .focused($focusedField, equals: .row(item.id))
                        .id(item.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .contextMenu {
                            Button("Run") {
                                appState.runMacroFromLauncher(item.macro)
                            }
                            Button("Repeat…") {
                                appState.repeatMacroFromLauncher(item.macro)
                            }
                            Button("Edit in Keyloo") {
                                appState.editMacroFromLauncher(item.macro)
                            }
                            Divider()
                            Button("Copy Run URL") {
                                copyRunURL(for: item.macro)
                            }
                        }
                    }
                }
                .padding(8)
            }
            .onChange(of: selectedIndex) { newIdx in
                if newIdx >= 0 && newIdx < cachedResults.count {
                    proxy.scrollTo(cachedResults[newIdx].id, anchor: .center)
                    announceSelection(at: newIdx)
                }
            }
        }
    }

    private func previewPane(for macro: Macro) -> some View {
        let enabledCount = macro.actions.filter(\.isEnabled).count
        let latestRun = macro.runLogs.max(by: { $0.startedAt < $1.startedAt })

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(macro.name)
                    .font(KeylooTypography.calloutSemibold)
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    previewScopeIcon(macro.keyboardShortcutScope)
                    Text(macro.keyboardShortcutScope.displayName)
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let shortcut = macro.keyboardShortcut {
                        KeycapBadge(shortcut.displayString, size: .compact)
                    }
                }

                HStack(spacing: 5) {
                    if let latestRun = latestRun {
                        Image(
                            systemName: latestRun.succeeded
                                ? "checkmark.circle.fill"
                                : (latestRun.aborted ? "stop.circle.fill" : "xmark.circle.fill")
                        )
                        .font(KeylooTypography.caption)
                        .foregroundColor(
                            latestRun.succeeded
                                ? KeylooTheme.statusSuccess
                                : (latestRun.aborted ? KeylooTheme.statusWarning : KeylooTheme.recordIcon)
                        )
                        .accessibilityHidden(true)
                        Text("Last run \(latestRun.startedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(KeylooTypography.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Image(systemName: "clock")
                            .font(KeylooTypography.caption)
                            .foregroundColor(.secondary)
                            .accessibilityHidden(true)
                        Text("Never run")
                            .font(KeylooTypography.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(12)

            Divider()

            HStack {
                Text(
                    enabledCount < macro.actions.count
                        ? "STEPS (\(enabledCount)/\(macro.actions.count))"
                        : "STEPS (\(macro.actions.count))"
                )
                .font(KeylooTypography.captionSemibold)
                .foregroundColor(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if macro.actions.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(KeylooTypography.bannerIcon)
                        .foregroundColor(.secondary.opacity(0.55))
                        .accessibilityHidden(true)
                    Text("No steps configured")
                        .font(KeylooTypography.footnoteMedium)
                        .foregroundColor(.secondary)
                    Text("Press ⌘E to add actions in Keyloo.")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(macro.actions.enumerated()), id: \.element.id) { index, action in
                            previewStepRow(index: index, action: action)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
        }
        .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.35))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Macro preview")
    }

    @ViewBuilder
    private func previewScopeIcon(_ scope: ShortcutScope) -> some View {
        switch scope {
        case .global:
            Image(systemName: "globe")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
        case .app(let bundleID, _):
            AppIconView(bundleID: bundleID, size: metrics.appIconSmall)
        case .website:
            Image(systemName: "link")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
        }
    }

    private func previewStepRow(index: Int, action: MacroAction) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(index + 1).")
                .font(KeylooTypography.caption2)
                .foregroundColor(.secondary)
                .frame(minWidth: 16, alignment: .trailing)

            Image(systemName: action.kind.sfSymbolName)
                .font(KeylooTypography.smallIcon)
                .foregroundColor(action.isEnabled ? KeylooTheme.accentText : .secondary)
                .frame(width: 14, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(action.summary)
                    .font(KeylooTypography.footnote)
                    .foregroundColor(action.isEnabled ? .primary : .secondary)
                    .strikethrough(!action.isEnabled, color: .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !action.isEnabled {
                    Text("Disabled")
                        .font(KeylooTypography.caption2Semibold)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                }
            }
        }
        .opacity(action.isEnabled ? 1.0 : 0.72)
        .accessibilityElement(children: .combine)
    }

    private var hasActiveContext: Bool {
        launcherStore.activeAppWhenLauncherOpened != nil || launcherStore.activeWebsiteWhenLauncherOpened != nil
    }

    private var emptyStateTitle: String {
        if scopeFilter == .currentContext && !hasActiveContext {
            return "No active app or website"
        }
        return "No matching macros"
    }

    private var emptyStateSubtitle: String? {
        if scopeFilter == .currentContext && !hasActiveContext {
            return "Switch to an app or website, or reset the scope filter."
        }
        return nil
    }

    private var emptyStateResetButtonTitle: String {
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasQuery && scopeFilter != .all {
            return "Clear Search & Filter"
        }
        if scopeFilter != .all {
            return "Show All Macros"
        }
        return "Clear Search"
    }

    private func launcherRow(item: QuickLauncherResult, isSelected: Bool) -> some View {
        HStack(spacing: metrics.sectionSpacing) {
            ZStack {
                if case .app(let bundleID, _) = item.macro.keyboardShortcutScope {
                    AppIconView(bundleID: bundleID, size: metrics.appIconRow)
                } else {
                    RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                        .fill(isSelected ? KeylooTheme.selectedRowPillFill : KeylooTheme.accentSubtleFill)
                        .frame(width: metrics.appIconRow, height: metrics.appIconRow)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(KeylooTypography.smallIconSemibold)
                                .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.macro.name)
                        .font(KeylooTypography.bodySemibold)
                        .foregroundColor(isSelected ? KeylooTheme.onAccentText : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let badgeTitle = item.contextMatchKind.badgeTitle {
                        StatusBadge(
                            badgeTitle,
                            tone: isSelected ? .onAccent : .accent,
                            font: KeylooTypography.caption2Bold,
                            horizontalPadding: 5,
                            verticalPadding: 1
                        )
                    }
                }
                Text("\(item.macro.actions.count) step(s) · \(item.macro.keyboardShortcutScope.displayName)")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(isSelected ? KeylooTheme.selectedRowSubtitle : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            if let sc = item.macro.keyboardShortcut {
                KeycapBadge(
                    sc.displayString,
                    size: .regular,
                    style: isSelected ? .onAccent : .standard
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var footerLeading: some View {
        if let status = inlineStatusMessage {
            HStack(spacing: 5) {
                Image(systemName: inlineStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(KeylooTypography.smallIcon)
                    .foregroundColor(inlineStatusIsError ? KeylooTheme.warningText : KeylooTheme.successText)
                    .accessibilityHidden(true)
                Text(status)
                    .font(KeylooTypography.footnoteMedium)
                    .foregroundColor(inlineStatusIsError ? KeylooTheme.warningText : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else if let app = launcherStore.activeAppWhenLauncherOpened {
            HStack(spacing: 4) {
                AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                Text(activeContextText(app: app, websiteHost: launcherStore.activeWebsiteWhenLauncherOpened))
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func resetLauncherSession() {
        inlineStatusTask?.cancel()
        inlineStatusTask = nil
        inlineStatusMessage = nil
        inlineStatusIsError = false
        query = ""
        scopeFilter = .all
        selectedIndex = 0
        focusedField = .search
        refreshResults(query: "", scopeFilter: .all)
    }

    private func activeContextText(app: AppReference, websiteHost: String?) -> String {
        if let websiteHost = websiteHost, !websiteHost.isEmpty {
            return "Active: \(app.name) · \(websiteHost)"
        }
        return "Active: \(app.name)"
    }

    private func announceSelection(at index: Int) {
        guard launcherStore.isQuickLauncherVisible,
            let message = QuickLauncherMatcher.selectionAnnouncement(
                for: cachedResults,
                selectedIndex: index
            ),
            let app = NSApp
        else {
            return
        }
        NSAccessibility.post(
            element: app.keyWindow ?? app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    private func refreshResults(
        query: String? = nil,
        scopeFilter: QuickLauncherScopeFilter? = nil
    ) {
        guard launcherStore.isQuickLauncherVisible else { return }
        let activeQuery = query ?? self.query
        let activeScopeFilter = scopeFilter ?? self.scopeFilter
        let updated = QuickLauncherMatcher.match(
            query: activeQuery,
            in: libraryStore.macros,
            activeAppBundleID: launcherStore.activeAppWhenLauncherOpened?.bundleID,
            activeWebsiteHost: launcherStore.activeWebsiteWhenLauncherOpened,
            scopeFilter: activeScopeFilter
        )
        cachedResults = updated
        selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: updated.count)
    }

    private func runSelected() {
        guard let macro = selectedMacro else { return }
        appState.runMacroFromLauncher(macro)
    }

    private func repeatSelected() {
        guard let macro = selectedMacro else { return }
        appState.repeatMacroFromLauncher(macro)
    }

    private func editSelected() {
        guard let macro = selectedMacro else { return }
        appState.editMacroFromLauncher(macro)
    }

    private func copyRunURLSelected() {
        guard let macro = selectedMacro else { return }
        copyRunURL(for: macro)
    }

    private func copyRunURL(for macro: Macro) {
        let outcome = appState.copyRunURLFromLauncher(macro)
        showInlineStatus(outcome.message, isError: !outcome.success)
    }

    private func showInlineStatus(_ message: String, isError: Bool) {
        inlineStatusTask?.cancel()
        inlineStatusMessage = message
        inlineStatusIsError = isError
        inlineStatusTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled {
                inlineStatusMessage = nil
                inlineStatusIsError = false
            }
        }
    }

    private var selectedMacro: Macro? {
        guard selectedIndex >= 0 && selectedIndex < cachedResults.count else { return nil }
        return cachedResults[selectedIndex].macro
    }
}

internal struct KeyHandlingBridge: NSViewRepresentable {
    let isActive: Bool
    let onKeyDown: (NSEvent) -> Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.hostView = view
        context.coordinator.update(isActive: isActive, onKeyDown: onKeyDown)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.update(isActive: isActive, onKeyDown: onKeyDown)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
        coordinator.hostView = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var hostView: NSView?
        var onKeyDown: ((NSEvent) -> Bool)?
        private var monitor: Any?

        func update(isActive: Bool, onKeyDown: @escaping (NSEvent) -> Bool) {
            self.onKeyDown = onKeyDown
            if isActive {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        private func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self,
                    let window = self.hostView?.window,
                    window.isKeyWindow,
                    event.window === window
                else {
                    return event
                }
                if self.onKeyDown?(event) == true {
                    return nil
                }
                return event
            }
        }

        func removeMonitor() {
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            removeMonitor()
        }
    }
}
