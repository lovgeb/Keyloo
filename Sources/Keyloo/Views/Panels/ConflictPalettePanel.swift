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
    private enum FocusTarget: Hashable {
        case row(UUID)
        case dismissButton
    }

    let appState: AppState
    @ObservedObject var store: ConflictPaletteStore
    @State private var selectedIndex: Int = 0
    @FocusState private var focusedField: FocusTarget?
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
                .buttonStyle(.interactiveSubtle(cornerRadius: 5, isFocused: focusedField == .dismissButton))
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
                                InteractiveRowButtonStyle(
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
                        syncFocusToSelection()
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
            syncFocusToSelection()
            announceSelection(at: 0)
        }
        .onChange(of: store.isVisible) { isVisible in
            if isVisible {
                syncFocusToSelection()
            } else {
                focusedField = nil
            }
        }
        .onChange(of: store.entries) { newEntries in
            selectedIndex = QuickLauncherMatcher.clampedSelectionIndex(selectedIndex, resultCount: newEntries.count)
            syncFocusToSelection()
        }
        .onChange(of: focusedField) { newFocus in
            if case .row(let id) = newFocus,
                let idx = store.entries.firstIndex(where: { $0.id == id }),
                idx != selectedIndex
            {
                selectedIndex = idx
            }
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
        let action = ConflictPaletteKeyAction.evaluate(
            keyCode: event.keyCode,
            modifiers: Self.modifierFlags(from: event.modifierFlags),
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            isARepeat: event.isARepeat,
            triggeredKeystroke: store.triggeredKeystroke,
            entries: store.entries
        )

        switch action {
        case .dismiss:
            appState.hideConflictPalette(restorePreviousApp: true)
            return true
        case .moveSelectionDown:
            if !store.entries.isEmpty {
                selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .down,
                    resultCount: store.entries.count
                )
            }
            return true
        case .moveSelectionUp:
            if !store.entries.isEmpty {
                selectedIndex = QuickLauncherMatcher.nextSelectionIndex(
                    from: selectedIndex,
                    direction: .up,
                    resultCount: store.entries.count
                )
            }
            return true
        case .runSelected:
            runSelected()
            return true
        case .runEntry(let matched):
            appState.runMacroFromConflictPalette(matched.macro)
            return true
        case .consume:
            return true
        case .passThrough:
            return false
        }
    }

    private func syncFocusToSelection() {
        guard store.isVisible, selectedIndex >= 0, selectedIndex < store.entries.count else {
            focusedField = nil
            return
        }
        let target = FocusTarget.row(store.entries[selectedIndex].id)
        if focusedField != target {
            focusedField = target
        }
    }

    private static func modifierFlags(from flags: NSEvent.ModifierFlags) -> ModifierFlags {
        var result: ModifierFlags = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.function) { result.insert(.function) }
        return result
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
