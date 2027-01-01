import Foundation

public struct AppReference: Codable, Hashable, Sendable {
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public enum PasteStrategy: String, Codable, CaseIterable, Hashable, Sendable {
    case customText
    case currentClipboard

    public var displayName: String {
        switch self {
        case .customText: return "Custom text"
        case .currentClipboard: return "Current clipboard"
        }
    }
}

public enum MouseButtonType: String, Codable, CaseIterable, Hashable, Sendable {
    case left
    case right
    case other

    public var displayName: String {
        switch self {
        case .left: return "Click"
        case .right: return "Right-click"
        case .other: return "Middle-click"
        }
    }
}

public enum ClickCoordinateDefaults {
    public static let windowRelative = RelativePoint(x: 100, y: 100, baseCorner: .topLeft)
    public static let screenPoint = CodablePoint(x: 400, y: 300)
}

public enum MacroActionKind: Codable, Hashable, Sendable {
    case systemKeystroke(Keystroke)
    case typedText(text: String)
    case pasteText(text: String, strategy: PasteStrategy)
    case systemClick(
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?
    )
    case menuItemClick(menuPath: [String])
    case menuBarItemSelect(itemTitle: String, menuPath: [String])
    case dockItemClick(itemName: String, targetBundleID: String?)
    case activateApp(app: AppReference, windowTitle: String?)
    case insertDate(format: DateFormatSpec)
    case manualWait(seconds: Double)
    case cyborgWait(prompt: String, continueOnEnter: Bool)
    case executeAppleScript(script: String)
    case executeAppleShortcut(shortcutName: String)
    case executeMacro(macroID: UUID)
    case openURL(urlString: String, browserBundleID: String?)

    public var categoryName: String {
        switch self {
        case .systemKeystroke: return "Press Key"
        case .typedText: return "Type Text"
        case .pasteText: return "Paste"
        case .systemClick: return "Click"
        case .menuItemClick: return "Click Menu Item"
        case .menuBarItemSelect: return "Menu Bar Item"
        case .dockItemClick: return "Dock Item"
        case .activateApp: return "Activate App"
        case .insertDate: return "Insert Date"
        case .manualWait: return "Wait"
        case .cyborgWait: return "Pause for User"
        case .executeAppleScript: return "Run AppleScript"
        case .executeAppleShortcut: return "Run Shortcut"
        case .executeMacro: return "Run Macro"
        case .openURL: return "Open URL"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .systemKeystroke: return "command"
        case .typedText: return "keyboard"
        case .pasteText: return "doc.on.clipboard"
        case .systemClick: return "cursorarrow.click"
        case .menuItemClick: return "filemenu.and.selection"
        case .menuBarItemSelect: return "menubar.rectangle"
        case .dockItemClick: return "dock.rectangle"
        case .activateApp: return "app.badge"
        case .insertDate: return "calendar"
        case .manualWait: return "clock"
        case .cyborgWait: return "hand.raised"
        case .executeAppleScript: return "applescript"
        case .executeAppleShortcut: return "bolt.square"
        case .executeMacro: return "play.square.stack"
        case .openURL: return "safari"
        }
    }

