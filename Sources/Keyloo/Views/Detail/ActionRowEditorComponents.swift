import Foundation
import KeylooCore
import KeylooEngine
import SwiftUI

extension Notification.Name {
    public static let keylooFlushInlineEditors = Notification.Name("com.keyloo.flushInlineEditors")
}

/// Pure helpers for inline step editor draft caching and validation.
public enum InlineEditorDraftPolicy {
    /// Caches non-empty custom paste text when switching to `.currentClipboard` and restores
    /// the cached string when switching back to `.customText` if the model string is empty.
    public static func resolvePasteStrategyChange(
        currentText: String,
        newStrategy: PasteStrategy,
        cachedCustomText: inout String
    ) -> MacroActionKind {
        switch newStrategy {
        case .currentClipboard:
            if !currentText.isEmpty {
                cachedCustomText = currentText
            }
            return .pasteText(text: "", strategy: .currentClipboard)
        case .customText:
            let restoredText = currentText.isEmpty ? cachedCustomText : currentText
            return .pasteText(text: restoredText, strategy: .customText)
        }
    }
}

/// Tracks a buffered text field's draft alongside the last model value synced with the field
/// so external model updates (such as Undo/Redo) always refresh the visible text, even while focused.
public struct BufferedDraftSync<Value: Equatable & Sendable>: Equatable, Sendable {
    public var draft: String
    public private(set) var lastSyncedValue: Value

    public init(draft: String, syncedValue: Value) {
        self.draft = draft
        self.lastSyncedValue = syncedValue
    }

    public mutating func recordCommit(normalizedDraft: String, committedValue: Value) {
        if draft != normalizedDraft {
            draft = normalizedDraft
        }
        lastSyncedValue = committedValue
    }

    @discardableResult
    public mutating func syncModelValue(_ newValue: Value, format: (Value) -> String) -> Bool {
        guard newValue != lastSyncedValue else { return false }
        lastSyncedValue = newValue
        let formatted = format(newValue)
        if draft != formatted {
            draft = formatted
        }
        return true
    }
}

/// Buffered text field for `>`-delimited menu paths that preserves raw spaces and delimiters
/// while typing and commits parsed segments as a single edit on submit, focus loss, or disappear.
@MainActor
public struct BufferedMenuPathField: View {
    private let placeholder: String
    private let path: [String]
    private let accessibilityLabel: String
    private let onCommit: @MainActor ([String]) -> Void

    @State private var draftSync: BufferedDraftSync<[String]>
    @FocusState private var isFocused: Bool

    public init(
        placeholder: String,
        path: [String],
        accessibilityLabel: String = "Menu path",
        onCommit: @escaping @MainActor ([String]) -> Void
    ) {
        self.placeholder = placeholder
        self.path = path
        self.accessibilityLabel = accessibilityLabel
        self.onCommit = onCommit
        self._draftSync = State(
            initialValue: BufferedDraftSync(
                draft: MacroActionKind.formatMenuPath(path),
                syncedValue: path
            )
        )
    }

    public var body: some View {
        TextField(placeholder, text: $draftSync.draft)
            .textFieldStyle(.roundedBorder)
            .font(KeylooTypography.callout)
            .focused($isFocused)
            .accessibilityLabel(accessibilityLabel)
            .onSubmit {
                commitDraft()
            }
            .onChange(of: isFocused) { focused in
                if !focused {
                    commitDraft()
                }
            }
            .onChange(of: path) { newPath in
                draftSync.syncModelValue(newPath, format: MacroActionKind.formatMenuPath)
            }
            .onReceive(NotificationCenter.default.publisher(for: .keylooFlushInlineEditors)) { _ in
                commitDraft()
            }
            .onDisappear {
                commitDraft()
            }
    }

    private func commitDraft() {
        let parsed = MacroActionKind.parseMenuPath(draftSync.draft)
        let normalized = MacroActionKind.formatMenuPath(parsed)
        draftSync.recordCommit(normalizedDraft: normalized, committedValue: parsed)
        if parsed != path {
            onCommit(parsed)
        }
    }
}

/// Compact segmented-style selector for `ClickTargetStrategy` that genuinely disables
/// unavailable options (such as `.element` when `elementTarget` is `nil`) on macOS.
@MainActor
public struct ClickStrategySelector: View {
    private let selected: ClickTargetStrategy
    private let canSelect: (ClickTargetStrategy) -> Bool
    private let onSelect: @MainActor (ClickTargetStrategy) -> Void

