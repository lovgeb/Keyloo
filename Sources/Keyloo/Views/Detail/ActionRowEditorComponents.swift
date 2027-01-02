import KeylooCore
import KeylooEngine
import SwiftUI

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

/// Inline editor for `.executeShellScript` actions with interpreter selection,
/// timeout bounds, output routing, trailing newline trimming, and non-executing syntax checks.
@MainActor
public struct ShellScriptActionEditor: View {
    private let script: String
    private let shell: ShellInterpreter
    private let timeoutSeconds: Double
    private let outputMode: ShellOutputMode
    private let trimTrailingNewline: Bool
    private let onUpdate: @MainActor (MacroActionKind, String?) -> Void

    @State private var syntaxResult: ShellScriptSyntaxResult?
    @State private var isCheckingSyntax = false
    @State private var syntaxTask: Task<Void, Never>?
    @State private var activeCheckKey: String?
    private var metrics = KeylooScaledMetrics()

    public init(
        script: String,
        shell: ShellInterpreter,
        timeoutSeconds: Double,
        outputMode: ShellOutputMode,
        trimTrailingNewline: Bool,
        onUpdate: @escaping @MainActor (MacroActionKind, String?) -> Void
    ) {
        self.script = script
        self.shell = shell
        self.timeoutSeconds = timeoutSeconds
        self.outputMode = outputMode
        self.trimTrailingNewline = trimTrailingNewline
        self.onUpdate = onUpdate
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    interpreterPicker
                    outputModePicker
                    timeoutControl
                }
                VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                    HStack(spacing: metrics.controlSpacing) {
                        interpreterPicker
                        outputModePicker
                    }
                    timeoutControl
                }
            }

            AccessibleTextEditor(
                label: "Shell script code",
                text: Binding(
                    get: { script },
                    set: {
                        cancelSyntaxCheck()
                        syntaxResult = nil
                        emitUpdate(script: $0, coalescingField: "shellScript")
                    }
                ),
                placeholder: shell.placeholderScript,
                font: KeylooTypography.calloutMonospaced,
                minHeight: metrics.scriptEditorMinHeight,
                maxHeight: metrics.scriptEditorMaxHeight
            )

            if outputMode != .ignore {
                Toggle(
                    "Trim trailing newline",
                    isOn: Binding(
                        get: { trimTrailingNewline },
                        set: { emitUpdate(trimTrailingNewline: $0) }
                    )
                )
                .font(KeylooTypography.footnote)
            }

            HStack(alignment: .top, spacing: metrics.controlSpacing) {
                Button("Check Syntax") {
                    startSyntaxCheck(script: script, shell: shell)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isCheckingSyntax)

                if isCheckingSyntax {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Checking…")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                    }
                } else if let res = syntaxResult {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: res.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(res.succeeded ? KeylooTheme.statusSuccess : KeylooTheme.recordIcon)
                            .font(KeylooTypography.smallIcon)
                        Text(res.succeeded ? "Syntax OK" : (res.errorMessage ?? "Syntax error"))
                            .font(KeylooTypography.footnote)
                            .foregroundColor(res.succeeded ? KeylooTheme.successText : KeylooTheme.recordText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onChange(of: script) { _ in
            cancelSyntaxCheck()
            syntaxResult = nil
        }
        .onChange(of: shell) { _ in
            cancelSyntaxCheck()
            syntaxResult = nil
        }
        .onDisappear {
            cancelSyntaxCheck()
        }
    }

    private var interpreterPicker: some View {
        LabeledFieldRow(
            "Shell:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            Picker(
                "Shell interpreter",
                selection: Binding(
                    get: { shell },
                    set: {
                        cancelSyntaxCheck()
                        syntaxResult = nil
                        emitUpdate(shell: $0)
                    }
                )
            ) {
                ForEach(ShellInterpreter.allCases, id: \.self) { interpreter in
                    Text(interpreter.displayName).tag(interpreter)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(minWidth: metrics.compactPickerWidth, maxWidth: metrics.compactPickerWidth * 1.4)
            .accessibilityLabel("Shell interpreter")
        }
    }

    private var outputModePicker: some View {
        LabeledFieldRow(
            "Output:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            Picker(
                "Output mode",
                selection: Binding(
                    get: { outputMode },
                    set: { emitUpdate(outputMode: $0) }
                )
            ) {
                ForEach(ShellOutputMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(minWidth: metrics.mediumPickerWidth * 0.85, maxWidth: metrics.mediumPickerWidth * 1.3)
            .accessibilityLabel("Shell output mode")
        }
    }

    private var timeoutControl: some View {
        let timeoutBinding = Binding<Double>(
            get: { timeoutSeconds },
            set: {
                emitUpdate(
                    timeoutSeconds: MacroLimits.clampShellTimeoutSeconds($0),
                    coalescingField: "shellTimeoutSeconds"
                )
            }
        )
        return LabeledFieldRow(
            "Timeout:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            HStack(spacing: metrics.compactSpacing) {
                TextField(
                    "30",
                    value: timeoutBinding,
                    format: .number.precision(.fractionLength(0...1))
                )
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.callout)
                .frame(
                    minWidth: metrics.numericFieldWidth * 0.85,
                    idealWidth: metrics.numericFieldWidth,
                    maxWidth: metrics.numericFieldWidth * 1.3
                )
                .accessibilityLabel("Shell script timeout (seconds)")
                .accessibilityValue(
                    "\(timeoutSeconds.formatted(.number.precision(.fractionLength(0...1)))) seconds"
                )

                AccessibleLabeledStepper(
                    label: "Shell script timeout (seconds)",
                    value: Binding(
                        get: { timeoutSeconds },
                        set: { emitUpdate(timeoutSeconds: MacroLimits.clampShellTimeoutSeconds($0.rounded())) }
                    ),
                    in: MacroLimits.minShellTimeoutSeconds...MacroLimits.maxShellTimeoutSeconds,
                    step: 5
                ) { current in
                    "\(Int(current.rounded())) seconds"
                }

                Text("s")
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func emitUpdate(
        script: String? = nil,
        shell: ShellInterpreter? = nil,
        timeoutSeconds: Double? = nil,
        outputMode: ShellOutputMode? = nil,
        trimTrailingNewline: Bool? = nil,
        coalescingField: String? = nil
    ) {
        onUpdate(
            .executeShellScript(
                script: script ?? self.script,
                shell: shell ?? self.shell,
                timeoutSeconds: timeoutSeconds ?? self.timeoutSeconds,
                outputMode: outputMode ?? self.outputMode,
                trimTrailingNewline: trimTrailingNewline ?? self.trimTrailingNewline
            ),
            coalescingField
        )
    }

    private func cancelSyntaxCheck() {
        syntaxTask?.cancel()
        syntaxTask = nil
        activeCheckKey = nil
        isCheckingSyntax = false
    }

    private func startSyntaxCheck(script: String, shell: ShellInterpreter) {
        syntaxTask?.cancel()
        let key = "\(shell.rawValue)|\(script)"
        isCheckingSyntax = true
        syntaxResult = nil
        activeCheckKey = key

        syntaxTask = Task {
            let result = await ShellScriptService.checkSyntax(script: script, shell: shell)
            guard !Task.isCancelled, activeCheckKey == key else {
                return
            }
            isCheckingSyntax = false
            syntaxTask = nil
            activeCheckKey = nil
            syntaxResult = result
            if result.succeeded {
                AccessibilityAnnouncer.shared.announce(
                    "\(shell.displayName) syntax check passed",
                    priority: .medium
                )
            } else {
                let message = result.errorMessage ?? "Syntax error"
                AccessibilityAnnouncer.shared.announce(
                    "\(shell.displayName) syntax error: \(message)",
                    priority: .high
                )
            }
        }
    }
}
