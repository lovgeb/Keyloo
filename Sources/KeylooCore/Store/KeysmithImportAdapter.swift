import Foundation

public enum KeysmithImportError: LocalizedError, Equatable {
    case invalidJSON
    case unrecognizedFormat
    case emptyLibrary

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "This Keysmith file is damaged or not valid JSON. "
                + "Export a fresh library from Keysmith and try again."
        case .unrecognizedFormat:
            return "This file does not contain a recognized Keysmith macro library. "
                + "Export a fresh library from Keysmith and try again."
        case .emptyLibrary:
            return "This Keysmith file does not contain any macros to import. "
                + "Export a library with at least one macro and try again."
        }
    }
}

public struct KeysmithImportResult: Equatable, Sendable {
    public var bundle: MacroExportBundle
    public var unsupportedActionWarnings: [MacroImportUnsupportedActionWarning]

    public init(
        bundle: MacroExportBundle,
        unsupportedActionWarnings: [MacroImportUnsupportedActionWarning] = []
    ) {
        self.bundle = bundle
        self.unsupportedActionWarnings = unsupportedActionWarnings
    }
}

/// Clean-room, zero-dependency `.keysmith` JSON bundle decoder built strictly on Swift `Foundation`.
public enum KeysmithImportAdapter {
    public static func decode(data: Data) throws -> KeysmithImportResult {
        if data.count > MacroLimits.maxBundleFileSizeBytes {
            throw MacroStoreError.bundleTooLarge(
                sizeBytes: data.count,
                maxBytes: MacroLimits.maxBundleFileSizeBytes
            )
        }

        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw KeysmithImportError.invalidJSON
        }

        let rawMacros: [[String: Any]]
        if let rootDict = jsonObject as? [String: Any] {
            if let macrosArray = rootDict["macros"] as? [[String: Any]] {
                rawMacros = macrosArray
            } else if let shortcutsArray = rootDict["shortcuts"] as? [[String: Any]] {
                rawMacros = shortcutsArray
            } else if rootDict["actions"] != nil || rootDict["name"] != nil || rootDict["title"] != nil {
                rawMacros = [rootDict]
            } else {
                throw KeysmithImportError.unrecognizedFormat
            }
        } else if let rootArray = jsonObject as? [[String: Any]] {
            rawMacros = rootArray
        } else {
            throw KeysmithImportError.unrecognizedFormat
        }

        guard !rawMacros.isEmpty else {
            throw KeysmithImportError.emptyLibrary
        }

        if rawMacros.count > MacroLimits.maxMacrosPerBundle {
            throw MacroStoreError.tooManyMacrosInBundle(
                count: rawMacros.count,
                maxCount: MacroLimits.maxMacrosPerBundle
            )
        }

        var decodedMacros: [Macro] = []
        decodedMacros.reserveCapacity(rawMacros.count)
        var warnings: [MacroImportUnsupportedActionWarning] = []

        for (index, rawMacro) in rawMacros.enumerated() {
            let (macro, macroWarnings) = decodeMacro(rawMacro, fallbackIndex: index)
            decodedMacros.append(macro)
            warnings.append(contentsOf: macroWarnings)
        }