    public init(
        selected: ClickTargetStrategy,
        canSelect: @escaping (ClickTargetStrategy) -> Bool,
        onSelect: @escaping @MainActor (ClickTargetStrategy) -> Void
    ) {
        self.selected = selected
        self.canSelect = canSelect
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(ClickTargetStrategy.allCases, id: \.self) { strategy in
                let isSelected = selected == strategy
                let isEnabled = canSelect(strategy)
                Button {
                    guard isEnabled, !isSelected else { return }
                    onSelect(strategy)
                } label: {
                    Text(strategy.displayName)
                        .font(KeylooTypography.callout)
                        .foregroundColor(
                            isSelected
                                ? KeylooTheme.accentText
                                : (isEnabled ? .primary : .secondary.opacity(0.5))
                        )
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.interactiveSubtle(cornerRadius: 5, isSelected: isSelected))
                .disabled(!isEnabled)
                .accessibilityLabel("Click strategy: \(strategy.displayName)")
                .accessibilityValue(isSelected ? "Selected" : (isEnabled ? "Not selected" : "Unavailable"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(
                    !isEnabled && strategy == .element
                        ? "Use Re-pick to capture a UI element"
                        : strategy.displayName
                )
            }
        }
        .padding(2)
        .keylooInputSurface()
    }
}

@MainActor
struct DockItemPickerView: View {
    private static let customModeTag = "__keyloo_custom_dock_item__"

    @ObservedObject private var runningAppsStore: RunningAppsStore
    let itemName: String
    let targetBundleID: String?
    let onChange: @MainActor (String, String?) -> Void
    @State private var draftSync: BufferedDraftSync<String>
    @FocusState private var isCustomNameFocused: Bool
    private var metrics = KeylooScaledMetrics()

    init(
        itemName: String,
        targetBundleID: String?,
        runningAppsStore: RunningAppsStore? = nil,
        onChange: @escaping @MainActor (String, String?) -> Void
    ) {
        self.itemName = itemName
        self.targetBundleID = targetBundleID
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
        self.onChange = onChange
        self._draftSync = State(initialValue: BufferedDraftSync(draft: itemName, syncedValue: itemName))
    }

    var body: some View {
        let apps = runningAppsStore.installedApps()
        let trimmedBundleID = targetBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let matchedApp: RunningAppInfo? =
            trimmedBundleID.isEmpty
            ? nil
            : apps.first(where: { $0.bundleID.caseInsensitiveCompare(trimmedBundleID) == .orderedSame })
        let isCustomMode = trimmedBundleID.isEmpty
        let selectionTag: String =
            isCustomMode
            ? Self.customModeTag
            : (matchedApp?.bundleID ?? trimmedBundleID)

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            LabeledFieldRow(
                "Dock icon:",
                labelFont: KeylooTypography.callout,
                labelColor: .secondary,
                spacing: metrics.compactSpacing
            ) {
                Picker(
                    "Dock item",
                    selection: Binding<String>(
                        get: { selectionTag },
                        set: { newTag in
                            if newTag == Self.customModeTag {
                                onChange(itemName, nil)
                            } else if let selectedApp = apps.first(where: { $0.bundleID == newTag }) {
                                onChange(selectedApp.name, selectedApp.bundleID)
                            } else {
                                let fallbackName = itemName.isEmpty ? newTag : itemName
                                onChange(fallbackName, newTag)
                            }
                        }
                    )
                ) {
                    if !isCustomMode && matchedApp == nil {
                        Text(itemName.isEmpty ? trimmedBundleID : itemName).tag(trimmedBundleID)
                    }
                    ForEach(apps, id: \.bundleID) { app in
                        Text(app.name).tag(app.bundleID)
                    }
                    Divider()
                    Text("Custom Dock Item…").tag(Self.customModeTag)
                }
                .labelsHidden()
                .font(KeylooTypography.callout)
                .frame(maxWidth: metrics.wideControlMaxWidth)
                .accessibilityLabel("Dock item target")
            }

            if isCustomMode {
                LabeledFieldRow(
                    "Item name:",
                    labelFont: KeylooTypography.footnote,
                    labelColor: .secondary,
                    spacing: metrics.compactSpacing
                ) {
                    TextField(
                        "Dock item name (e.g. Downloads)",
                        text: $draftSync.draft
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                    .focused($isCustomNameFocused)
                    .onSubmit {
                        commitCustomName(apps: apps)
                    }
                    .onChange(of: isCustomNameFocused) { focused in
                        if !focused {
                            commitCustomName(apps: apps)
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .keylooFlushInlineEditors)) { _ in
                        commitCustomName(apps: apps)
                    }
                    .onDisappear {
                        commitCustomName(apps: apps)
                    }
                }
            }
        }
        .onChange(of: itemName) { newName in
            draftSync.syncModelValue(newName) { $0 }
        }
    }

    private func commitCustomName(apps: [RunningAppInfo]) {
        let installedRefs = apps.map { AppReference(bundleID: $0.bundleID, name: $0.name) }
        let resolved = MacroActionKind.dockItemCustom(name: itemName)
            .updatingDockItemName(draftSync.draft, installedApps: installedRefs)
        if case .dockItemClick(let resolvedName, let resolvedBundleID) = resolved {
            if resolvedName != itemName || resolvedBundleID != targetBundleID {
                draftSync.recordCommit(normalizedDraft: resolvedName, committedValue: resolvedName)
                onChange(resolvedName, resolvedBundleID)
            } else if draftSync.draft != resolvedName {
                draftSync.recordCommit(normalizedDraft: resolvedName, committedValue: itemName)
            }
        }
    }
}
