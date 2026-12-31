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
            rootView: AnyView(EmptyView().frame(width: 580, height: 380))
        )
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 380),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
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
            hostingController.rootView = AnyView(EmptyView().frame(width: 580, height: 380))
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
    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore
    @ObservedObject var launcherStore: LauncherStore
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var cachedResults: [QuickLauncherResult] = []
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Search box
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(KeylooTheme.accentText)

                TextField("Search macros by name or hotkey…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($isSearchFocused)
                    .onSubmit {
                        runSelected()
                    }
                    .onChange(of: query) { newQuery in
                        selectedIndex = 0
                        refreshResults(query: newQuery)
                    }

                Button {
                    appState.hideQuickLauncher()
                } label: {
                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(NSColor.separatorColor).opacity(0.3)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if cachedResults.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("No matching macros")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(cachedResults.enumerated()), id: \.element.id) { idx, item in
                                launcherRow(item: item, isSelected: idx == selectedIndex)
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectedIndex = idx
                                        appState.runMacroFromLauncher(item.macro)
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selectedIndex) { newIdx in
                        if newIdx >= 0 && newIdx < cachedResults.count {
                            proxy.scrollTo(cachedResults[newIdx].id, anchor: .center)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 14) {
                if let app = launcherStore.activeAppWhenLauncherOpened {
                    HStack(spacing: 4) {
                        AppIconView(bundleID: app.bundleID, size: 13)
                        Text("Active: \(app.name)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Text("↑↓ Navigate   ↩ Run   ⎋ Close")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(width: 580, height: 380)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 0.8)
        )
        .onAppear {
            query = ""
            selectedIndex = 0
            isSearchFocused = true
            refreshResults(query: "")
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
            KeyHandlingBridge { event in
                switch event.keyCode {
                case KeyCode.downArrow.virtualKeyCode:
                    if !cachedResults.isEmpty {
                        selectedIndex = (selectedIndex + 1) % cachedResults.count
                    }
                    return true
                case KeyCode.upArrow.virtualKeyCode:
                    if !cachedResults.isEmpty {
                        selectedIndex = (selectedIndex - 1 + cachedResults.count) % cachedResults.count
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

    private func launcherRow(item: QuickLauncherResult, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if case .app(let bundleID, _) = item.macro.keyboardShortcutScope {
                    AppIconView(bundleID: bundleID, size: 24)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? KeylooTheme.selectedRowPillFill : KeylooTheme.accentSubtleFill)
                        .frame(width: 24, height: 24)
                        .overlay(
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.macro.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? KeylooTheme.onAccentText : .primary)
                    if item.matchesCurrentContext {
                        StatusBadge(
                            "CURRENT APP",
                            tone: isSelected ? .onAccent : .accent,
                            font: .system(size: 9, weight: .bold),
                            horizontalPadding: 5,
                            verticalPadding: 1
                        )
                    }
                }
                Text("\(item.macro.actions.count) step(s) · \(item.macro.keyboardShortcutScope.displayName)")
                    .font(.system(size: 11))
                    .foregroundColor(isSelected ? KeylooTheme.selectedRowSubtitle : .secondary)
            }

            Spacer()

            if let sc = item.macro.keyboardShortcut {
                Text(sc.displayString)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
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
    let onKeyDown: (NSEvent) -> Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(onKeyDown: onKeyDown)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var onKeyDown: ((NSEvent) -> Bool)?
        private var monitor: Any?

        func install(onKeyDown: @escaping (NSEvent) -> Bool) {
            self.onKeyDown = onKeyDown
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if self?.onKeyDown?(event) == true {
                    return nil
                }
                return event
            }
        }

        deinit {
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
