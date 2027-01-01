import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

public struct MacroReference: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct ActionStepFailureInfo: Equatable, Hashable, Sendable {
    public let errorKind: MacroRunErrorKind
    public let message: String

    public init(errorKind: MacroRunErrorKind, message: String) {
        self.errorKind = errorKind
        self.message = message
    }
}

@MainActor
public struct ActionRowView: View, Equatable {
    public let index: Int
    public let totalCount: Int
    public let action: MacroAction
    public let availableShortcuts: [String]
    public let otherMacros: [MacroReference]
    public let defaultShortcutName: String
    public let firstOtherMacroID: UUID?
    public let failureInfo: ActionStepFailureInfo?
    public let isHighlighted: Bool

    private let onUpdate: @MainActor (MacroAction) -> Void
    private let onDelete: @MainActor () -> Void
    private let onDuplicate: @MainActor () -> Void
    private let onToggleEnabled: @MainActor () -> Void
    private let onMoveUp: @MainActor () -> Void
    private let onMoveDown: @MainActor () -> Void
    private let onInsertAbove: @MainActor (MacroActionKind) -> Void
    private let onInsertBelow: @MainActor (MacroActionKind) -> Void
    private let onMissingOtherMacro: @MainActor () -> Void
    private let onConvertTypedTextToPaste: @MainActor () -> Void
    private let onConvertTypedTextToKeystrokes: @MainActor () -> Void
    private let onRepickClickElement: @MainActor () -> Void
    private let onConvertClickToCoordinate: @MainActor () -> Void
    private let onHotkeyRecordingChanged: (Bool) -> Void
    private let hotkeyCaptureCoordinator: HotkeyCaptureCoordinator
    private let onRefreshShortcuts: @MainActor () -> Void
    private let onOpenAccessibility: @MainActor () -> Void
    private let onRetryMacro: @MainActor () -> Void

    @State private var showDatePopover = false
    @State private var showOptions = false
    @State private var compileResult: AppleScriptCompileResult?
    @State private var isCompiling = false
    @State private var compileTask: Task<Void, Never>?
    @State private var activeCompileScript: String?
    private var metrics = KeylooScaledMetrics()

    public init(
        index: Int,
        totalCount: Int = 1,
        action: MacroAction,
        availableShortcuts: [String] = [],
        otherMacros: [MacroReference] = [],
        defaultShortcutName: String = "",
        firstOtherMacroID: UUID? = nil,
        failureInfo: ActionStepFailureInfo? = nil,
        isHighlighted: Bool = false,
        onUpdate: @escaping @MainActor (MacroAction) -> Void,
        onDelete: @escaping @MainActor () -> Void,
        onDuplicate: @escaping @MainActor () -> Void = {},
        onToggleEnabled: @escaping @MainActor () -> Void = {},
        onMoveUp: @escaping @MainActor () -> Void = {},
        onMoveDown: @escaping @MainActor () -> Void = {},
        onInsertAbove: @escaping @MainActor (MacroActionKind) -> Void = { _ in },
        onInsertBelow: @escaping @MainActor (MacroActionKind) -> Void = { _ in },
        onMissingOtherMacro: @escaping @MainActor () -> Void = {},
        onConvertTypedTextToPaste: @escaping @MainActor () -> Void,
        onConvertTypedTextToKeystrokes: @escaping @MainActor () -> Void,
        onRepickClickElement: @escaping @MainActor () -> Void,
        onConvertClickToCoordinate: @escaping @MainActor () -> Void,
        onHotkeyRecordingChanged: @escaping (Bool) -> Void = { _ in },
        hotkeyCaptureCoordinator: HotkeyCaptureCoordinator = .shared,
        onRefreshShortcuts: @escaping @MainActor () -> Void,
        onOpenAccessibility: @escaping @MainActor () -> Void = {},
        onRetryMacro: @escaping @MainActor () -> Void = {}
    ) {
        self.index = index
        self.totalCount = totalCount
        self.action = action
        self.availableShortcuts = availableShortcuts
        self.otherMacros = otherMacros
        self.defaultShortcutName = defaultShortcutName
        self.firstOtherMacroID = firstOtherMacroID
        self.failureInfo = failureInfo
        self.isHighlighted = isHighlighted
        self.onUpdate = onUpdate
        self.onDelete = onDelete
        self.onDuplicate = onDuplicate
        self.onToggleEnabled = onToggleEnabled
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onInsertAbove = onInsertAbove
        self.onInsertBelow = onInsertBelow
        self.onMissingOtherMacro = onMissingOtherMacro
        self.onConvertTypedTextToPaste = onConvertTypedTextToPaste
        self.onConvertTypedTextToKeystrokes = onConvertTypedTextToKeystrokes
        self.onRepickClickElement = onRepickClickElement
        self.onConvertClickToCoordinate = onConvertClickToCoordinate
        self.onHotkeyRecordingChanged = onHotkeyRecordingChanged
        self.hotkeyCaptureCoordinator = hotkeyCaptureCoordinator
        self.onRefreshShortcuts = onRefreshShortcuts
        self.onOpenAccessibility = onOpenAccessibility
        self.onRetryMacro = onRetryMacro
    }

    nonisolated public static func == (lhs: ActionRowView, rhs: ActionRowView) -> Bool {
        lhs.index == rhs.index
            && lhs.totalCount == rhs.totalCount
            && lhs.action == rhs.action
            && lhs.availableShortcuts == rhs.availableShortcuts
            && lhs.otherMacros == rhs.otherMacros
            && lhs.defaultShortcutName == rhs.defaultShortcutName
            && lhs.firstOtherMacroID == rhs.firstOtherMacroID
            && lhs.failureInfo == rhs.failureInfo
            && lhs.isHighlighted == rhs.isHighlighted
    }

