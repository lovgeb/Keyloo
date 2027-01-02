import AppKit
import KeylooCore
import SwiftUI

public enum ConflictPaletteFocusTarget: Hashable, Sendable {
    case row(UUID)
    case dismissButton
}

public final class ConflictPalettePanel: FloatingHostingPanel {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        super.init(
            title: "Conflict Palette",
            contentSize: NSSize(width: KeylooLayoutBounds.conflictPaletteIdealWidth, height: 220),
            styleMask: [.titled, .fullSizeContentView],
            sizingOptions: [.intrinsicContentSize],
            isInteractive: true,
            hideTitleBarChrome: true,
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

    /// Returns `true` when Return / Enter should run the selected macro row instead of
    /// letting SwiftUI/AppKit activate a focused non-row control such as the dismiss button.
    public nonisolated static func shouldHandleReturnKey(
        focusedTarget: ConflictPaletteFocusTarget?
    ) -> Bool {
        focusedTarget != .dismissButton
    }
}

@MainActor
private struct ConflictPaletteView: View {
    let appState: AppState
    @ObservedObject var store: ConflictPaletteStore
    @State private var selectedIndex: Int = 0
    @FocusState private var focusedField: ConflictPaletteFocusTarget?
    var metrics = KeylooScaledMetrics()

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
                    KeycapBadge(keystroke.displayString, size: .compact)
                }

                Spacer(minLength: 8)

                Button {
                    appState.hideConflictPalette(restorePreviousApp: true)
                } label: {
                    KeycapBadge("ESC", size: .compact)
                }
                .buttonStyle(
                    .interactiveSubtle(
                        cornerRadius: 5,
                        isFocused: focusedField == .dismissButton
                    )
                )
                .focused($focusedField, equals: .dismissButton)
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
                            let isFocused = focusedField == .row(entry.id)
                            Button {
                                selectedIndex = idx
                                appState.runMacroFromConflictPalette(entry.macro)
                            } label: {
                                paletteRow(entry: entry, isSelected: isSelected)
                            }
                            .buttonStyle(
                                .interactiveRow(
                                    isSelected: isSelected,
                                    cornerRadius: 9,
                                    prominence: .filled,
                                    isFocused: isFocused
                                )
                            )
                            .focused($focusedField, equals: .row(entry.id))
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    footerLeading
                    Spacer(minLength: 8)
                    Text("Key · ↑↓ · ↩ Run · ⎋ Cancel")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    footerLeading
                    Text("Key · ↑↓ · ↩ Run · ⎋ Cancel")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: NSColor.controlBackgroundColor).opacity(0.5))
        }
        .frame(
            minWidth: KeylooLayoutBounds.conflictPaletteMinWidth,
            idealWidth: KeylooLayoutBounds.conflictPaletteIdealWidth,
            maxWidth: KeylooLayoutBounds.conflictPaletteMaxWidth
        )
        .keylooFloatingPanelSurface(lineWidth: 0.8)
        .onAppear {
            selectedIndex = 0
            if let firstID = store.entries.first?.id {
                focusedField = .row(firstID)
            } else {
                focusedField = .dismissButton
            }
            announceSelection(at: 0)
        }
        .onChange(of: focusedField) { newFocus in
            if case .row(let id) = newFocus,
                let idx = store.entries.firstIndex(where: { $0.id == id }),
                idx != selectedIndex
            {
                selectedIndex = idx
            }
        }
        .onChange(of: store.entries) { newEntries in
            selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: newEntries.count)
            if newEntries.isEmpty {
                focusedField = .dismissButton
            } else if case .row(let id) = focusedField,
                !newEntries.contains(where: { $0.id == id })
            {
                focusedField = .row(newEntries[selectedIndex].id)
            }
        }
        .background(
            KeyHandlingBridge(isActive: store.isVisible) { event in
                handleKeyDown(event)
            }
        )
    }

    @ViewBuilder
    private var footerLeading: some View {
        if let app = store.activeAppWhenOpened {
            HStack(spacing: 4) {
                AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                Text(app.name)
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func paletteRow(entry: ConflictPaletteEntry, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                    .fill(isSelected ? KeylooTheme.selectedRowPillFill : KeylooTheme.accentSubtleFill)
                    .frame(width: metrics.triggerKeyBadgeSize, height: metrics.triggerKeyBadgeSize)
                Text(entry.triggerKey ?? "•")
                    .font(KeylooTypography.calloutRoundedSemibold)
                    .foregroundColor(isSelected ? KeylooTheme.onAccentText : KeylooTheme.accentText)
            }

            VStack(alignment: .leading, spacing: 2) {
                highlightedNameText(for: entry, isSelected: isSelected)
                    .font(KeylooTypography.bodyMedium)
                    .foregroundColor(isSelected ? KeylooTheme.onAccentText : .primary)
                    .fixedSize(horizontal: false, vertical: true)

                let stepCount = entry.macro.actions.count
                let stepLabel = stepCount == 1 ? "step" : "steps"
                Text("\(stepCount) \(stepLabel) · \(entry.macro.keyboardShortcutScope.displayName)")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(isSelected ? KeylooTheme.selectedRowSubtitle : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                let nextIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .down,
                    resultCount: store.entries.count
                )
                selectedIndex = nextIndex
                focusedField = .row(store.entries[nextIndex].id)
            }
            return true
        case KeyCode.upArrow.virtualKeyCode:
            guard !hasBlockedModifier else { return false }
            if !store.entries.isEmpty {
                let nextIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .up,
                    resultCount: store.entries.count
                )
                selectedIndex = nextIndex
                focusedField = .row(store.entries[nextIndex].id)
            }
            return true
        case KeyCode.return.virtualKeyCode, KeyCode.keypadEnter.virtualKeyCode:
            guard !hasBlockedModifier else { return false }
            guard ConflictPalettePanel.shouldHandleReturnKey(focusedTarget: focusedField) else {
                return false
            }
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
