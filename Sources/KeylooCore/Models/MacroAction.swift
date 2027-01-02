import CoreGraphics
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

public enum WindowBoundsDefaults {
    public static let minDimension: Double = 1.0
    public static let maxDimension: Double = 16_384.0
    public static let minCoordinate: Double = -32_768.0
    public static let maxCoordinate: Double = 32_768.0
    public static let customBounds = CodableRect(x: 100, y: 100, width: 1_000, height: 700)

    /// Clamps custom frame coordinates and ensures finite positive dimensions.
    public static func sanitize(_ rect: CodableRect) -> CodableRect {
        let safeX = rect.x.isFinite ? max(minCoordinate, min(rect.x, maxCoordinate)) : customBounds.x
        let safeY = rect.y.isFinite ? max(minCoordinate, min(rect.y, maxCoordinate)) : customBounds.y
        let safeWidth: Double
        if rect.width.isFinite, rect.width > 0 {
            safeWidth = max(minDimension, min(rect.width, maxDimension))
        } else {
            safeWidth = customBounds.width
        }
        let safeHeight: Double
        if rect.height.isFinite, rect.height > 0 {
            safeHeight = max(minDimension, min(rect.height, maxDimension))
        } else {
            safeHeight = customBounds.height
        }
        return CodableRect(x: safeX, y: safeY, width: safeWidth, height: safeHeight)
    }
}

