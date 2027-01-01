import AppKit
import KeylooCore
import SwiftUI

public final class QuickLauncherPanel: NSPanel {
    private let appState: AppState
    private let hostingController: NSHostingController<AnyView>
    private var isContentMounted: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self.hostingController = NSHostingController(
            rootView: AnyView(
                EmptyView().frame(
                    minWidth: KeylooLayoutBounds.quickLauncherMinSize.width,
                    idealWidth: KeylooLayoutBounds.quickLauncherIdealSize.width,
                    maxWidth: KeylooLayoutBounds.quickLauncherMaxSize.width,
                    minHeight: KeylooLayoutBounds.quickLauncherMinSize.height,
                    idealHeight: KeylooLayoutBounds.quickLauncherIdealSize.height,
                    maxHeight: KeylooLayoutBounds.quickLauncherMaxSize.height
                )
            )
        )
        self.hostingController.sizingOptions = [.minSize, .maxSize]
        super.init(
            contentRect: NSRect(
                origin: .zero,
                size: KeylooLayoutBounds.quickLauncherIdealSize
            ),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        minSize = KeylooLayoutBounds.quickLauncherMinSize
        maxSize = KeylooLayoutBounds.quickLauncherMaxSize
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        contentViewController = hostingController
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func positionAndFocus() {
        if !isContentMounted {
            hostingController.rootView = AnyView(
                QuickLauncherView(
                    appState: appState,
                    libraryStore: appState.libraryStore,
                    launcherStore: appState.launcherStore
                )
            )
            isContentMounted = true
        }
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - frame.width / 2
            let y = visible.midY + visible.height * 0.12 - frame.height / 2
            setFrameOrigin(NSPoint(x: x, y: y))
        }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func hidePanel() {
        orderOut(nil)
        if isContentMounted {
            hostingController.rootView = AnyView(
                EmptyView().frame(
                    minWidth: KeylooLayoutBounds.quickLauncherMinSize.width,
                    idealWidth: KeylooLayoutBounds.quickLauncherIdealSize.width,
                    maxWidth: KeylooLayoutBounds.quickLauncherMaxSize.width,
                    minHeight: KeylooLayoutBounds.quickLauncherMinSize.height,
                    idealHeight: KeylooLayoutBounds.quickLauncherIdealSize.height,
                    maxHeight: KeylooLayoutBounds.quickLauncherMaxSize.height
                )
            )
            isContentMounted = false
        }
    }

    public override func resignKey() {
        super.resignKey()
        if appState.isQuickLauncherVisible {
            appState.hideQuickLauncher()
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

    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore
    @ObservedObject var launcherStore: LauncherStore
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var cachedResults: [QuickLauncherResult] = []
    @FocusState private var focusedField: FocusTarget?
    private var metrics = KeylooScaledMetrics()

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

                Button {
                    appState.hideQuickLauncher()
                } label: {
                    Text("ESC")
                        .font(KeylooTypography.captionRoundedSemibold)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(NSColor.separatorColor).opacity(0.3)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(
                                    focusedField == .closeButton ? Color.keylooAccent : Color.clear,
                                    lineWidth: 2
                                )
                        )
                }
                .buttonStyle(.plain)
                .focused($focusedField, equals: .closeButton)
                .accessibilityLabel("Close Quick Launcher")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if cachedResults.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(KeylooTypography.emptyStateIcon)
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("No matching macros")
                        .font(KeylooTypography.body)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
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
                                    launcherRow(item: item, isSelected: isSelected, isFocused: isFocused)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .focused($focusedField, equals: .row(item.id))
                                .id(item.id)
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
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

            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    if let app = launcherStore.activeAppWhenLauncherOpened {
                        HStack(spacing: 4) {
                            AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                            Text("Active: \(app.name)")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Text("↑↓ Navigate   ↩ Run   ⎋ Close")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let app = launcherStore.activeAppWhenLauncherOpened {
                        HStack(spacing: 4) {
                            AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                            Text("Active: \(app.name)")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                    Text("↑↓ Navigate   ↩ Run   ⎋ Close")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(
            minWidth: KeylooLayoutBounds.quickLauncherMinSize.width,
            idealWidth: KeylooLayoutBounds.quickLauncherIdealSize.width,
            maxWidth: KeylooLayoutBounds.quickLauncherMaxSize.width,
            minHeight: KeylooLayoutBounds.quickLauncherMinSize.height,
            idealHeight: KeylooLayoutBounds.quickLauncherIdealSize.height,
            maxHeight: KeylooLayoutBounds.quickLauncherMaxSize.height
        )
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 0.8)
        )
        .onAppear {
            resetLauncherSession()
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
               idx != selectedIndex {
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
                let blockedModifiers: NSEvent.ModifierFlags = [.command, .control]
                let hasBlockedModifier = !event.modifierFlags.intersection(blockedModifiers).isEmpty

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
                    appState.hideQuickLauncher()
                    return true
                default:
                    return false
                }
            }
        )
    }

    private func launcherRow(item: QuickLauncherResult, isSelected: Bool, isFocused: Bool) -> some View {
        HStack(spacing: metrics.sectionSpacing) {
            ZStack {
                if case .app(let bundleID, _) = item.macro.keyboardShortcutScope {
                    AppIconView(bundleID: bundleID, size: metrics.appIconRow)
                } else {
                    RoundedRectangle(cornerRadius: 6)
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
                    if item.matchesCurrentContext {
                        StatusBadge(
                            "CURRENT APP",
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
                Text(sc.displayString)
                    .font(KeylooTypography.footnoteRoundedSemibold)
                    .foregroundColor(isSelected ? KeylooTheme.onAccentText : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? KeylooTheme.selectedRowPillFill : Color(NSColor.controlBackgroundColor)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? KeylooTheme.accentFill : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(
                    isFocused ? (isSelected ? Color.white : Color.keylooAccent) : Color.clear,
                    lineWidth: 2
                )
        )
    }

    private func resetLauncherSession() {
        query = ""
        selectedIndex = 0
        focusedField = .search
        refreshResults(query: "")
    }

    private func announceSelection(at index: Int) {
        guard launcherStore.isQuickLauncherVisible,
              let message = QuickLauncherMatcher.selectionAnnouncement(
                  for: cachedResults,
                  selectedIndex: index
              ),
              let app = NSApp else {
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

    private func refreshResults(query: String? = nil) {
        guard launcherStore.isQuickLauncherVisible else { return }
        let activeQuery = query ?? self.query
        let updated = QuickLauncherMatcher.match(
            query: activeQuery,
            in: libraryStore.macros,
            activeAppBundleID: launcherStore.activeAppWhenLauncherOpened?.bundleID,
            activeWebsiteHost: launcherStore.activeWebsiteWhenLauncherOpened
        )
        cachedResults = updated
        selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: updated.count)
    }

    private func runSelected() {
        guard selectedIndex >= 0 && selectedIndex < cachedResults.count else { return }
        appState.runMacroFromLauncher(cachedResults[selectedIndex].macro)
    }
}

private struct KeyHandlingBridge: NSViewRepresentable {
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
                      event.window === window else {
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
