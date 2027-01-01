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

@MainActor
public struct ActionRowView: View, Equatable {
    @ObservedObject private var iconCache = AppIconCache.shared
    public let index: Int
    public let totalCount: Int
    public let action: MacroAction
    public let availableShortcuts: [String]
    public let otherMacros: [MacroReference]

    private let onUpdate: @MainActor (MacroAction) -> Void
    private let onDelete: @MainActor () -> Void
    private let onMoveUp: @MainActor () -> Void
    private let onMoveDown: @MainActor () -> Void
    private let onConvertTypedTextToPaste: @MainActor () -> Void
    private let onConvertTypedTextToKeystrokes: @MainActor () -> Void
    private let onRepickClickElement: @MainActor () -> Void
    private let onConvertClickToCoordinate: @MainActor () -> Void
    private let onHotkeyRecordingChanged: (Bool) -> Void
    private let onRefreshShortcuts: @MainActor () -> Void

    @State private var showDatePopover = false
    @State private var compileResult: AppleScriptCompileResult?

    public init(
        index: Int,
        totalCount: Int = 1,
        action: MacroAction,
        availableShortcuts: [String] = [],
        otherMacros: [MacroReference] = [],
        onUpdate: @escaping @MainActor (MacroAction) -> Void,
        onDelete: @escaping @MainActor () -> Void,
        onMoveUp: @escaping @MainActor () -> Void = {},
        onMoveDown: @escaping @MainActor () -> Void = {},
        onConvertTypedTextToPaste: @escaping @MainActor () -> Void,
        onConvertTypedTextToKeystrokes: @escaping @MainActor () -> Void,
        onRepickClickElement: @escaping @MainActor () -> Void,
        onConvertClickToCoordinate: @escaping @MainActor () -> Void,
        onHotkeyRecordingChanged: @escaping (Bool) -> Void,
        onRefreshShortcuts: @escaping @MainActor () -> Void
    ) {
        self.index = index
        self.totalCount = totalCount
        self.action = action
        self.availableShortcuts = availableShortcuts
        self.otherMacros = otherMacros
        self.onUpdate = onUpdate
        self.onDelete = onDelete
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onConvertTypedTextToPaste = onConvertTypedTextToPaste
        self.onConvertTypedTextToKeystrokes = onConvertTypedTextToKeystrokes
        self.onRepickClickElement = onRepickClickElement
        self.onConvertClickToCoordinate = onConvertClickToCoordinate
        self.onHotkeyRecordingChanged = onHotkeyRecordingChanged
        self.onRefreshShortcuts = onRefreshShortcuts
    }

    nonisolated public static func == (lhs: ActionRowView, rhs: ActionRowView) -> Bool {
        lhs.index == rhs.index
            && lhs.totalCount == rhs.totalCount
            && lhs.action == rhs.action
            && lhs.availableShortcuts == rhs.availableShortcuts
            && lhs.otherMacros == rhs.otherMacros
    }