    public var summary: String {
        switch self {
        case .systemKeystroke(let keystroke):
            return "Press \(keystroke.displayString)"
        case .typedText(let text):
            let preview = text.count > 40 ? "\(text.prefix(40))…" : text
            return "Type \"\(preview)\""
        case .pasteText(let text, let strategy):
            switch strategy {
            case .currentClipboard:
                return "Paste current clipboard"
            case .customText:
                let preview = text.replacingOccurrences(of: "\n", with: " ")
                let clipped = preview.count > 40 ? "\(preview.prefix(40))…" : preview
                return "Paste \"\(clipped)\""
            }
        case .systemClick(
            let button, let clickCount, let modifiers, let strategy, let elementTarget, let windowRelative,
            let screenPoint, _):
            let prefix: String
            if clickCount == 2 {
                prefix = "Double-click"
            } else if clickCount >= 3 {
                prefix = "Triple-click"
            } else {
                prefix = button.displayName
            }
            let modText = modifiers.isEmpty ? "" : "\(modifiers.displaySymbols) "
            switch strategy {
            case .element:
                return "\(modText)\(prefix) \(elementTarget?.displayLabel ?? "element")"
            case .windowRelative:
                if let wp = windowRelative {
                    return "\(modText)\(prefix) window (\(Int(wp.x)), \(Int(wp.y))) \(wp.baseCorner.shortSymbol)"
                }
                return "\(modText)\(prefix) window coordinate"
            case .screenRelative:
                if let sp = screenPoint {
                    return "\(modText)\(prefix) screen (\(Int(sp.x)), \(Int(sp.y)))"
                }
                return "\(modText)\(prefix) screen coordinate"
            }
        case .menuItemClick(let path):
            return "Click menu \(path.joined(separator: " ▸ "))"
        case .menuBarItemSelect(let title, let path):
            if path.isEmpty {
                return "Click menu bar item \"\(title)\""
            }
            return "Menu bar \"\(title)\" ▸ \(path.joined(separator: " ▸ "))"
        case .dockItemClick(let name, _):
            return "Click Dock item \"\(name)\""
        case .activateApp(let app, let windowTitle):
            if let wt = windowTitle, !wt.isEmpty {
                return "Activate \(app.name) (\"\(wt)\")"
            }
            return "Activate \(app.name)"
        case .insertDate(let format):
            return "Insert date (\(format.format(Date())))"
        case .manualWait(let seconds):
            return String(format: "Wait %.1fs", seconds)
        case .cyborgWait(let prompt, _):
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Pause until you press Return" : "Pause: \(trimmed)"
        case .executeAppleScript(let script):
            let firstLine = script.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? ""
            return firstLine.isEmpty ? "Run AppleScript" : "AppleScript: \(firstLine.prefix(36))"
        case .executeAppleShortcut(let name):
            return name.isEmpty ? "Run Apple Shortcut" : "Shortcut: \(name)"
        case .executeMacro:
            return "Run another macro"
        case .openURL(let urlString, let browserBundleID):
            let base = urlString.isEmpty ? "Open URL" : "Open \(urlString)"
            if let browserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
                !browserID.isEmpty
            {
                return "\(base) in \(browserID)"
            }
            return base
        }
    }

    /// Returns a copy with unbounded numeric parameters (such as `.manualWait`) clamped to safe limits
    /// and `AXElementTarget.valuePreview` scrubbed from `.systemClick` actions.
    public func sanitized() -> MacroActionKind {
        switch self {
        case .manualWait(let seconds):
            return .manualWait(seconds: MacroLimits.clampWaitSeconds(seconds))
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
            var sanitizedTarget = elementTarget
            sanitizedTarget?.valuePreview = nil
            return .systemClick(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: strategy,
                elementTarget: sanitizedTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize
            )
        default:
            return self
        }
    }

    /// Parses a `>`-delimited menu path string into trimmed, non-empty segments.
    public static func parseMenuPath(_ raw: String) -> [String] {
        raw.components(separatedBy: ">")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Formats a menu path array into a `>`-delimited string for inline editing.
    public static func formatMenuPath(_ path: [String]) -> String {
        path.joined(separator: " > ")
    }

    /// Returns a `.dockItemClick` targeting an installed app with synchronized `itemName` and `targetBundleID`.
    public static func dockItemSelectingApp(name: String, bundleID: String) -> MacroActionKind {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return .dockItemClick(
            itemName: name,
            targetBundleID: trimmedBundleID.isEmpty ? nil : trimmedBundleID
        )
    }

    /// Returns a `.dockItemClick` for a custom Dock item with `targetBundleID` cleared to `nil`.
    public static func dockItemCustom(name: String) -> MacroActionKind {
        .dockItemClick(itemName: name, targetBundleID: nil)
    }

    /// Switches a `.systemClick` strategy and populates missing default coordinates for the selected strategy.
    public func updatingClickStrategy(_ newStrategy: ClickTargetStrategy) -> MacroActionKind {
        guard
            case .systemClick(
                let button,
                let clickCount,
                let modifiers,
                _,
                let elementTarget,
                let windowRelative,
                let screenPoint,
                let originalWindowSize
            ) = self
        else {
            return self
        }

        let resolvedWindowRelative: RelativePoint? =
            newStrategy == .windowRelative
            ? (windowRelative ?? ClickCoordinateDefaults.windowRelative)
            : windowRelative
        let resolvedScreenPoint: CodablePoint? =
            newStrategy == .screenRelative
            ? (screenPoint ?? ClickCoordinateDefaults.screenPoint)
            : screenPoint

        return .systemClick(
            button: button,
            clickCount: clickCount,
            modifiers: modifiers,
            strategy: newStrategy,
            elementTarget: elementTarget,
            windowRelative: resolvedWindowRelative,
            screenPoint: resolvedScreenPoint,
            originalWindowSize: originalWindowSize
        )
    }
}

public struct MacroAction: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: MacroActionKind
    public var appScope: AppReference?
    public var waitBeforeSeconds: Double
    public var shouldAutoLaunchApp: Bool
    public var isEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case appScope
        case waitBeforeSeconds
        case shouldAutoLaunchApp
        case isEnabled
    }

