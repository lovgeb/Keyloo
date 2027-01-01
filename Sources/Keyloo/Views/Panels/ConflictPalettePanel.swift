import AppKit
import KeylooCore
import SwiftUI

public final class ConflictPalettePanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            contentSize: NSSize(width: KeylooLayoutBounds.conflictPaletteIdealWidth, height: 220),
            styleMask: [.titled, .fullSizeContentView],
            sizingOptions: [.intrinsicContentSize],
            makePlaceholderContent: {
                AnyView(
                    EmptyView().frame(
                        minWidth: KeylooLayoutBounds.conflictPaletteMinWidth,
                        idealWidth: KeylooLayoutBounds.conflictPaletteIdealWidth,
                        maxWidth: KeylooLayoutBounds.conflictPaletteMaxWidth,
                        minHeight: 160
                    )
                )
            }
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func positionAndFocus() {
        let appState = self.appState
        replaceMountedContent {
            AnyView(
                ConflictPaletteView(
                    appState: appState,
                    store: appState.conflictPaletteStore
                )
            )
        }
        layoutHostedViewIfNeeded(resizeToFittingSize: true)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - frame.width / 2
            let y = visible.midY + visible.height * 0.12 - frame.height / 2
            setFrameOrigin(NSPoint(x: x, y: y))
        }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public override func resignKey() {
        super.resignKey()
        if appState.isConflictPaletteVisible {
            appState.hideConflictPalette(restorePreviousApp: false)
        }
    }
}