    private func updateKind(_ newKind: MacroActionKind) {
        var copy = action
        copy.kind = newKind
        onUpdate(copy)
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Step number badge
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color(NSColor.separatorColor).opacity(0.35)))
                .padding(.top, 2)

            // Icon
            Image(systemName: action.kind.sfSymbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(KeylooTheme.accentText)
                .frame(width: 22, height: 22)
                .padding(.top, 2)

            // Main inline editor
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(action.kind.categoryName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)

                    if let scope = action.appScope {
                        HStack(spacing: 4) {
                            AppIconView(bundleID: scope.bundleID, size: 12, iconCache: iconCache)
                            Text(scope.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(NSColor.separatorColor).opacity(0.25)))
                    }
                    Spacer()
                }

                editorBody
            }

            // More menu
            Menu {
                Button("Move Up") {
                    onMoveUp()
                }
                .disabled(index <= 0)
                Button("Move Down") {
                    onMoveDown()
                }
                .disabled(index >= totalCount - 1)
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
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(minWidth: 24, minHeight: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Step \(index + 1) actions")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(NSColor.separatorColor).opacity(0.6), lineWidth: 0.7)
        )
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
    private var editorBody: some View {
        switch action.kind {
        case .systemKeystroke(let keystroke):
            HStack(spacing: 8) {
                Text("Press")
                    .font(.system(size: 13))
                HotkeyRecorderView(
                    keystroke: Binding(
                        get: { keystroke },
                        set: { if let k = $0 { updateKind(.systemKeystroke(k)) } }
                    ),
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
            .font(.system(size: 12))
            .lineLimit(1...4)

        case .pasteText(let text, let strategy):
            VStack(alignment: .leading, spacing: 6) {
                Picker("Strategy", selection: Binding(
                    get: { strategy },
                    set: { newStrategy in
                        updateKind(.pasteText(text: newStrategy == .currentClipboard ? "" : text, strategy: newStrategy))
                    }
                )) {
                    ForEach(PasteStrategy.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)

                if strategy == .customText {
                    TextEditor(
                        text: Binding(
                            get: { text },
                            set: { updateKind(.pasteText(text: $0, strategy: strategy)) }
                        )
                    )
                    .font(.system(size: 12))
                    .frame(minHeight: 54, maxHeight: 110)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(NSColor.separatorColor), lineWidth: 0.6))
                } else {
                    Text("Pastes whatever is currently on your clipboard.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(action.summary)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Button("Re-pick") {
                        onRepickClickElement()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(minHeight: 24)
                }

                HStack(spacing: 10) {
                    Picker("Strategy", selection: Binding(
                        get: { strategy },
                        set: { newStrategy in
                            updateKind(
                                .systemClick(
                                    button: button,
                                    clickCount: clickCount,
                                    modifiers: modifiers,
                                    strategy: newStrategy,
                                    elementTarget: elementTarget,
                                    windowRelative: windowRelative,
                                    screenPoint: screenPoint,
                                    originalWindowSize: originalWindowSize
                                )
                            )
                        }
                    )) {
                        ForEach(ClickTargetStrategy.allCases, id: \.self) { st in
                            Text(st.displayName).tag(st)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 220)

                    if strategy == .windowRelative, let wp = windowRelative {
                        Picker("Corner", selection: Binding(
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
                        )) {
                            ForEach(RelativeCorner.allCases, id: \.self) { c in
                                Text("\(c.shortSymbol) \(c.displayName)").tag(c)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 125)
                    }

                    Picker("Clicks", selection: Binding(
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
                    )) {
                        Text("1×").tag(1)
                        Text("2×").tag(2)
                        Text("3×").tag(3)
                    }
                    .labelsHidden()
                    .frame(width: 62)
                }
            }

        case .menuItemClick(let path):
            HStack(spacing: 6) {
                Text("Menu path:")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                TextField(
                    "File > Save As...",
                    text: Binding(
                        get: { path.joined(separator: " > ") },
                        set: { raw in
                            let parts = raw.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                            updateKind(.menuItemClick(menuPath: parts))
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            }

        case .menuBarItemSelect(let itemTitle, let path):
            HStack(spacing: 6) {
                Text("Status item:")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                TextField(
                    "Menu bar title",
                    text: Binding(
                        get: { itemTitle },
                        set: { updateKind(.menuBarItemSelect(itemTitle: $0, menuPath: path)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            }

        case .dockItemClick(let itemName, let targetBundleID):
            HStack(spacing: 6) {
                Text("Dock icon:")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                TextField(
                    "App name",
                    text: Binding(
                        get: { itemName },
                        set: { updateKind(.dockItemClick(itemName: $0, targetBundleID: targetBundleID)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            }

        case .activateApp(let app, let windowTitle):
            HStack(spacing: 8) {
                Picker("App", selection: Binding(
                    get: { app.bundleID },
                    set: { newID in
                        let name = iconCache.installedApps().first(where: { $0.bundleID == newID })?.name ?? newID
                        updateKind(.activateApp(app: AppReference(bundleID: newID, name: name), windowTitle: windowTitle))
                    }
                )) {
                    Text(app.name).tag(app.bundleID)
                    ForEach(iconCache.installedApps().filter { $0.bundleID != app.bundleID }, id: \.bundleID) { item in
                        Text(item.name).tag(item.bundleID)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 220)
            }

        case .insertDate(let format):
            HStack(spacing: 8) {
                Text("Type current date as")
                    .font(.system(size: 13))
                Button {
                    showDatePopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text(format.format(Date()))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(KeylooTheme.accentText)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(KeylooTheme.accentSubtleFill))
                }
                .buttonStyle(.accessibleIcon(cornerRadius: 6))
                .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
                    DateFormatEditorPopover(
                        spec: Binding(
                            get: { format },
                            set: { updateKind(.insertDate(format: $0)) }
                        )
                    )
                }
            }

        case .manualWait(let seconds):
            HStack(spacing: 8) {
                Text("Wait")
                    .font(.system(size: 13))
                TextField(
                    "1.0",
                    value: Binding(
                        get: { seconds },
                        set: { updateKind(.manualWait(seconds: max(0.05, $0))) }
                    ),
                    format: .number.precision(.fractionLength(0...2))
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
                Stepper("", value: Binding(
                    get: { seconds },
                    set: { updateKind(.manualWait(seconds: max(0.1, ($0 * 10).rounded() / 10))) }
                ), in: 0.1...120, step: 0.5)
                .labelsHidden()
                Text("seconds")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }

        case .cyborgWait(let prompt, let continueOnEnter):
            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    "Prompt shown in floating HUD…",
                    text: Binding(
                        get: { prompt },
                        set: { updateKind(.cyborgWait(prompt: $0, continueOnEnter: continueOnEnter)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                Toggle(
                    "Continue when Return is pressed",
                    isOn: Binding(
                        get: { continueOnEnter },
                        set: { updateKind(.cyborgWait(prompt: prompt, continueOnEnter: $0)) }
                    )
                )
                .font(.system(size: 11))
            }

        case .executeAppleScript(let script):
            VStack(alignment: .leading, spacing: 6) {
                TextEditor(
                    text: Binding(
                        get: { script },
                        set: {
                            compileResult = nil
                            updateKind(.executeAppleScript(script: $0))
                        }
                    )
                )
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 72, maxHeight: 150)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(NSColor.separatorColor), lineWidth: 0.6))

                HStack(spacing: 8) {
                    Button("Compile") {
                        let result = AppleScriptService.compile(script)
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
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let res = compileResult {
                        HStack(spacing: 4) {
                            Image(systemName: res.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(res.succeeded ? KeylooTheme.successText : KeylooTheme.recordText)
                                .font(.system(size: 11))
                            Text(res.succeeded ? "Compiled successfully" : (res.errorMessage ?? "Compile error"))
                                .font(.system(size: 11))
                                .foregroundColor(res.succeeded ? KeylooTheme.successText : KeylooTheme.recordText)
                                .lineLimit(2)
                        }
                    }
                }
            }

        case .executeAppleShortcut(let shortcutName):
            HStack(spacing: 8) {
                if availableShortcuts.isEmpty {
                    TextField(
                        "Shortcut name",
                        text: Binding(
                            get: { shortcutName },
                            set: { updateKind(.executeAppleShortcut(shortcutName: $0)) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                } else {
                    Picker("Shortcut", selection: Binding(
                        get: { shortcutName },
                        set: { updateKind(.executeAppleShortcut(shortcutName: $0)) }
                    )) {
                        Text("Select shortcut…").tag("")
                        ForEach(availableShortcuts, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }

                Button {
                    onRefreshShortcuts()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reload Shortcuts list")
            }

        case .executeMacro(let targetID):
            Picker("Macro", selection: Binding(
                get: { targetID },
                set: { updateKind(.executeMacro(macroID: $0)) }
            )) {
                ForEach(otherMacros) { m in
                    Text(m.name).tag(m.id)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 280)

        case .openURL(let urlString, let browserBundleID):
            let browsers = iconCache.installedWebBrowsers()
            let trimmedBrowserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isKnownBrowser = trimmedBrowserID.isEmpty
                || browsers.contains(where: { $0.bundleID.caseInsensitiveCompare(trimmedBrowserID) == .orderedSame })

            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    "https://example.com",
                    text: Binding(
                        get: { urlString },
                        set: { updateKind(.openURL(urlString: $0, browserBundleID: browserBundleID)) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))

                if !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !OpenURLValidator.isValidWebURL(urlString) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(KeylooTheme.warningText)
                        Text("Only http:// and https:// URLs with a valid host are allowed.")
                            .font(.system(size: 11))
                            .foregroundColor(KeylooTheme.warningText)
                    }
                }

                HStack(spacing: 8) {
                    Text("Browser:")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Picker("Browser", selection: Binding(
                        get: { isKnownBrowser ? trimmedBrowserID : "" },
                        set: { newID in
                            updateKind(.openURL(urlString: urlString, browserBundleID: newID.isEmpty ? nil : newID))
                        }
                    )) {
                        Text("Default Browser").tag("")
                        ForEach(browsers, id: \.bundleID) { browser in
                            Text(browser.name).tag(browser.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }

                if !isKnownBrowser {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 11))
                            .foregroundColor(KeylooTheme.recordText)
                        Text("Unverified browser: \(trimmedBrowserID)")
                            .font(.system(size: 11))
                            .foregroundColor(KeylooTheme.recordText)
                            .lineLimit(1)
                        Button("Reset to Default") {
                            updateKind(.openURL(urlString: urlString, browserBundleID: nil))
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