    private func updateAction(_ mutate: (inout MacroAction) -> Void) {
        var copy = action
        mutate(&copy)
        onUpdate(copy)
    }

    private func updateKind(_ newKind: MacroActionKind) {
        updateAction { $0.kind = newKind }
    }

    public var body: some View {
        let hasFailure = failureInfo != nil
        let borderColor: Color = {
            if hasFailure {
                return Color.keylooRecordIcon
            }
            if isHighlighted {
                return Color.keylooAccent
            }
            return Color(NSColor.separatorColor).opacity(0.6)
        }()
        let borderWidth: CGFloat = {
            if hasFailure {
                return isHighlighted ? 2.0 : 1.5
            }
            if isHighlighted {
                return 1.5
            }
            return 0.7
        }()

        HStack(alignment: .top, spacing: metrics.sectionSpacing) {
            // Drag handle
            Image(systemName: "line.3.horizontal")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(.secondary.opacity(0.65))
                .frame(minHeight: metrics.stepBadgeSize)
                .padding(.top, 2)
                .help("Drag to reorder step")
                .accessibilityHidden(true)

            // Step number badge
            Text("\(index + 1)")
                .font(KeylooTypography.footnoteRoundedBold)
                .foregroundColor(hasFailure ? KeylooTheme.recordText : .secondary)
                .padding(.horizontal, 4)
                .frame(minWidth: metrics.stepBadgeSize, minHeight: metrics.stepBadgeSize)
                .background(
                    Capsule().fill(
                        hasFailure
                            ? KeylooTheme.destructiveSubtleFill
                            : Color(NSColor.separatorColor).opacity(0.35)
                    )
                )
                .padding(.top, 2)

            // Icon
            Image(systemName: action.kind.sfSymbolName)
                .font(KeylooTypography.rowIcon)
                .foregroundColor(hasFailure ? Color.keylooRecordIcon : KeylooTheme.accentText)
                .frame(minWidth: metrics.stepBadgeSize, minHeight: metrics.stepBadgeSize)
                .padding(.top, 2)

            // Main inline editor
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                HStack(spacing: metrics.controlSpacing) {
                    Text(action.kind.categoryName)
                        .font(KeylooTypography.footnoteSemibold)
                        .foregroundColor(.secondary)

                    if !action.isEnabled {
                        StatusBadge(
                            "Disabled",
                            tone: .warning,
                            font: KeylooTypography.captionMedium
                        )
                    }

                    if let scope = action.appScope {
                        HStack(spacing: 4) {
                            AppIconView(bundleID: scope.bundleID, size: metrics.appIconInline)
                            Text(scope.name)
                                .font(KeylooTypography.captionMedium)
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(NSColor.separatorColor).opacity(0.25)))
                    }

                    if action.waitBeforeSeconds > 0 {
                        StatusBadge(
                            formattedWaitBadge(action.waitBeforeSeconds),
                            tone: .accent,
                            font: KeylooTypography.captionMedium
                        )
                    }

                    if action.shouldAutoLaunchApp {
                        StatusBadge(
                            "Auto-launch",
                            tone: .success,
                            font: KeylooTypography.captionMedium
                        )
                    }

                    Spacer(minLength: 4)

                    Button {
                        showOptions.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "slider.horizontal.3")
                                .font(KeylooTypography.smallIcon)
                                .accessibilityHidden(true)
                            Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                                .font(KeylooTypography.caption2Semibold)
                                .accessibilityHidden(true)
                        }
                        .foregroundColor(showOptions ? KeylooTheme.accentText : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(showOptions ? KeylooTheme.accentSubtleFill : Color.clear)
                        )
                    }
                    .buttonStyle(.accessibleIcon(cornerRadius: 5))
                    .accessibilityLabel(showOptions ? "Hide step options" : "Show step options")
                    .accessibilityValue(optionsAccessibilityValue)
                    .help("Step options (wait before, auto-launch)")
                }

                editorBody

                if let failure = failureInfo {
                    failureBanner(failure)
                }

                if showOptions {
                    stepOptionsDrawer
                }
            }

            // More menu
            let menuDimension = max(24, metrics.stepBadgeSize)
            AccessibleIconMenu(
                systemImage: "ellipsis",
                label: "Step \(index + 1) actions",
                iconFont: KeylooTypography.body,
                iconColor: .secondary,
                iconSize: CGSize(width: menuDimension, height: menuDimension)
            ) {
                rowMenuItems
            }
            .fixedSize()
        }
        .opacity(action.isEnabled ? 1.0 : 0.55)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(borderColor, lineWidth: borderWidth)
        )
        .contextMenu {
            rowMenuItems
        }
        .accessibilityAction(named: Text("Duplicate Step")) {
            onDuplicate()
        }
        .accessibilityAction(named: Text(action.isEnabled ? "Disable Step" : "Enable Step")) {
            onToggleEnabled()
        }
        .accessibilityAction(named: Text("Move Up")) {
            if index > 0 {
                onMoveUp()
            }
        }
        .accessibilityAction(named: Text("Move Down")) {
            if index < totalCount - 1 {
                onMoveDown()
            }
        }
    }

    @ViewBuilder
    private var rowMenuItems: some View {
        Button("Duplicate Step") {
            onDuplicate()
        }
        Button(action.isEnabled ? "Disable Step" : "Enable Step") {
            onToggleEnabled()
        }
        Divider()
        Button("Move Up") {
            onMoveUp()
        }
        .disabled(index <= 0)
        Button("Move Down") {
            onMoveDown()
        }
        .disabled(index >= totalCount - 1)
        Divider()
        Menu("Insert Step Above") {
            StepCreationMenuItems(
                defaultShortcutName: defaultShortcutName,
                firstOtherMacroID: firstOtherMacroID,
                onRefreshShortcuts: onRefreshShortcuts,
                onMissingOtherMacro: onMissingOtherMacro,
                onSelectKind: onInsertAbove
            )
        }
        Menu("Insert Step Below") {
            StepCreationMenuItems(
                defaultShortcutName: defaultShortcutName,
                firstOtherMacroID: firstOtherMacroID,
                onRefreshShortcuts: onRefreshShortcuts,
                onMissingOtherMacro: onMissingOtherMacro,
                onSelectKind: onInsertBelow
            )
        }
        Divider()
        if case .typedText = action.kind {
            Button("Convert to Paste Action") {
                onConvertTypedTextToPaste()
            }
            Button("Split into Keystrokes") {
                onConvertTypedTextToKeystrokes()
            }
            Divider()
        }
        if case .systemClick = action.kind {
            Button("Re-pick Element on Screen") {
                onRepickClickElement()
            }
            Button("Convert to Coordinates") {
                onConvertClickToCoordinate()
            }
            Divider()
        }
        Button("Delete Step", role: .destructive) {
            onDelete()
        }
    }

    private func failureBanner(_ failure: ActionStepFailureInfo) -> some View {
        let isClickAction: Bool = {
            if case .systemClick = action.kind { return true }
            return false
        }()

        let messageRow = HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(Color.keylooRecordIcon)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(failure.message)
                .font(KeylooTypography.footnoteMedium)
                .foregroundColor(KeylooTheme.recordText)
                .fixedSize(horizontal: false, vertical: true)
        }

        let recoveryButtons = HStack(spacing: metrics.compactSpacing) {
            if failure.errorKind == .accessibilityPermissionMissing {
                Button("Open Accessibility") {
                    onOpenAccessibility()
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)

                Button("Retry Macro") {
                    onRetryMacro()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if failure.errorKind == .elementNotFound && isClickAction {
                Button("Re-pick Element") {
                    onRepickClickElement()
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)

                Button("Retry Macro") {
                    onRetryMacro()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button("Retry Macro") {
                    onRetryMacro()
                }
                .buttonStyle(.borderedProminent)
                .tint(KeylooTheme.accentFill)
                .controlSize(.small)
            }
        }

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: metrics.controlSpacing) {
                messageRow
                Spacer(minLength: metrics.compactSpacing)
                recoveryButtons
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                messageRow
                recoveryButtons
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(KeylooTheme.destructiveSubtleFill)
        )
    }

    @ViewBuilder
    private var editorBody: some View {
        switch action.kind {
        case .systemKeystroke(let keystroke):
            LabeledFieldRow(
                "Press",
                labelFont: KeylooTypography.body,
                labelColor: nil,
                spacing: metrics.controlSpacing
            ) {
                HotkeyRecorderView(
                    requiredKeystroke: Binding(
                        get: { keystroke },
                        set: { updateKind(.systemKeystroke($0)) }
                    ),
                    coordinator: hotkeyCaptureCoordinator,
                    onRecordingStateChanged: onHotkeyRecordingChanged
                )
            }

        case .typedText(let text):
            TextField(
                "Text to type…",
                text: Binding(
                    get: { text },
                    set: { updateKind(.typedText(text: $0)) }
                ),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .font(KeylooTypography.callout)
            .lineLimit(1...4)

        case .pasteText(let text, let strategy):
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                Picker(
                    "Strategy",
                    selection: Binding(
                        get: { strategy },
                        set: { newStrategy in
                            updateKind(
                                .pasteText(text: newStrategy == .currentClipboard ? "" : text, strategy: newStrategy))
                        }
                    )
                ) {
                    ForEach(PasteStrategy.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .font(KeylooTypography.callout)
                .frame(maxWidth: metrics.wideControlMaxWidth)

                if strategy == .customText {
                    AccessibleTextEditor(
                        label: "Text to paste",
                        text: Binding(
                            get: { text },
                            set: { updateKind(.pasteText(text: $0, strategy: strategy)) }
                        ),
                        font: KeylooTypography.callout,
                        minHeight: metrics.textEditorMinHeight,
                        maxHeight: metrics.textEditorMaxHeight
                    )
                } else {
                    Text("Pastes whatever is currently on your clipboard.")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        case .systemClick(
            let button,
            let clickCount,
            let modifiers,
            let strategy,
            let elementTarget,
            let windowRelative,
            let screenPoint,
            let originalWindowSize
        ):
            systemClickEditor(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: strategy,
                elementTarget: elementTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize
            )

        case .menuItemClick(let path):
            LabeledFieldRow(
                "Menu path:",
                labelFont: KeylooTypography.callout,
                labelColor: .secondary,
                spacing: metrics.compactSpacing
            ) {
                TextField(
                    "File > Save As...",
                    text: Binding(
                        get: { MacroActionKind.formatMenuPath(path) },
                        set: { raw in
                            updateKind(.menuItemClick(menuPath: MacroActionKind.parseMenuPath(raw)))
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.callout)
            }

        case .menuBarItemSelect(let itemTitle, let path):
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                LabeledFieldRow(
                    "Status item:",
                    labelFont: KeylooTypography.callout,
                    labelColor: .secondary,
                    spacing: metrics.compactSpacing
                ) {
                    TextField(
                        "Menu bar title",
                        text: Binding(
                            get: { itemTitle },
                            set: { updateKind(.menuBarItemSelect(itemTitle: $0, menuPath: path)) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                }

                LabeledFieldRow(
                    "Menu path:",
                    labelFont: KeylooTypography.callout,
                    labelColor: .secondary,
                    spacing: metrics.compactSpacing
                ) {
                    TextField(
                        "Item > Subitem",
                        text: Binding(
                            get: { MacroActionKind.formatMenuPath(path) },
                            set: { raw in
                                updateKind(
                                    .menuBarItemSelect(
                                        itemTitle: itemTitle,
                                        menuPath: MacroActionKind.parseMenuPath(raw)
                                    )
                                )
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                }
            }

        case .dockItemClick(let itemName, let targetBundleID):
            DockItemPickerView(
                itemName: itemName,
                targetBundleID: targetBundleID
            ) { newName, newBundleID in
                if let bundleID = newBundleID {
                    updateKind(.dockItemSelectingApp(name: newName, bundleID: bundleID))
                } else {
                    updateKind(.dockItemCustom(name: newName))
                }
            }

        case .activateApp(let app, let windowTitle):
            ActivateAppPickerView(app: app) { newApp in
                updateKind(.activateApp(app: newApp, windowTitle: windowTitle))
            }

        case .insertDate(let format):
            ViewThatFits(in: .horizontal) {
                LabeledFieldRow(
                    "Type current date as",
                    labelFont: KeylooTypography.body,
                    labelColor: nil,
                    spacing: metrics.controlSpacing
                ) {
                    dateFormatButton(format: format)
                }
                LabeledFieldRow(
                    "Type current date as",
                    labelFont: KeylooTypography.body,
                    labelColor: nil,
                    axis: .vertical,
                    spacing: metrics.compactSpacing
                ) {
                    dateFormatButton(format: format)
                }
            }

        case .manualWait(let seconds):
            let waitField = TextField(
                "1.0",
                value: Binding(
                    get: { seconds },
                    set: { updateKind(.manualWait(seconds: max(0.05, $0))) }
                ),
                format: .number.precision(.fractionLength(0...2))
            )
            .textFieldStyle(.roundedBorder)
            .font(KeylooTypography.callout)
            .frame(
                minWidth: metrics.numericFieldWidth,
                idealWidth: metrics.numericFieldWidth,
                maxWidth: metrics.numericFieldWidth * 1.4
            )
            .accessibilityLabel("Wait duration (seconds)")
            .accessibilityValue("\(seconds.formatted(.number.precision(.fractionLength(0...2)))) seconds")

            let waitStepper = AccessibleLabeledStepper(
                label: "Wait duration (seconds)",
                value: Binding(
                    get: { seconds },
                    set: { updateKind(.manualWait(seconds: max(0.1, ($0 * 10).rounded() / 10))) }
                ),
                in: 0.1...120,
                step: 0.5
            ) { currentSeconds in
                String(format: "%.1f seconds", currentSeconds)
            }

            ViewThatFits(in: .horizontal) {
                LabeledFieldRow(
                    "Wait",
                    labelFont: KeylooTypography.body,
                    labelColor: nil,
                    spacing: metrics.controlSpacing
                ) {
                    HStack(spacing: metrics.controlSpacing) {
                        waitField
                        waitStepper
                        Text("seconds")
                            .font(KeylooTypography.body)
                            .foregroundColor(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                LabeledFieldRow(
                    "Wait (seconds)",
                    labelFont: KeylooTypography.body,
                    labelColor: nil,
                    axis: .vertical,
                    spacing: metrics.compactSpacing
                ) {
                    HStack(spacing: metrics.controlSpacing) {
                        waitField
                        waitStepper
                    }
                }
            }

        case .cyborgWait(let prompt, let continueOnEnter):
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                TextField(
                    "Message shown in floating prompt…",
                    text: Binding(
                        get: { prompt },
                        set: { updateKind(.cyborgWait(prompt: $0, continueOnEnter: continueOnEnter)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.callout)
                Toggle(
                    "Continue when Return is pressed",
                    isOn: Binding(
                        get: { continueOnEnter },
                        set: { updateKind(.cyborgWait(prompt: prompt, continueOnEnter: $0)) }
                    )
                )
                .font(KeylooTypography.footnote)
            }

        case .executeAppleScript(let script):
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                AccessibleTextEditor(
                    label: "AppleScript code",
                    text: Binding(
                        get: { script },
                        set: {
                            cancelCompile()
                            compileResult = nil
                            updateKind(.executeAppleScript(script: $0))
                        }
                    ),
                    font: KeylooTypography.calloutMonospaced,
                    minHeight: metrics.scriptEditorMinHeight,
                    maxHeight: metrics.scriptEditorMaxHeight
                )

                HStack(alignment: .top, spacing: metrics.controlSpacing) {
                    Button("Compile") {
                        startCompile(script: script)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isCompiling)

                    if isCompiling {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Compiling…")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(.secondary)
                        }
                    } else if let res = compileResult {
                        HStack(alignment: .top, spacing: 4) {
                            Image(systemName: res.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(res.succeeded ? Color.keylooStatusSuccess : Color.keylooRecordIcon)
                                .font(KeylooTypography.smallIcon)
                            Text(res.succeeded ? "Compiled successfully" : (res.errorMessage ?? "Compile error"))
                                .font(KeylooTypography.footnote)
                                .foregroundColor(res.succeeded ? KeylooTheme.successText : KeylooTheme.recordText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .onChange(of: script) { _ in
                cancelCompile()
                compileResult = nil
            }
            .onDisappear {
                cancelCompile()
            }

        case .executeAppleShortcut(let shortcutName):
            HStack(spacing: metrics.controlSpacing) {
                if availableShortcuts.isEmpty {
                    TextField(
                        "Shortcut name",
                        text: Binding(
                            get: { shortcutName },
                            set: { updateKind(.executeAppleShortcut(shortcutName: $0)) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                } else {
                    Picker(
                        "Shortcut",
                        selection: Binding(
                            get: { shortcutName },
                            set: { updateKind(.executeAppleShortcut(shortcutName: $0)) }
                        )
                    ) {
                        Text("Select shortcut…").tag("")
                        ForEach(availableShortcuts, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .font(KeylooTypography.callout)
                    .frame(maxWidth: metrics.wideControlMaxWidth)
                }

                AccessibleIconButton(
                    systemImage: "arrow.clockwise",
                    label: "Reload Shortcuts list",
                    help: "Reload Shortcuts list"
                ) {
                    onRefreshShortcuts()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .executeMacro(let targetID):
            Picker(
                "Macro",
                selection: Binding(
                    get: { targetID },
                    set: { updateKind(.executeMacro(macroID: $0)) }
                )
            ) {
                ForEach(otherMacros) { m in
                    Text(m.name).tag(m.id)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(maxWidth: metrics.macroPickerMaxWidth)

        case .openURL(let urlString, let browserBundleID):
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                TextField(
                    "https://example.com",
                    text: Binding(
                        get: { urlString },
                        set: { updateKind(.openURL(urlString: $0, browserBundleID: browserBundleID)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.callout)

                if !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !OpenURLValidator.isValidWebURL(urlString)
                {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(Color.keylooStatusWarning)
                        Text("Only http:// and https:// URLs with a valid host are allowed.")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(KeylooTheme.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                OpenURLBrowserPickerView(browserBundleID: browserBundleID) { newBrowserBundleID in
                    updateKind(.openURL(urlString: urlString, browserBundleID: newBrowserBundleID))
                }
            }
        }
    }

    private func formattedWaitBadge(_ seconds: Double) -> String {
        "\(seconds.formatted(.number.precision(.fractionLength(0...2))))s wait"
    }

    private var optionsAccessibilityValue: String {
        var parts: [String] = []
        if action.waitBeforeSeconds > 0 {
            parts.append(formattedWaitBadge(action.waitBeforeSeconds))
        }
        if action.shouldAutoLaunchApp {
            parts.append("Auto-launch enabled")
        }
        return parts.isEmpty ? "Default options" : parts.joined(separator: ", ")
    }

    private var stepOptionsDrawer: some View {
        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            Divider()
            stepWaitBeforeRow
            stepAutoLaunchRow
        }
        .padding(.top, 2)
    }

    private var stepWaitBeforeRow: some View {
        let waitBinding = Binding<Double>(
            get: { action.waitBeforeSeconds },
            set: { newSeconds in
                updateAction { $0 = $0.updatingWaitBeforeSeconds(newSeconds) }
            }
        )
        let stepperBinding = Binding<Double>(
            get: { action.waitBeforeSeconds },
            set: { newSeconds in
                let rounded = (newSeconds * 10).rounded() / 10
                updateAction { $0 = $0.updatingWaitBeforeSeconds(rounded) }
            }
        )

        let waitField = TextField(
            "0",
            value: waitBinding,
            format: .number.precision(.fractionLength(0...2))
        )
        .textFieldStyle(.roundedBorder)
        .font(KeylooTypography.callout)
        .frame(
            minWidth: metrics.numericFieldWidth * 0.85,
            idealWidth: metrics.numericFieldWidth,
            maxWidth: metrics.numericFieldWidth * 1.3
        )
        .accessibilityLabel("Wait before step (seconds)")
        .accessibilityValue("\(action.waitBeforeSeconds.formatted(.number.precision(.fractionLength(0...2)))) seconds")

        let waitStepper = AccessibleLabeledStepper(
            label: "Wait before step (seconds)",
            value: stepperBinding,
            in: 0...MacroLimits.maxWaitSeconds,
            step: 0.5
        ) { currentSeconds in
            String(format: "%.1f seconds", currentSeconds)
        }

        return ViewThatFits(in: .horizontal) {
            LabeledFieldRow(
                "Wait before:",
                labelFont: KeylooTypography.footnote,
                labelColor: .secondary,
                spacing: metrics.controlSpacing
            ) {
                HStack(spacing: metrics.compactSpacing) {
                    waitField
                    waitStepper
                    Text("seconds")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .accessibilityHidden(true)
                }
            }
            LabeledFieldRow(
                "Wait before (seconds):",
                labelFont: KeylooTypography.footnote,
                labelColor: .secondary,
                axis: .vertical,
                spacing: metrics.compactSpacing
            ) {
                HStack(spacing: metrics.compactSpacing) {
                    waitField
                    waitStepper
                }
            }
        }
    }

    private var stepAutoLaunchRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(
                "Auto-launch app",
                isOn: Binding<Bool>(
                    get: { action.shouldAutoLaunchApp },
                    set: { enabled in
                        updateAction { $0 = $0.updatingAutoLaunchApp(enabled) }
                    }
                )
            )
            .font(KeylooTypography.footnote)
            .disabled(action.appScope == nil)

            if action.appScope == nil {
                Text("Available when this step targets a specific app.")
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func systemClickEditor(
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            clickSummaryRow
            clickPrimaryControlsRow(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: strategy,
                elementTarget: elementTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize
            )

            if strategy == .windowRelative {
                windowRelativeCoordinatesRow(
                    wp: windowRelative ?? ClickCoordinateDefaults.windowRelative,
                    button: button,
                    clickCount: clickCount,
                    modifiers: modifiers,
                    strategy: strategy,
                    elementTarget: elementTarget,
                    screenPoint: screenPoint,
                    originalWindowSize: originalWindowSize
                )
            } else if strategy == .screenRelative {
                screenRelativeCoordinatesRow(
                    sp: screenPoint ?? ClickCoordinateDefaults.screenPoint,
                    button: button,
                    clickCount: clickCount,
                    modifiers: modifiers,
                    strategy: strategy,
                    elementTarget: elementTarget,
                    windowRelative: windowRelative,
                    originalWindowSize: originalWindowSize
                )
            }

            clickModifiersRow(
                modifiers: modifiers,
                button: button,
                clickCount: clickCount,
                strategy: strategy,
                elementTarget: elementTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize
            )
        }
    }

    private var clickSummaryRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.controlSpacing) {
                Text(action.summary)
                    .font(KeylooTypography.calloutMedium)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Re-pick") {
                    onRepickClickElement()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(minHeight: 24)
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                Text(action.summary)
                    .font(KeylooTypography.calloutMedium)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Re-pick") {
                    onRepickClickElement()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(minHeight: 24)
            }
        }
    }

    private func clickPrimaryControlsRow(
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        let strategyPicker = Picker(
            "Strategy",
            selection: Binding<ClickTargetStrategy>(
                get: { strategy },
                set: { newStrategy in
                    updateKind(action.kind.updatingClickStrategy(newStrategy))
                }
            )
        ) {
            ForEach(ClickTargetStrategy.allCases, id: \.self) { st in
                Text(st.displayName).tag(st)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .font(KeylooTypography.callout)
        .frame(maxWidth: metrics.wideControlMaxWidth)

        let buttonPicker = Picker(
            "Mouse button",
            selection: Binding<MouseButtonType>(
                get: { button },
                set: { newButton in
                    updateKind(
                        .systemClick(
                            button: newButton,
                            clickCount: clickCount,
                            modifiers: modifiers,
                            strategy: strategy,
                            elementTarget: elementTarget,
                            windowRelative: windowRelative,
                            screenPoint: screenPoint,
                            originalWindowSize: originalWindowSize
                        )
                    )
                }
            )
        ) {
            ForEach(MouseButtonType.allCases, id: \.self) { mouseButton in
                Text(mouseButton.displayName).tag(mouseButton)
            }
        }
        .labelsHidden()
        .font(KeylooTypography.callout)
        .frame(minWidth: metrics.mediumPickerWidth * 0.85, maxWidth: metrics.mediumPickerWidth * 1.2)
        .accessibilityLabel("Mouse button")

        let clicksPicker = Picker(
            "Clicks",
            selection: Binding<Int>(
                get: { clickCount },
                set: { newCount in
                    updateKind(
                        .systemClick(
                            button: button,
                            clickCount: newCount,
                            modifiers: modifiers,
                            strategy: strategy,
                            elementTarget: elementTarget,
                            windowRelative: windowRelative,
                            screenPoint: screenPoint,
                            originalWindowSize: originalWindowSize
                        )
                    )
                }
            )
        ) {
            Text("1×").tag(1)
            Text("2×").tag(2)
            Text("3×").tag(3)
        }
        .labelsHidden()
        .font(KeylooTypography.callout)
        .frame(minWidth: metrics.compactPickerWidth, maxWidth: metrics.compactPickerWidth * 1.4)
        .accessibilityLabel("Click count")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.controlSpacing) {
                strategyPicker
                buttonPicker
                clicksPicker
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                strategyPicker
                HStack(spacing: metrics.controlSpacing) {
                    buttonPicker
                    clicksPicker
                }
            }
        }
    }

    private func windowRelativeCoordinatesRow(
        wp: RelativePoint,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        let xField = clickCoordinateField(
            label: "X",
            accessibilityLabel: "Window X coordinate",
            value: Binding<Double>(
                get: { wp.x },
                set: { newX in
                    guard newX.isFinite else { return }
                    let updated = RelativePoint(x: newX, y: wp.y, baseCorner: wp.baseCorner)
                    updateKind(
                        .systemClick(
                            button: button,
                            clickCount: clickCount,
                            modifiers: modifiers,
                            strategy: strategy,
                            elementTarget: elementTarget,
                            windowRelative: updated,
                            screenPoint: screenPoint,
                            originalWindowSize: originalWindowSize
                        )
                    )
                }
            )
        )
        let yField = clickCoordinateField(
            label: "Y",
            accessibilityLabel: "Window Y coordinate",
            value: Binding<Double>(
                get: { wp.y },
                set: { newY in
                    guard newY.isFinite else { return }
                    let updated = RelativePoint(x: wp.x, y: newY, baseCorner: wp.baseCorner)
                    updateKind(
                        .systemClick(
                            button: button,
                            clickCount: clickCount,
                            modifiers: modifiers,
                            strategy: strategy,
                            elementTarget: elementTarget,
                            windowRelative: updated,
                            screenPoint: screenPoint,
                            originalWindowSize: originalWindowSize
                        )
                    )
                }
            )
        )
        let corner = cornerPicker(
            wp: wp,
            button: button,
            clickCount: clickCount,
            modifiers: modifiers,
            strategy: strategy,
            elementTarget: elementTarget,
            screenPoint: screenPoint,
            originalWindowSize: originalWindowSize
        )

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.controlSpacing) {
                corner
                xField
                yField
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                corner
                HStack(spacing: metrics.controlSpacing) {
                    xField
                    yField
                }
            }
        }
    }

    private func screenRelativeCoordinatesRow(
        sp: CodablePoint,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        HStack(spacing: metrics.controlSpacing) {
            clickCoordinateField(
                label: "X",
                accessibilityLabel: "Screen X coordinate",
                value: Binding<Double>(
                    get: { sp.x },
                    set: { newX in
                        guard newX.isFinite else { return }
                        let updated = CodablePoint(x: newX, y: sp.y)
                        updateKind(
                            .systemClick(
                                button: button,
                                clickCount: clickCount,
                                modifiers: modifiers,
                                strategy: strategy,
                                elementTarget: elementTarget,
                                windowRelative: windowRelative,
                                screenPoint: updated,
                                originalWindowSize: originalWindowSize
                            )
                        )
                    }
                )
            )
            clickCoordinateField(
                label: "Y",
                accessibilityLabel: "Screen Y coordinate",
                value: Binding<Double>(
                    get: { sp.y },
                    set: { newY in
                        guard newY.isFinite else { return }
                        let updated = CodablePoint(x: sp.x, y: newY)
                        updateKind(
                            .systemClick(
                                button: button,
                                clickCount: clickCount,
                                modifiers: modifiers,
                                strategy: strategy,
                                elementTarget: elementTarget,
                                windowRelative: windowRelative,
                                screenPoint: updated,
                                originalWindowSize: originalWindowSize
                            )
                        )
                    }
                )
            )
        }
    }

    private func clickCoordinateField(
        label: String,
        accessibilityLabel: String,
        value: Binding<Double>
    ) -> some View {
        LabeledFieldRow(
            "\(label):",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: 4
        ) {
            TextField(
                label,
                value: value,
                format: .number.precision(.fractionLength(0...1))
            )
            .textFieldStyle(.roundedBorder)
            .font(KeylooTypography.callout)
            .frame(
                minWidth: metrics.numericFieldWidth * 0.8,
                idealWidth: metrics.numericFieldWidth,
                maxWidth: metrics.numericFieldWidth * 1.25
            )
            .accessibilityLabel(accessibilityLabel)
        }
    }

    private func clickModifiersRow(
        modifiers: ModifierFlags,
        button: MouseButtonType,
        clickCount: Int,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        let modifierOptions: [ClickModifierOption] = [
            ClickModifierOption(flag: .control, symbol: "⌃", name: "Control"),
            ClickModifierOption(flag: .option, symbol: "⌥", name: "Option"),
            ClickModifierOption(flag: .shift, symbol: "⇧", name: "Shift"),
            ClickModifierOption(flag: .command, symbol: "⌘", name: "Command")
        ]

        return LabeledFieldRow(
            "Modifiers:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            HStack(spacing: 4) {
                ForEach(modifierOptions) { option in
                    let isSelected = modifiers.contains(option.flag)
                    Button {
                        var updatedModifiers = modifiers
                        if isSelected {
                            updatedModifiers.remove(option.flag)
                        } else {
                            updatedModifiers.insert(option.flag)
                        }
                        updateKind(
                            .systemClick(
                                button: button,
                                clickCount: clickCount,
                                modifiers: updatedModifiers,
                                strategy: strategy,
                                elementTarget: elementTarget,
                                windowRelative: windowRelative,
                                screenPoint: screenPoint,
                                originalWindowSize: originalWindowSize
                            )
                        )
                    } label: {
                        Text(option.symbol)
                            .font(KeylooTypography.calloutRoundedSemibold)
                            .foregroundColor(isSelected ? KeylooTheme.accentText : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(
                                        isSelected
                                            ? KeylooTheme.accentSubtleFill
                                            : Color(NSColor.controlBackgroundColor)
                                    )
                            )
                            .keylooInputBorder(cornerRadius: 5, isHighlighted: isSelected)
                    }
                    .buttonStyle(.accessibleIcon(cornerRadius: 5))
                    .accessibilityLabel("\(option.name) modifier")
                    .accessibilityValue(isSelected ? "On" : "Off")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .help(option.name)
                }
            }
        }
    }

    private func cornerPicker(
        wp: RelativePoint,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    ) -> some View {
        Picker(
            "Corner",
            selection: Binding(
                get: { wp.baseCorner },
                set: { newCorner in
                    let updated = RelativePoint(x: wp.x, y: wp.y, baseCorner: newCorner)
                    updateKind(
                        .systemClick(
                            button: button,
                            clickCount: clickCount,
                            modifiers: modifiers,
                            strategy: strategy,
                            elementTarget: elementTarget,
                            windowRelative: updated,
                            screenPoint: screenPoint,
                            originalWindowSize: originalWindowSize
                        )
                    )
                }
            )
        ) {
            ForEach(RelativeCorner.allCases, id: \.self) { c in
                Text("\(c.shortSymbol) \(c.displayName)").tag(c)
            }
        }
        .labelsHidden()
        .font(KeylooTypography.callout)
        .frame(minWidth: metrics.mediumPickerWidth, maxWidth: metrics.mediumPickerWidth * 1.4)
    }

    private func dateFormatButton(format: DateFormatSpec) -> some View {
        Button {
            showDatePopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Text(format.format(Date()))
                    .font(KeylooTypography.calloutMonospacedSemibold)
                    .foregroundColor(KeylooTheme.accentText)
                Image(systemName: "chevron.down")
                    .font(KeylooTypography.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(KeylooTheme.accentSubtleFill))
        }
        .buttonStyle(.accessibleIcon(cornerRadius: 6))
        .accessibilityLabel("Date format")
        .accessibilityValue(format.format(Date()))
        .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
            DateFormatEditorPopover(
                spec: Binding(
                    get: { format },
                    set: { updateKind(.insertDate(format: $0)) }
                )
            )
        }
    }

    private func cancelCompile() {
        compileTask?.cancel()
        compileTask = nil
        activeCompileScript = nil
        isCompiling = false
    }

    private func startCompile(script: String) {
        compileTask?.cancel()
        isCompiling = true
        compileResult = nil
        activeCompileScript = script

        compileTask = Task {
            let result = await AppleScriptService.compile(script)
            guard !Task.isCancelled, activeCompileScript == script else {
                return
            }
            isCompiling = false
            compileTask = nil
            activeCompileScript = nil
            compileResult = result
            if result.succeeded {
                AccessibilityAnnouncer.shared.announce(
                    "AppleScript compiled successfully",
                    priority: .medium
                )
            } else {
                let message = result.errorMessage ?? "Compile error"
                AccessibilityAnnouncer.shared.announce(
                    "AppleScript compile error: \(message)",
                    priority: .high
                )
            }
        }
    }
}

private struct ClickModifierOption: Identifiable, Sendable {
    let flag: ModifierFlags
    let symbol: String
    let name: String
    var id: String { symbol }
}

@MainActor
private struct DockItemPickerView: View {
    private static let customModeTag = "__keyloo_custom_dock_item__"

    @ObservedObject private var runningAppsStore: RunningAppsStore
    let itemName: String
    let targetBundleID: String?
    let onChange: @MainActor (String, String?) -> Void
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
                        text: Binding<String>(
                            get: { itemName },
                            set: { onChange($0, nil) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                }
            }
        }
    }
}

@MainActor
private struct ActivateAppPickerView: View {
    @ObservedObject private var runningAppsStore: RunningAppsStore
    let app: AppReference
    let onSelectApp: @MainActor (AppReference) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        app: AppReference,
        runningAppsStore: RunningAppsStore? = nil,
        onSelectApp: @escaping @MainActor (AppReference) -> Void
    ) {
        self.app = app
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
        self.onSelectApp = onSelectApp
    }

    var body: some View {
        HStack(spacing: metrics.controlSpacing) {
            Picker(
                "App",
                selection: Binding(
                    get: { app.bundleID },
                    set: { newID in
                        let name =
                            runningAppsStore.installedApps().first(where: { $0.bundleID == newID })?.name ?? newID
                        onSelectApp(AppReference(bundleID: newID, name: name))
                    }
                )
            ) {
                Text(app.name).tag(app.bundleID)
                ForEach(runningAppsStore.installedApps().filter { $0.bundleID != app.bundleID }, id: \.bundleID) {
                    item in
                    Text(item.name).tag(item.bundleID)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(maxWidth: metrics.wideControlMaxWidth)
        }
    }
}

@MainActor
private struct OpenURLBrowserPickerView: View {
    @ObservedObject private var iconCache: AppIconCache
    let browserBundleID: String?
    let onSelectBrowser: @MainActor (String?) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        browserBundleID: String?,
        iconCache: AppIconCache? = nil,
        onSelectBrowser: @escaping @MainActor (String?) -> Void
    ) {
        self.browserBundleID = browserBundleID
        self._iconCache = ObservedObject(wrappedValue: iconCache ?? .shared)
        self.onSelectBrowser = onSelectBrowser
    }

    var body: some View {
        let browsers = iconCache.installedWebBrowsers()
        let trimmedBrowserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isKnownBrowser =
            trimmedBrowserID.isEmpty
            || browsers.contains(where: { $0.bundleID.caseInsensitiveCompare(trimmedBrowserID) == .orderedSame })

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            LabeledFieldRow(
                "Browser:",
                labelFont: KeylooTypography.footnote,
                labelColor: .secondary,
                spacing: metrics.controlSpacing
            ) {
                Picker(
                    "Browser",
                    selection: Binding(
                        get: { isKnownBrowser ? trimmedBrowserID : "" },
                        set: { newID in
                            onSelectBrowser(newID.isEmpty ? nil : newID)
                        }
                    )
                ) {
                    Text("Default Browser").tag("")
                    ForEach(browsers, id: \.bundleID) { browser in
                        Text(browser.name).tag(browser.bundleID)
                    }
                }
                .labelsHidden()
                .font(KeylooTypography.callout)
                .frame(maxWidth: metrics.browserPickerMaxWidth)
            }

            if iconCache.hasLoadedWebBrowsers && !isKnownBrowser {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.compactSpacing) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(KeylooTheme.recordText)
                        Text("Unverified browser: \(trimmedBrowserID)")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(KeylooTheme.recordText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Reset to Default") {
                            onSelectBrowser(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: 24)
                    }
                    VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                        HStack(alignment: .top, spacing: metrics.compactSpacing) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(KeylooTypography.smallIcon)
                                .foregroundColor(KeylooTheme.recordText)
                            Text("Unverified browser: \(trimmedBrowserID)")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(KeylooTheme.recordText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button("Reset to Default") {
                            onSelectBrowser(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: 24)
                    }
                }
            }
        }
    }
}
