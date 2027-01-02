import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

/// Reorder drag grip for macro step rows with hover emphasis, reduced-motion-aware
/// transitions, and balanced `NSCursor.openHand` pointer feedback.
@MainActor
struct ActionRowDragHandle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var hasPushedCursor = false

    let minHeight: CGFloat

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(KeylooTypography.smallIcon)
            .foregroundColor(isHovered ? .primary : .secondary.opacity(0.65))
            .frame(minWidth: 16, minHeight: minHeight)
            .background(
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.pill, style: .continuous)
                    .fill(isHovered ? Color(nsColor: NSColor.separatorColor).opacity(0.25) : .clear)
            )
            .contentShape(Rectangle())
            .animation(InteractiveMotion.transition(reduceMotion: reduceMotion), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
                updateCursor(hovering: hovering)
            }
            .onDisappear {
                updateCursor(hovering: false)
            }
            .help("Drag to reorder step")
            .accessibilityHidden(true)
    }

    private func updateCursor(hovering: Bool) {
        if hovering {
            if !hasPushedCursor {
                NSCursor.openHand.push()
                hasPushedCursor = true
            }
        } else if hasPushedCursor {
            NSCursor.pop()
            hasPushedCursor = false
        }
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

    @State private var draftText: String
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
        self._draftText = State(initialValue: MacroActionKind.formatMenuPath(path))
    }

    public var body: some View {
        TextField(placeholder, text: $draftText)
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
                if !isFocused {
                    let formatted = MacroActionKind.formatMenuPath(newPath)
                    if draftText != formatted {
                        draftText = formatted
                    }
                }
            }
            .onDisappear {
                commitDraft()
            }
    }

    private func commitDraft() {
        let parsed = MacroActionKind.parseMenuPath(draftText)
        let normalized = MacroActionKind.formatMenuPath(parsed)
        if draftText != normalized {
            draftText = normalized
        }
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
    @State private var draftCustomName: String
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
        self._draftCustomName = State(initialValue: itemName)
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
                    spacing: metrics.compactSpacing
                ) {
                    TextField(
                        "Dock item name (e.g. Downloads)",
                        text: $draftCustomName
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
                    .onChange(of: itemName) { newName in
                        if !isCustomNameFocused && draftCustomName != newName {
                            draftCustomName = newName
                        }
                    }
                    .onDisappear {
                        commitCustomName(apps: apps)
                    }
                }
            }
        }
    }

    private func commitCustomName(apps: [RunningAppInfo]) {
        let installedRefs = apps.map { AppReference(bundleID: $0.bundleID, name: $0.name) }
        let resolved = MacroActionKind.dockItemCustom(name: itemName)
            .updatingDockItemName(draftCustomName, installedApps: installedRefs)
        if case .dockItemClick(let resolvedName, let resolvedBundleID) = resolved,
            resolvedName != itemName || resolvedBundleID != targetBundleID
        {
            draftCustomName = resolvedName
            onChange(resolvedName, resolvedBundleID)
        }
    }
}