public enum WindowLayoutPreset: String, Codable, CaseIterable, Hashable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case center
    case maximize
    case customBounds

    public var displayName: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .center: return "Center"
        case .maximize: return "Maximize"
        case .customBounds: return "Custom Bounds"
        }
    }

    /// Computes the target window frame in Accessibility (top-left origin) coordinates.
    public func targetFrame(
        in visibleFrame: CGRect,
        currentWindowFrame: CGRect? = nil,
        customBounds: CodableRect? = nil
    ) -> CGRect {
        let halfWidth = floor(visibleFrame.width / 2.0)
        let halfHeight = floor(visibleFrame.height / 2.0)
        switch self {
        case .leftHalf:
            return CGRect(
                x: visibleFrame.minX,
                y: visibleFrame.minY,
                width: max(1, halfWidth),
                height: max(1, visibleFrame.height)
            )
        case .rightHalf:
            return CGRect(
                x: visibleFrame.minX + halfWidth,
                y: visibleFrame.minY,
                width: max(1, visibleFrame.width - halfWidth),
                height: max(1, visibleFrame.height)
            )
        case .topHalf:
            return CGRect(
                x: visibleFrame.minX,
                y: visibleFrame.minY,
                width: max(1, visibleFrame.width),
                height: max(1, halfHeight)
            )
        case .bottomHalf:
            return CGRect(
                x: visibleFrame.minX,
                y: visibleFrame.minY + halfHeight,
                width: max(1, visibleFrame.width),
                height: max(1, visibleFrame.height - halfHeight)
            )
        case .center:
            let baseWidth: CGFloat
            let baseHeight: CGFloat
            if let current = currentWindowFrame,
                current.width.isFinite,
                current.height.isFinite,
                current.width > 0,
                current.height > 0
            {
                baseWidth = min(current.width, visibleFrame.width)
                baseHeight = min(current.height, visibleFrame.height)
            } else {
                baseWidth = round(visibleFrame.width * 0.7)
                baseHeight = round(visibleFrame.height * 0.7)
            }
            let width = max(1, baseWidth)
            let height = max(1, baseHeight)
            let x = visibleFrame.minX + floor((visibleFrame.width - width) / 2.0)
            let y = visibleFrame.minY + floor((visibleFrame.height - height) / 2.0)
            return CGRect(x: x, y: y, width: width, height: height)
        case .maximize:
            return CGRect(
                x: visibleFrame.minX,
                y: visibleFrame.minY,
                width: max(1, visibleFrame.width),
                height: max(1, visibleFrame.height)
            )
        case .customBounds:
            let sanitized = WindowBoundsDefaults.sanitize(customBounds ?? WindowBoundsDefaults.customBounds)
            return sanitized.cgRect
        }
    }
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
    case manageWindow(
        app: AppReference?,
        windowTitle: String?,
        preset: WindowLayoutPreset,
        customBounds: CodableRect?
    )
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
        case .manageWindow: return "Manage Window"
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
        case .manageWindow: return "macwindow.on.rectangle"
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
        case .manageWindow(let app, let windowTitle, let preset, let customBounds):
            let trimmedTitle = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetLabel: String
            if let app {
                if let title = trimmedTitle, !title.isEmpty {
                    targetLabel = "\(app.name) (\"\(title)\")"
                } else {
                    targetLabel = app.name
                }
            } else if let title = trimmedTitle, !title.isEmpty {
                targetLabel = "window \"\(title)\""
            } else {
                targetLabel = "front window"
            }
            if preset == .customBounds {
                let bounds = WindowBoundsDefaults.sanitize(customBounds ?? WindowBoundsDefaults.customBounds)
                let rectSummary = "(\(Int(bounds.x)), \(Int(bounds.y)), \(Int(bounds.width))×\(Int(bounds.height)))"
                return "Move/resize \(targetLabel) to \(rectSummary)"
            }
            return "\(preset.displayName): \(targetLabel)"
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
        case .manageWindow(let app, let windowTitle, let preset, let customBounds):
            let normalizedTitle = Self.normalizedOptionalWindowTitle(windowTitle)
            let sanitizedBounds: CodableRect?
            if preset == .customBounds {
                sanitizedBounds = WindowBoundsDefaults.sanitize(customBounds ?? WindowBoundsDefaults.customBounds)
            } else {
                sanitizedBounds = customBounds.map(WindowBoundsDefaults.sanitize)
            }
            return .manageWindow(
                app: app,
                windowTitle: normalizedTitle,
                preset: preset,
                customBounds: sanitizedBounds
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

    /// Normalizes an optional window title filter, returning `nil` for empty or whitespace-only values.
    public static func normalizedOptionalWindowTitle(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return raw
    }

    /// Returns a copy of an `.activateApp` action with its optional `windowTitle` updated or cleared.
    public func updatingActivateAppWindowTitle(_ newTitle: String?) -> MacroActionKind {
        guard case .activateApp(let app, _) = self else {
            return self
        }
        return .activateApp(app: app, windowTitle: Self.normalizedOptionalWindowTitle(newTitle))
    }

    /// Returns a copy of a `.manageWindow` action with its preset updated,
    /// populating default bounds for `.customBounds`.
    public func updatingManageWindowPreset(_ newPreset: WindowLayoutPreset) -> MacroActionKind {
        guard case .manageWindow(let app, let windowTitle, _, let customBounds) = self else {
            return self
        }
        let resolvedBounds: CodableRect?
        if newPreset == .customBounds {
            resolvedBounds = WindowBoundsDefaults.sanitize(customBounds ?? WindowBoundsDefaults.customBounds)
        } else {
            resolvedBounds = customBounds
        }
        return .manageWindow(
            app: app,
            windowTitle: windowTitle,
            preset: newPreset,
            customBounds: resolvedBounds
        )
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

    /// Updates a `.dockItemClick` name, binding to a matching installed app's bundle ID if found,
    /// or clearing any stale `targetBundleID` when the edited name no longer matches.
    public func updatingDockItemName(
        _ newName: String,
        installedApps: [AppReference] = []
    ) -> MacroActionKind {
        guard case .dockItemClick(let currentName, let currentBundleID) = self else {
            return self
        }
        let trimmedNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNew.isEmpty,
            let matched = installedApps.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(trimmedNew) == .orderedSame
            })
        {
            return .dockItemSelectingApp(name: matched.name, bundleID: matched.bundleID)
        }
        let trimmedCurrent = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNew.caseInsensitiveCompare(trimmedCurrent) == .orderedSame {
            return .dockItemClick(itemName: newName, targetBundleID: currentBundleID)
        }
        return .dockItemCustom(name: newName)
    }

    /// Returns `true` when this `.systemClick` already stores valid target data for `strategy`.
    public func hasValidClickTarget(for strategy: ClickTargetStrategy) -> Bool {
        guard
            case .systemClick(
                _,
                _,
                _,
                _,
                let elementTarget,
                let windowRelative,
                let screenPoint,
                _
            ) = self
        else {
            return false
        }
        switch strategy {
        case .element:
            return elementTarget != nil
        case .windowRelative:
            guard let point = windowRelative else { return false }
            return point.x.isFinite && point.y.isFinite
        case .screenRelative:
            guard let point = screenPoint else { return false }
            return point.x.isFinite && point.y.isFinite
        }
    }

    /// Returns `true` when `strategy` can be selected in the inline click editor.
    /// `.element` requires an existing `elementTarget`; coordinate strategies initialize defaults if missing.
    public func canSelectClickStrategy(_ strategy: ClickTargetStrategy) -> Bool {
        guard case .systemClick(_, _, _, _, let elementTarget, _, _, _) = self else {
            return false
        }
        switch strategy {
        case .element:
            return elementTarget != nil
        case .windowRelative, .screenRelative:
            return true
        }
    }

    /// Click target strategies currently selectable for this action.
    public var availableClickStrategies: [ClickTargetStrategy] {
        guard case .systemClick = self else { return [] }
        return ClickTargetStrategy.allCases.filter { canSelectClickStrategy($0) }
    }

    /// Switches a `.systemClick` strategy and populates missing default coordinates for the selected strategy.
    /// Refuses to switch to `.element` when `elementTarget` is `nil`.
    public func updatingClickStrategy(_ newStrategy: ClickTargetStrategy) -> MacroActionKind {
        guard
            canSelectClickStrategy(newStrategy),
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

        let validWindowRelative: RelativePoint? = {
            guard let wp = windowRelative, wp.x.isFinite, wp.y.isFinite else { return nil }
            return wp
        }()
        let validScreenPoint: CodablePoint? = {
            guard let sp = screenPoint, sp.x.isFinite, sp.y.isFinite else { return nil }
            return sp
        }()

        let resolvedWindowRelative: RelativePoint? =
            newStrategy == .windowRelative
            ? (validWindowRelative ?? ClickCoordinateDefaults.windowRelative)
            : windowRelative
        let resolvedScreenPoint: CodablePoint? =
            newStrategy == .screenRelative
            ? (validScreenPoint ?? ClickCoordinateDefaults.screenPoint)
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

    /// Returns `true` when this `.systemClick` already stores valid target data for `strategy`.
    public func hasValidClickTarget(for strategy: ClickTargetStrategy) -> Bool {
        kind.hasValidClickTarget(for: strategy)
    }

    /// Returns `true` when `strategy` can be selected in the inline click editor.
    public func canSelectClickStrategy(_ strategy: ClickTargetStrategy) -> Bool {
        kind.canSelectClickStrategy(strategy)
    }

    /// Click target strategies currently selectable for this action.
    public var availableClickStrategies: [ClickTargetStrategy] { kind.availableClickStrategies }

    /// Returns `true` when this action can be converted to a `.pasteText` step.
    public var canConvertTypedTextToPaste: Bool {
        if case .typedText = kind { return true }
        return false
    }

    /// Returns `true` when this `.typedText` action is non-empty and every character maps to an ASCII keystroke.
    public var canConvertTypedTextToKeystrokes: Bool {
        guard case .typedText(let text) = kind, !text.isEmpty else { return false }
        return text.allSatisfy { Self.keystroke(for: $0) != nil }
    }

    /// Returns `true` when this `.systemClick` action is element-targeted and has saved coordinates to convert to.
    public var canConvertClickToCoordinate: Bool { convertedClickToCoordinate() != nil }

    private static func keystroke(for character: Character) -> Keystroke? {
        let s = String(character)
        for key in KeyCode.allCases {
            if key.character(withShift: false) == s {
                return Keystroke(key: key, modifiers: [])
            }
            if key.character(withShift: true) == s {
                return Keystroke(key: key, modifiers: [.shift])
            }
        }
        return nil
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
            guard let ks = Self.keystroke(for: ch) else { return nil }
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
            ) = kind,
            currentStrategy == .element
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
