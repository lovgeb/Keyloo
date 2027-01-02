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
            isInteractive: true,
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
    }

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
        presentCenteredInUpperThird()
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
    var metrics = KeylooScaledMetrics()

    var body: some View {
        FloatingPanelScaffold(
            keyboardHints: ["Key", "↑↓", "↩ Run", "⎋ Cancel"],
            header: {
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
                        KeycapBadge(keystroke.displayString, size: .compact)
                    }

                    Spacer(minLength: 8)

                    Button {
                        appState.hideConflictPalette(restorePreviousApp: true)
                    } label: {
                        KeycapBadge("ESC", size: .compact)
                    }
                    .buttonStyle(.interactiveSubtle(cornerRadius: KeylooTheme.CornerRadius.pill))
                    .accessibilityLabel("Dismiss Conflict Palette")
                }
            },
            content: {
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
                                }
                                .buttonStyle(
                                    .interactiveRow(
                                        isSelected: isSelected,
                                        cornerRadius: FloatingPanelChrome.rowCornerRadius,
                                        prominence: .filled
                                    )
                                )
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
            },
            footerLeading: {
                if let app = store.activeAppWhenOpened {
                    FloatingPanelActiveContextLabel(app: app)
                }
            }
        )
        .frame(
            minWidth: KeylooLayoutBounds.conflictPaletteMinWidth,
            idealWidth: KeylooLayoutBounds.conflictPaletteIdealWidth,
            maxWidth: KeylooLayoutBounds.conflictPaletteMaxWidth
        )
        .keylooFloatingPanelSurface()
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
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                    .fill(isSelected ? KeylooTheme.selectedRowPillFill : KeylooTheme.accentSubtleFill)
                    .frame(width: metrics.appIconRow, height: metrics.appIconRow)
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

                Text(
                    FloatingPanelChrome.rowSubtitle(
                        stepCount: entry.macro.actions.count,
                        scopeDisplayName: entry.macro.keyboardShortcutScope.displayName
                    )
                )
                .font(KeylooTypography.footnote)
                .foregroundColor(isSelected ? KeylooTheme.selectedRowSubtitle : .secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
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