        let bundle = MacroExportBundle(
            schemaVersion: MacroExportBundle.currentSchemaVersion,
            exportedAt: Date(),
            macros: decodedMacros
        )
        return KeysmithImportResult(
            bundle: bundle,
            unsupportedActionWarnings: warnings
        )
    }

    // MARK: - Macro Decoding

    private static func decodeMacro(
        _ dict: [String: Any],
        fallbackIndex: Int
    ) -> (Macro, [MacroImportUnsupportedActionWarning]) {
        let id = uuidValue(from: dict, keys: ["id", "uuid", "identifier"]) ?? UUID()
        let rawName = stringValue(from: dict, keys: ["name", "title"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedName = rawName.flatMap { $0.isEmpty ? nil : $0 }
        let name = normalizedName ?? "Imported Keysmith Macro \(fallbackIndex + 1)"

        let repeatCount = MacroLimits.clampRepeatCount(
            intValue(from: dict, keys: ["repeatCount", "repeat"]) ?? 1
        )
        let startingAppBundleID = stringValue(
            from: dict,
            keys: ["startingAppBundleID", "startingAppBundleIdentifier", "appBundleID"]
        )
        let shouldResize =
            boolValue(
                from: dict,
                keys: ["shouldResizeWindowsBeforeActions", "resizeWindowsBeforeActions"]
            ) ?? false
        let shouldConvertClicks =
            boolValue(
                from: dict,
                keys: ["shouldConvertAllClicksToCoordinate", "convertAllClicksToCoordinate"]
            ) ?? false

        let shortcutDict = dictValue(from: dict, keys: ["keyboardShortcut", "hotkey", "shortcut"])
        let keyboardShortcut = shortcutDict.flatMap(decodeKeystroke)

        let scope: ShortcutScope
        if let scopeDict = dictValue(from: dict, keys: ["keyboardShortcutScope", "scope", "hotkeyScope"]) {
            scope = decodeScope(from: scopeDict)
        } else if let scopeString = stringValue(from: dict, keys: ["keyboardShortcutScope", "scope", "hotkeyScope"]) {
            scope = decodeScopeString(scopeString)
        } else {
            scope = .global
        }

        var actions: [MacroAction] = []
        var warnings: [MacroImportUnsupportedActionWarning] = []

        if let rawActions = dict["actions"] as? [[String: Any]] {
            actions.reserveCapacity(rawActions.count)
            for (actionIndex, rawAction) in rawActions.enumerated() {
                switch decodeAction(
                    rawAction,
                    sourceMacroIndex: fallbackIndex,
                    macroName: name,
                    stepIndex: actionIndex + 1
                ) {
                case .supported(let action):
                    actions.append(action)
                case .unsupported(let warning):
                    warnings.append(warning)
                }
            }
        }

        let macro = Macro(
            id: id,
            name: name,
            actions: actions,
            repeatCount: repeatCount,
            startingAppBundleID: startingAppBundleID,
            keyboardShortcut: keyboardShortcut,
            keyboardShortcutScope: scope,
            shouldResizeWindowsBeforeActions: shouldResize,
            shouldConvertAllClicksToCoordinate: shouldConvertClicks,
            allowURLTrigger: false,
            runLogs: []
        )

        return (macro, warnings)
    }

    // MARK: - Action Decoding

    private enum DecodedActionOutcome {
        case supported(MacroAction)
        case unsupported(MacroImportUnsupportedActionWarning)
    }

    private static func decodeAction(
        _ dict: [String: Any],
        sourceMacroIndex: Int,
        macroName: String,
        stepIndex: Int
    ) -> DecodedActionOutcome {
        let rawType =
            stringValue(from: dict, keys: ["type", "kind", "actionType"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedType = normalizeIdentifier(rawType)

        let actionID = uuidValue(from: dict, keys: ["id", "uuid"]) ?? UUID()
        let waitBefore = MacroLimits.clampWaitSeconds(
            doubleValue(from: dict, keys: ["waitBeforeSeconds", "delayBefore", "delay"]) ?? 0
        )
        let shouldAutoLaunch =
            boolValue(
                from: dict,
                keys: ["shouldAutoLaunchApp", "autoLaunchApp", "launchAppIfNeeded"]
            ) ?? false
        let appScope = decodeAppReference(
            from: dictValue(from: dict, keys: ["appScope", "app", "application"])
        )

        let payload = dictValue(from: dict, keys: ["parameters", "payload", "data", "config"]) ?? dict

        let decodedKind: MacroActionKind?
        switch normalizedType {
        case "systemkeystroke", "keystroke", "presskey", "hotkey":
            if let keystroke = decodeKeystroke(payload) ?? decodeKeystroke(dict) {
                decodedKind = .systemKeystroke(keystroke)
            } else {
                decodedKind = nil
            }

        case "typedtext", "typetext", "inserttext", "text":
            let text =
                stringValue(from: payload, keys: ["text", "value", "string"])
                ?? stringValue(from: dict, keys: ["text", "value", "string"])
                ?? ""
            decodedKind = .typedText(text: text)

        case "pastetext", "paste", "pasteclipboard":
            let strategyRaw = normalizeIdentifier(
                stringValue(from: payload, keys: ["strategy", "mode", "source"])
                    ?? stringValue(from: dict, keys: ["strategy", "mode", "source"])
                    ?? ""
            )
            let isClipboard =
                normalizedType == "pasteclipboard"
                || strategyRaw == "currentclipboard"
                || strategyRaw == "clipboard"
            if isClipboard {
                decodedKind = .pasteText(text: "", strategy: .currentClipboard)
            } else {
                let text =
                    stringValue(from: payload, keys: ["text", "value", "string"])
                    ?? stringValue(from: dict, keys: ["text", "value", "string"])
                    ?? ""
                decodedKind = .pasteText(text: text, strategy: .customText)
            }

        case "systemclick", "click", "mouseclick":
            decodedKind = decodeClickAction(payload: payload, fallback: dict)

        case "menuitemclick", "clickmenuitem", "menuitem":
            let path =
                stringArrayValue(from: payload, keys: ["menuPath", "path", "items"])
                ?? stringArrayValue(from: dict, keys: ["menuPath", "path", "items"])
                ?? []
            decodedKind = path.isEmpty ? nil : .menuItemClick(menuPath: path)

        case "menubaritemselect", "menubaritem", "statusbarclick":
            let title =
                stringValue(from: payload, keys: ["itemTitle", "title", "name"])
                ?? stringValue(from: dict, keys: ["itemTitle", "title", "name"])
                ?? ""
            let path =
                stringArrayValue(from: payload, keys: ["menuPath", "path"])
                ?? stringArrayValue(from: dict, keys: ["menuPath", "path"])
                ?? []
            decodedKind = title.isEmpty ? nil : .menuBarItemSelect(itemTitle: title, menuPath: path)

        case "dockitemclick", "clickdockitem", "dockitem":
            let itemName =
                stringValue(from: payload, keys: ["itemName", "name", "title"])
                ?? stringValue(from: dict, keys: ["itemName", "name", "title"])
                ?? ""
            let targetBundleID =
                stringValue(from: payload, keys: ["targetBundleID", "bundleID", "bundleIdentifier"])
                ?? stringValue(from: dict, keys: ["targetBundleID", "bundleID", "bundleIdentifier"])
            decodedKind = itemName.isEmpty ? nil : .dockItemClick(itemName: itemName, targetBundleID: targetBundleID)

        case "activateapp", "switchtoapp", "launchapp", "openapp":
            let appRef =
                decodeAppReference(from: dictValue(from: payload, keys: ["app", "application"]))
                ?? decodeAppReference(from: payload)
                ?? appScope
            let windowTitle =
                stringValue(from: payload, keys: ["windowTitle", "window"])
                ?? stringValue(from: dict, keys: ["windowTitle", "window"])
            if let appRef {
                decodedKind = .activateApp(app: appRef, windowTitle: windowTitle)
            } else {
                decodedKind = nil
            }

        case "insertdate", "date", "currentdate":
            let spec = decodeDateFormat(from: payload, fallback: dict)
            decodedKind = .insertDate(format: spec)

        case "manualwait", "wait", "pause", "delay", "sleep":
            let seconds =
                doubleValue(from: payload, keys: ["seconds", "duration", "interval"])
                ?? doubleValue(from: dict, keys: ["seconds", "duration", "interval"])
                ?? 0.5
            decodedKind = .manualWait(seconds: MacroLimits.clampWaitSeconds(seconds))

        case "cyborgwait", "pauseforuser", "waitforuser":
            let prompt =
                stringValue(from: payload, keys: ["prompt", "message", "text"])
                ?? stringValue(from: dict, keys: ["prompt", "message", "text"])
                ?? ""
            let continueOnEnter =
                boolValue(from: payload, keys: ["continueOnEnter", "resumeOnEnter"])
                ?? boolValue(from: dict, keys: ["continueOnEnter", "resumeOnEnter"])
                ?? true
            decodedKind = .cyborgWait(prompt: prompt, continueOnEnter: continueOnEnter)

        case "executeapplescript", "applescript", "runapplescript":
            let script =
                stringValue(from: payload, keys: ["script", "source", "code"])
                ?? stringValue(from: dict, keys: ["script", "source", "code"])
                ?? ""
            decodedKind = .executeAppleScript(script: script)

        case "executeappleshortcut", "appleshortcut", "runshortcut", "shortcut":
            let shortcutName =
                stringValue(from: payload, keys: ["shortcutName", "name", "title"])
                ?? stringValue(from: dict, keys: ["shortcutName", "name", "title"])
                ?? ""
            decodedKind = .executeAppleShortcut(shortcutName: shortcutName)

        case "executemacro", "runmacro":
            if let targetID = uuidValue(from: payload, keys: ["macroID", "targetMacroID", "id"])
                ?? uuidValue(from: dict, keys: ["macroID", "targetMacroID"])
            {
                decodedKind = .executeMacro(macroID: targetID)
            } else {
                decodedKind = nil
            }

        case "openurl", "openwebsite", "url":
            let urlString =
                stringValue(from: payload, keys: ["urlString", "url", "href"])
                ?? stringValue(from: dict, keys: ["urlString", "url", "href"])
                ?? ""
            let browserID =
                stringValue(from: payload, keys: ["browserBundleID", "browser", "browserBundleIdentifier"])
                ?? stringValue(from: dict, keys: ["browserBundleID", "browser", "browserBundleIdentifier"])
            decodedKind = .openURL(urlString: urlString, browserBundleID: browserID)

        default:
            let displayType = rawType.isEmpty ? "unknown" : rawType
            return .unsupported(
                MacroImportUnsupportedActionWarning(
                    sourceMacroIndex: sourceMacroIndex,
                    macroName: macroName,
                    actionType: displayType,
                    detail:
                        "Step \(stepIndex) uses Keysmith action \"\(displayType)\", "
                        + "which is not supported in Keyloo and was skipped."
                )
            )
        }

        guard let kind = decodedKind else {
            let displayType = rawType.isEmpty ? "unknown" : rawType
            return .unsupported(
                MacroImportUnsupportedActionWarning(
                    sourceMacroIndex: sourceMacroIndex,
                    macroName: macroName,
                    actionType: displayType,
                    detail:
                        "Step \(stepIndex) (\"\(displayType)\") could not be mapped "
                        + "to a valid Keyloo action and was skipped."
                )
            )
        }

        let action = MacroAction(
            id: actionID,
            kind: kind,
            appScope: appScope,
            waitBeforeSeconds: waitBefore,
            shouldAutoLaunchApp: shouldAutoLaunch
        )
        return .supported(action)
    }

    private static func decodeClickAction(
        payload: [String: Any],
        fallback: [String: Any]
    ) -> MacroActionKind {
        let rawButton = normalizeIdentifier(
            stringValue(from: payload, keys: ["button", "mouseButton"])
                ?? stringValue(from: fallback, keys: ["button", "mouseButton"])
                ?? "left"
        )
        let button: MouseButtonType
        switch rawButton {
        case "right", "secondary":
            button = .right
        case "other", "middle", "center":
            button = .other
        default:
            button = .left
        }

        let clickCount = max(
            1,
            min(
                intValue(from: payload, keys: ["clickCount", "clicks"])
                    ?? intValue(from: fallback, keys: ["clickCount", "clicks"])
                    ?? 1,
                3
            )
        )
        let modifiers = decodeModifiers(
            from: payload["modifiers"] ?? payload["modifierFlags"] ?? fallback["modifiers"] ?? fallback["modifierFlags"]
        )

        let elementTarget = decodeElementTarget(
            from: dictValue(from: payload, keys: ["elementTarget", "element", "target"])
                ?? dictValue(from: fallback, keys: ["elementTarget", "element", "target"])
        )
        let windowRelative = decodeRelativePoint(
            from: dictValue(from: payload, keys: ["windowRelative", "relativePoint", "windowPoint"])
                ?? dictValue(from: fallback, keys: ["windowRelative", "relativePoint", "windowPoint"])
        )
        let screenPoint = decodePoint(
            from: dictValue(from: payload, keys: ["screenPoint", "point", "location"])
                ?? dictValue(from: fallback, keys: ["screenPoint", "point", "location"])
        )
        let windowSize = decodeSize(
            from: dictValue(from: payload, keys: ["originalWindowSize", "windowSize"])
                ?? dictValue(from: fallback, keys: ["originalWindowSize", "windowSize"])
        )

        let rawStrategy = normalizeIdentifier(
            stringValue(from: payload, keys: ["strategy", "targetStrategy"])
                ?? stringValue(from: fallback, keys: ["strategy", "targetStrategy"])
                ?? ""
        )
        let strategy: ClickTargetStrategy
        switch rawStrategy {
        case "windowrelative", "window":
            strategy = .windowRelative
        case "screenrelative", "screen", "coordinate":
            strategy = .screenRelative
        case "element", "accessibility":
            strategy = .element
        default:
            if elementTarget != nil {
                strategy = .element
            } else if windowRelative != nil {
                strategy = .windowRelative
            } else {
                strategy = .screenRelative
            }
        }

        return .systemClick(
            button: button,
            clickCount: clickCount,
            modifiers: modifiers,
            strategy: strategy,
            elementTarget: elementTarget,
            windowRelative: windowRelative,
            screenPoint: screenPoint,
            originalWindowSize: windowSize
        )
    }

    // MARK: - Keystroke, Scope, and Value Decoders

    private static func decodeKeystroke(_ dict: [String: Any]) -> Keystroke? {
        let keyCode: KeyCode?
        if let rawNum = intValue(from: dict, keys: ["keyCode", "virtualKeyCode"]),
            rawNum >= 0, rawNum <= Int(UInt16.max)
        {
            keyCode = KeyCode(keyCode: UInt16(rawNum))
        } else if let rawName = stringValue(from: dict, keys: ["key", "keyName", "character"]) {
            keyCode = parseKeyCode(from: rawName)
        } else {
            keyCode = nil
        }

        guard let key = keyCode else { return nil }
        let modifiers = decodeModifiers(from: dict["modifiers"] ?? dict["modifierFlags"])
        return Keystroke(key: key, modifiers: modifiers)
    }

    private static func parseKeyCode(from raw: String) -> KeyCode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = KeyCode(rawValue: trimmed) {
            return exact
        }
        let lower = trimmed.lowercased()
        if let exactLower = KeyCode(rawValue: lower) {
            return exactLower
        }
        switch lower {
        case "0": return .zero
        case "1": return .one
        case "2": return .two
        case "3": return .three
        case "4": return .four
        case "5": return .five
        case "6": return .six
        case "7": return .seven
        case "8": return .eight
        case "9": return .nine
        case "-": return .minus
        case "=": return .equal
        case "[": return .leftBracket
        case "]": return .rightBracket
        case "\\": return .backslash
        case ";": return .semicolon
        case "'": return .quote
        case ",": return .comma
        case ".": return .period
        case "/": return .slash
        case "`": return .grave
        case "enter", "return", "↩": return .return
        case "tab", "⇥": return .tab
        case "space", " ": return .space
        case "backspace", "delete", "⌫": return .delete
        case "forwarddelete", "fwddelete", "⌦": return .forwardDelete
        case "esc", "escape", "⎋": return .escape
        case "left", "leftarrow", "←": return .leftArrow
        case "right", "rightarrow", "→": return .rightArrow
        case "up", "uparrow", "↑": return .upArrow
        case "down", "downarrow", "↓": return .downArrow
        case "pageup", "pgup": return .pageUp
        case "pagedown", "pgdn": return .pageDown
        default:
            return nil
        }
    }

    private static func decodeModifiers(from raw: Any?) -> ModifierFlags {
        if let array = raw as? [String] {
            var flags: ModifierFlags = []
            for token in array {
                switch normalizeIdentifier(token) {
                case "command", "cmd", "meta", "super", "⌘":
                    flags.insert(.command)
                case "option", "opt", "alt", "alternate", "⌥":
                    flags.insert(.option)
                case "control", "ctrl", "ctl", "⌃":
                    flags.insert(.control)
                case "shift", "shft", "⇧":
                    flags.insert(.shift)
                case "function", "fn":
                    flags.insert(.function)
                default:
                    break
                }
            }
            return flags
        }

        if let dict = raw as? [String: Any] {
            var flags: ModifierFlags = []
            if boolValue(from: dict, keys: ["command", "cmd"]) == true { flags.insert(.command) }
            if boolValue(from: dict, keys: ["option", "opt", "alt"]) == true { flags.insert(.option) }
            if boolValue(from: dict, keys: ["control", "ctrl"]) == true { flags.insert(.control) }
            if boolValue(from: dict, keys: ["shift"]) == true { flags.insert(.shift) }
            if boolValue(from: dict, keys: ["function", "fn"]) == true { flags.insert(.function) }
            return flags
        }

        if let mask = intValue(from: raw) {
            if mask > 0 && mask <= 0x1F {
                return ModifierFlags(rawValue: mask)
            }
            var flags: ModifierFlags = []
            // Support macOS NSEvent.ModifierFlags / CGEventFlags masks
            if (mask & (1 << 17)) != 0 || (mask & 512) != 0 { flags.insert(.shift) }
            if (mask & (1 << 18)) != 0 || (mask & 4096) != 0 { flags.insert(.control) }
            if (mask & (1 << 19)) != 0 || (mask & 2048) != 0 { flags.insert(.option) }
            if (mask & (1 << 20)) != 0 || (mask & 256) != 0 { flags.insert(.command) }
            if (mask & (1 << 23)) != 0 { flags.insert(.function) }
            return flags
        }

        return []
    }

    private static func decodeScope(from dict: [String: Any]) -> ShortcutScope {
        let rawType = normalizeIdentifier(
            stringValue(from: dict, keys: ["type", "kind", "scopeType"]) ?? ""
        )
        if rawType == "global" || rawType == "everywhere" {
            return .global
        }
        if rawType == "website" || rawType == "web" || rawType == "url"
            || dict["host"] != nil || dict["domain"] != nil || dict["url"] != nil
        {
            if let host = stringValue(from: dict, keys: ["host", "domain", "url"]) {
                let normalized = ShortcutScope.normalizeHost(host)
                if !normalized.isEmpty {
                    return .website(host: normalized)
                }
            }
        }
        if let bundleID = stringValue(from: dict, keys: ["bundleID", "bundleIdentifier", "appBundleID"]),
            !bundleID.isEmpty
        {
            let appName = stringValue(from: dict, keys: ["appName", "name"]) ?? bundleID
            return .app(bundleID: bundleID, appName: appName)
        }
        return .global
    }

    private static func decodeScopeString(_ raw: String) -> ShortcutScope {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = normalizeIdentifier(trimmed)
        if normalized.isEmpty || normalized == "global" || normalized == "everywhere" {
            return .global
        }
        if trimmed.contains("://") || trimmed.hasPrefix("www.") {
            let host = ShortcutScope.normalizeHost(trimmed)
            return host.isEmpty ? .global : .website(host: host)
        }
        return .global
    }

    private static func decodeAppReference(from dict: [String: Any]?) -> AppReference? {
        guard let dict,
            let bundleID = stringValue(from: dict, keys: ["bundleID", "bundleIdentifier", "appBundleID"]),
            !bundleID.isEmpty
        else {
            return nil
        }
        let name = stringValue(from: dict, keys: ["name", "appName", "title"]) ?? bundleID
        return AppReference(bundleID: bundleID, name: name)
    }

    private static func decodeElementTarget(from dict: [String: Any]?) -> AXElementTarget? {
        guard let dict else { return nil }
        let role = stringValue(from: dict, keys: ["role", "axRole"]) ?? "AXUIElement"
        return AXElementTarget(
            role: role,
            subrole: stringValue(from: dict, keys: ["subrole", "axSubrole"]),
            title: stringValue(from: dict, keys: ["title", "label"]),
            elementDescription: stringValue(from: dict, keys: ["elementDescription", "description"]),
            identifier: stringValue(from: dict, keys: ["identifier", "id"]),
            valuePreview: nil,
            ancestorRoles: stringArrayValue(from: dict, keys: ["ancestorRoles"]) ?? [],
            indexInParent: intValue(from: dict, keys: ["indexInParent", "index"]),
            windowTitle: stringValue(from: dict, keys: ["windowTitle"]),
            neighborTitles: stringArrayValue(from: dict, keys: ["neighborTitles"]) ?? []
        )
    }

    private static func decodeRelativePoint(from dict: [String: Any]?) -> RelativePoint? {
        guard let dict,
            let x = doubleValue(from: dict, keys: ["x"]),
            let y = doubleValue(from: dict, keys: ["y"])
        else {
            return nil
        }
        let cornerRaw = normalizeIdentifier(stringValue(from: dict, keys: ["baseCorner", "corner"]) ?? "topleft")
        let corner: RelativeCorner
        switch cornerRaw {
        case "topright": corner = .topRight
        case "bottomleft": corner = .bottomLeft
        case "bottomright": corner = .bottomRight
        default: corner = .topLeft
        }
        return RelativePoint(x: x, y: y, baseCorner: corner)
    }

    private static func decodePoint(from dict: [String: Any]?) -> CodablePoint? {
        guard let dict,
            let x = doubleValue(from: dict, keys: ["x"]),
            let y = doubleValue(from: dict, keys: ["y"])
        else {
            return nil
        }
        return CodablePoint(x: x, y: y)
    }

    private static func decodeSize(from dict: [String: Any]?) -> CodableSize? {
        guard let dict,
            let width = doubleValue(from: dict, keys: ["width", "w"]),
            let height = doubleValue(from: dict, keys: ["height", "h"])
        else {
            return nil
        }
        return CodableSize(width: width, height: height)
    }

    private static func decodeDateFormat(
        from payload: [String: Any],
        fallback: [String: Any]
    ) -> DateFormatSpec {
        let rawPreset = normalizeIdentifier(
            stringValue(from: payload, keys: ["preset", "format", "style"])
                ?? stringValue(from: fallback, keys: ["preset", "format", "style"])
                ?? ""
        )
        switch rawPreset {
        case "us", "usdate", "mmddyyyy":
            return .usDate
        case "long", "longdate":
            return .longDate
        case "timestamp", "datetime", "yyyymmddhhmm":
            return .timestamp
        default:
            return .isoDate
        }
    }

    // MARK: - Primitive Extraction Helpers

    private static func normalizeIdentifier(_ value: String) -> String {
        value
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func stringValue(from dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                return value
            }
        }
        return nil
    }

    private static func stringArrayValue(from dict: [String: Any], keys: [String]) -> [String]? {
        for key in keys {
            if let value = dict[key] as? [String] {
                return value
            }
        }
        return nil
    }

    private static func dictValue(from dict: [String: Any], keys: [String]) -> [String: Any]? {
        for key in keys {
            if let value = dict[key] as? [String: Any] {
                return value
            }
        }
        return nil
    }

    private static func uuidValue(from dict: [String: Any], keys: [String]) -> UUID? {
        guard let str = stringValue(from: dict, keys: keys) else { return nil }
        return UUID(uuidString: str.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func intValue(from dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let value = intValue(from: dict[key]) {
                return value
            }
        }
        return nil
    }

    private static func intValue(from raw: Any?) -> Int? {
        if let intVal = raw as? Int {
            return intVal
        }
        if let number = raw as? NSNumber {
            // Avoid treating JSON booleans as integers
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            return number.intValue
        }
        return nil
    }

    private static func doubleValue(from dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let doubleVal = dict[key] as? Double {
                return doubleVal
            }
            if let intVal = dict[key] as? Int {
                return Double(intVal)
            }
            if let number = dict[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                return number.doubleValue
            }
        }
        return nil
    }

    private static func boolValue(from dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let boolVal = dict[key] as? Bool {
                return boolVal
            }
        }
        return nil
    }
}