@MainActor
private struct ConflictPaletteView: View {
    let appState: AppState
    @ObservedObject var store: ConflictPaletteStore
    @State private var selectedIndex: Int = 0
    private var metrics = KeylooScaledMetrics()

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "square.stack.fill")
                    .font(KeylooTypography.controlIcon)
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)

                SectionHeading(
                    "Conflict Palette",
                    font: KeylooTypography.popoverTitle,
                    level: .h1
                )

                if let keystroke = store.triggeredKeystroke {
                    Text(keystroke.displayString)
                        .font(KeylooTypography.captionRoundedSemibold)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color(NSColor.controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(Color(NSColor.separatorColor), lineWidth: 0.6)
                        )
                }

                Spacer(minLength: 8)

                Button {
                    appState.hideConflictPalette(restorePreviousApp: true)
                } label: {
                    Text("ESC")
                        .font(KeylooTypography.captionRoundedSemibold)
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(NSColor.separatorColor).opacity(0.3))
                        )
                }
                .buttonStyle(.accessibleIcon(cornerRadius: 5))
                .accessibilityLabel("Dismiss Conflict Palette")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(store.entries.enumerated()), id: \.element.id) { idx, entry in
                            let isSelected = idx == selectedIndex
                            Button {
                                selectedIndex = idx
                                appState.runMacroFromConflictPalette(entry.macro)
                            } label: {
                                paletteRow(entry: entry, isSelected: isSelected)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(entry.id)
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(accessibilityRowLabel(for: entry, index: idx))
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: KeylooLayoutBounds.conflictPaletteMaxListHeight)
                .onChange(of: selectedIndex) { newIdx in
                    if newIdx >= 0 && newIdx < store.entries.count {
                        proxy.scrollTo(store.entries[newIdx].id, anchor: .center)
                        announceSelection(at: newIdx)
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                if let app = store.activeAppWhenOpened {
                    HStack(spacing: 4) {
                        AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                        Text(app.name)
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 8)
                Text("Key · ↑↓ · ↩ Run · ⎋ Cancel")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(
            minWidth: KeylooLayoutBounds.conflictPaletteMinWidth,
            idealWidth: KeylooLayoutBounds.conflictPaletteIdealWidth,
            maxWidth: KeylooLayoutBounds.conflictPaletteMaxWidth
        )
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThickMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(KeylooTheme.floatingPanelBorder, lineWidth: 0.8)
        )
        .onAppear {
            selectedIndex = 0
            announceSelection(at: 0)
        }
        .onChange(of: store.entries) { newEntries in
            selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: newEntries.count)
        }
        .background(
            KeyHandlingBridge(isActive: store.isVisible) { event in
                handleKeyDown(event)
            }
        )
    }

    private func paletteRow(entry: ConflictPaletteEntry, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? KeylooTheme.selectedRowPillFill : KeylooTheme.accentSubtleFill)
                    .frame(width: 26, height: 26)
                Text(entry.triggerKey ?? "•")
                    .font(KeylooTypography.calloutRoundedSemibold)
                    .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
            }

            VStack(alignment: .leading, spacing: 2) {
                highlightedNameText(for: entry, isSelected: isSelected)
                    .font(KeylooTypography.bodyMedium)
                    .foregroundColor(isSelected ? KeylooTheme.onAccentText : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                let stepCount = entry.macro.actions.count
                let stepLabel = stepCount == 1 ? "step" : "steps"
                Text("\(stepCount) \(stepLabel) · \(entry.macro.keyboardShortcutScope.displayName)")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(isSelected ? KeylooTheme.selectedRowSubtitle : .secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? KeylooTheme.accentFill : Color.clear)
        )
    }

    private func highlightedNameText(for entry: ConflictPaletteEntry, isSelected: Bool) -> Text {
        let chars = Array(entry.macro.name)
        guard let offset = entry.highlightedCharacterOffset,
            offset >= 0,
            offset < chars.count
        else {
            return Text(entry.macro.name)
        }
        let prefix = String(chars[0..<offset])
        let match = String(chars[offset])
        let suffix = offset + 1 < chars.count ? String(chars[(offset + 1)...]) : ""
        return Text(prefix)
            + Text(match)
            .bold()
            .underline()
            .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
            + Text(suffix)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        let hasBlockedModifier = !blockedModifiers.isDisjoint(with: event.modifierFlags)

        switch event.keyCode {
        case KeyCode.escape.virtualKeyCode:
            appState.hideConflictPalette(restorePreviousApp: true)
            return true
        case KeyCode.downArrow.virtualKeyCode:
            guard !hasBlockedModifier else { return false }
            if !store.entries.isEmpty {
                selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .down,
                    resultCount: store.entries.count
                )
            }
            return true
        case KeyCode.upArrow.virtualKeyCode:
            guard !hasBlockedModifier else { return false }
            if !store.entries.isEmpty {
                selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .up,
                    resultCount: store.entries.count
                )
            }
            return true
        case KeyCode.return.virtualKeyCode, KeyCode.keypadEnter.virtualKeyCode:
            guard !hasBlockedModifier else { return false }
            runSelected()
            return true
        default:
            guard !hasBlockedModifier else { return false }
            let character =
                KeyCode(keyCode: event.keyCode)?.character(withShift: false)
                ?? event.charactersIgnoringModifiers
            guard let character, !character.isEmpty,
                let matched = ConflictPaletteAllocator.entry(matchingCharacter: character, in: store.entries)
            else {
                return false
            }
            appState.runMacroFromConflictPalette(matched.macro)
            return true
        }
    }

    private func runSelected() {
        guard selectedIndex >= 0, selectedIndex < store.entries.count else { return }
        appState.runMacroFromConflictPalette(store.entries[selectedIndex].macro)
    }

    private func accessibilityRowLabel(for entry: ConflictPaletteEntry, index: Int) -> String {
        let keyPart = entry.triggerKey.map { ", press \($0)" } ?? ""
        return "\(entry.macro.name)\(keyPart), \(index + 1) of \(store.entries.count)"
    }

    private func announceSelection(at index: Int) {
        guard store.isVisible,
            index >= 0,
            index < store.entries.count
        else {
            return
        }
        let message = accessibilityRowLabel(for: store.entries[index], index: index)
        AccessibilityAnnouncer.shared.announce(message, priority: .high)
    }
}