    public init(
        id: UUID = UUID(),
        kind: MacroActionKind,
        appScope: AppReference? = nil,
        waitBeforeSeconds: Double = 0,
        shouldAutoLaunchApp: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.kind = kind.sanitized()
        self.appScope = appScope
        self.waitBeforeSeconds = MacroLimits.clampWaitSeconds(waitBeforeSeconds)
        self.shouldAutoLaunchApp = shouldAutoLaunchApp
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        let decodedKind = try container.decode(MacroActionKind.self, forKey: .kind)
        self.kind = decodedKind.sanitized()
        self.appScope = try container.decodeIfPresent(AppReference.self, forKey: .appScope)
        let rawWait = try container.decodeIfPresent(Double.self, forKey: .waitBeforeSeconds) ?? 0
        self.waitBeforeSeconds = MacroLimits.clampWaitSeconds(rawWait)
        self.shouldAutoLaunchApp = try container.decodeIfPresent(Bool.self, forKey: .shouldAutoLaunchApp) ?? false
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    public var summary: String { kind.summary }

    /// Returns a copy with `waitBeforeSeconds` clamped via `MacroLimits.clampWaitSeconds`.
    public func updatingWaitBeforeSeconds(_ seconds: Double) -> MacroAction {
        var copy = self
        copy.waitBeforeSeconds = MacroLimits.clampWaitSeconds(seconds)
        return copy
    }

    /// Returns a copy with `shouldAutoLaunchApp` updated (forced to `false` when `appScope` is `nil`).
    public func updatingAutoLaunchApp(_ enabled: Bool) -> MacroAction {
        var copy = self
        copy.shouldAutoLaunchApp = appScope != nil ? enabled : false
        return copy
    }

    /// Converts a `.typedText` action into a `.pasteText(.customText)` action.
    public func convertedTypedTextToPaste() -> MacroAction? {
        guard case .typedText(let text) = kind else { return nil }
        var copy = self
        copy.kind = .pasteText(text: text, strategy: .customText)
        return copy
    }

    /// Splits a `.typedText` action into individual `.systemKeystroke` actions for ASCII characters.
    public func convertedTypedTextToKeystrokes() -> [MacroAction]? {
        guard case .typedText(let text) = kind else { return nil }
        var result: [MacroAction] = []
        for ch in text {
            let s = String(ch)
            var matched: Keystroke?
            for key in KeyCode.allCases {
                if key.character(withShift: false) == s {
                    matched = Keystroke(key: key, modifiers: [])
                    break
                }
                if key.character(withShift: true) == s {
                    matched = Keystroke(key: key, modifiers: [.shift])
                    break
                }
            }
            guard let ks = matched else { return nil }
            result.append(
                MacroAction(
                    id: UUID(),
                    kind: .systemKeystroke(ks),
                    appScope: appScope,
                    waitBeforeSeconds: 0,
                    shouldAutoLaunchApp: shouldAutoLaunchApp,
                    isEnabled: isEnabled
                )
            )
        }
        return result.isEmpty ? nil : result
    }

    /// Converts an element-based `.systemClick` action to coordinate-based targeting.
    public func convertedClickToCoordinate(strategy: ClickTargetStrategy = .windowRelative) -> MacroAction? {
        guard
            case .systemClick(
                let button,
                let clickCount,
                let modifiers,
                let currentStrategy,
                let elementTarget,
                let windowRelative,
                let screenPoint,
                let originalWindowSize
            ) = kind
        else { return nil }

        let targetStrategy: ClickTargetStrategy
        if strategy == .windowRelative && windowRelative != nil {
            targetStrategy = .windowRelative
        } else if screenPoint != nil {
            targetStrategy = .screenRelative
        } else if windowRelative != nil {
            targetStrategy = .windowRelative
        } else {
            return nil
        }

        if currentStrategy == targetStrategy { return nil }
        var copy = self
        copy.kind = .systemClick(
            button: button,
            clickCount: clickCount,
            modifiers: modifiers,
            strategy: targetStrategy,
            elementTarget: elementTarget,
            windowRelative: windowRelative,
            screenPoint: screenPoint,
            originalWindowSize: originalWindowSize
        )
        return copy
    }
}
