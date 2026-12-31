import CoreGraphics
import Foundation

public struct ReducerOptions: Equatable, Sendable {
    /// Bundle ID of Keyloo itself; clicks/keys targeting Keyloo are dropped.
    public var ignoreBundleID: String?
    /// Max interval between consecutive clicks at similar position to collapse into multi-click.
    public var multiClickInterval: TimeInterval
    /// Max distance in points between consecutive clicks to collapse into multi-click.
    public var multiClickRadius: Double
    /// When non-nil, inserts a `manualWait` action for pauses exceeding this duration (seconds).
    public var insertWaitThresholdSeconds: TimeInterval?

    public init(
        ignoreBundleID: String? = "app.keyloo.Keyloo",
        multiClickInterval: TimeInterval = 0.45,
        multiClickRadius: Double = 6.0,
        insertWaitThresholdSeconds: TimeInterval? = nil
    ) {
        self.ignoreBundleID = ignoreBundleID
        self.multiClickInterval = multiClickInterval
        self.multiClickRadius = multiClickRadius
        self.insertWaitThresholdSeconds = insertWaitThresholdSeconds
    }
}

public struct IncrementalEventReducer: Sendable {
    private struct ClickMeta: Sendable {
        var timestamp: TimeInterval
        var button: MouseButtonType
        var point: CodablePoint
        var appBundleID: String?
    }

    public let options: ReducerOptions

    private var actions: [MacroAction] = []
    private var activeTextBuffer = ""
    private var activeTextApp: AppReference?
    private var lastEventTimestamp: TimeInterval?
    private var lastClickMeta: ClickMeta?
    private var lastActivatedBundleID: String?

    public init(options: ReducerOptions = ReducerOptions()) {
        self.options = options
    }

    /// Number of reduced actions currently captured, counting any non-empty
    /// unflushed text buffer as one pending step.
    public var liveActionCount: Int {
        actions.count + (activeTextBuffer.isEmpty ? 0 : 1)
    }

    public mutating func append(_ event: RecordedRawEvent) {
        if let ignore = options.ignoreBundleID,
           let bundleID = event.app?.bundleID,
           bundleID.caseInsensitiveCompare(ignore) == .orderedSame {
            return
        }

        switch event.payload {
        case .appActivated(let app, let windowTitle):
            if lastActivatedBundleID?.caseInsensitiveCompare(app.bundleID) == .orderedSame {
                return
            }
            flushTextBuffer()
            lastActivatedBundleID = app.bundleID
            lastClickMeta = nil
            actions.append(
                MacroAction(
                    kind: .activateApp(app: app, windowTitle: windowTitle),
                    appScope: app
                )
            )
            lastEventTimestamp = event.timestamp

        case .keyDown(let keystroke, let characters, _):
            maybeInsertWait(at: event.timestamp, app: event.app)
            lastClickMeta = nil

            // Detect Cmd+V paste (never persist captured clipboard contents)
            if keystroke.key == .v && keystroke.modifiers.hotkeyComparable == [.command] {
                flushTextBuffer()
                actions.append(
                    MacroAction(
                        kind: .pasteText(text: "", strategy: .currentClipboard),
                        appScope: event.app
                    )
                )
                lastEventTimestamp = event.timestamp
                return
            }

            // Apply Backspace directly to active typed text buffer
            if keystroke.key == .delete && keystroke.modifiers.hotkeyComparable.isEmpty && !activeTextBuffer.isEmpty {
                activeTextBuffer.removeLast()
                if activeTextBuffer.isEmpty {
                    activeTextApp = nil
                }
                lastEventTimestamp = event.timestamp
                return
            }

            let mods = keystroke.modifiers.hotkeyComparable
            let isPlainPrintable = !mods.contains(.command)
                && !mods.contains(.control)
                && !mods.contains(.option)

            if isPlainPrintable,
               let char = EventReducer.printableText(for: keystroke, fallbackCharacters: characters) {
                if let existingApp = activeTextApp,
                   let currentApp = event.app,
                   existingApp.bundleID != currentApp.bundleID {
                    flushTextBuffer()
                }
                activeTextApp = activeTextApp ?? event.app
                activeTextBuffer.append(char)
                lastEventTimestamp = event.timestamp
            } else {
                flushTextBuffer()
                actions.append(
                    MacroAction(
                        kind: .systemKeystroke(keystroke),
                        appScope: event.app
                    )
                )
                lastEventTimestamp = event.timestamp
            }

        case .mouseClick(
            let button,
            let modifiers,
            let screenPoint,
            let windowFrame,
            let elementTarget,
            let menuPath,
            let menuBarItemTitle,
            let dockItemName,
            let dockTargetBundleID
        ):
            maybeInsertWait(at: event.timestamp, app: event.app)
            flushTextBuffer()

            let kind = EventReducer.classifyClick(
                button: button,
                modifiers: modifiers,
                screenPoint: screenPoint,
                windowFrame: windowFrame,
                elementTarget: elementTarget,
                menuPath: menuPath,
                menuBarItemTitle: menuBarItemTitle,
                dockItemName: dockItemName,
                dockTargetBundleID: dockTargetBundleID
            )

            guard case .systemClick = kind else {
                lastClickMeta = nil
                actions.append(MacroAction(kind: kind, appScope: event.app))
                lastEventTimestamp = event.timestamp
                return
            }

            // Collapse rapid multi-clicks at the same location
            if let prev = lastClickMeta,
               let lastAction = actions.last,
               case .systemClick(
                   let prevButton,
                   let prevCount,
                   let prevMods,
                   let prevStrategy,
                   let prevTarget,
                   let prevWinRel,
                   let prevScreen,
                   let prevWinSize
               ) = lastAction.kind,
               prevButton == button,
               prevMods == modifiers,
               prev.appBundleID == event.app?.bundleID,
               prevCount < 3,
               event.timestamp - prev.timestamp <= options.multiClickInterval,
               hypot(screenPoint.x - prev.point.x, screenPoint.y - prev.point.y) <= options.multiClickRadius {
                var updated = lastAction
                updated.kind = .systemClick(
                    button: prevButton,
                    clickCount: prevCount + 1,
                    modifiers: prevMods,
                    strategy: prevStrategy,
                    elementTarget: prevTarget ?? elementTarget,
                    windowRelative: prevWinRel,
                    screenPoint: prevScreen,
                    originalWindowSize: prevWinSize
                )
                actions[actions.count - 1] = updated
                lastClickMeta = ClickMeta(
                    timestamp: event.timestamp,
                    button: button,
                    point: screenPoint,
                    appBundleID: event.app?.bundleID
                )
                lastEventTimestamp = event.timestamp
                return
            }

            actions.append(MacroAction(kind: kind, appScope: event.app))
            lastClickMeta = ClickMeta(
                timestamp: event.timestamp,
                button: button,
                point: screenPoint,
                appBundleID: event.app?.bundleID
            )
            lastEventTimestamp = event.timestamp
        }
    }

    public mutating func finalize() -> [MacroAction] {
        flushTextBuffer()
        return actions
    }

    private mutating func flushTextBuffer() {
        guard !activeTextBuffer.isEmpty else { return }
        actions.append(
            MacroAction(
                kind: .typedText(text: activeTextBuffer),
                appScope: activeTextApp
            )
        )
        activeTextBuffer = ""
        activeTextApp = nil
    }

    private mutating func maybeInsertWait(at timestamp: TimeInterval, app: AppReference?) {
        guard let threshold = options.insertWaitThresholdSeconds,
              let previous = lastEventTimestamp else { return }
        let delta = timestamp - previous
        if delta >= threshold {
            flushTextBuffer()
            let rounded = (delta * 10).rounded() / 10
            actions.append(MacroAction(kind: .manualWait(seconds: rounded), appScope: app))
        }
    }
}

public enum EventReducer {
    /// Classifies a single mouse click into the corresponding `MacroActionKind`.
    /// Priority order: dock item -> menu bar item -> app menu item -> system click.
    public static func classifyClick(
        button: MouseButtonType,
        modifiers: ModifierFlags = [],
        screenPoint: CodablePoint,
        windowFrame: CodableRect? = nil,
        elementTarget: AXElementTarget? = nil,
        menuPath: [String]? = nil,
        menuBarItemTitle: String? = nil,
        dockItemName: String? = nil,
        dockTargetBundleID: String? = nil
    ) -> MacroActionKind {
        // Dock item click
        if let dockName = dockItemName, !dockName.isEmpty {
            return .dockItemClick(itemName: dockName, targetBundleID: dockTargetBundleID)
        }

        // Menu bar status item click
        if let barTitle = menuBarItemTitle, !barTitle.isEmpty {
            return .menuBarItemSelect(itemTitle: barTitle, menuPath: menuPath ?? [])
        }

        // App menu item click
        if let path = menuPath, !path.isEmpty {
            return .menuItemClick(menuPath: path)
        }

        let winRelative = windowFrame.map {
            RelativePoint.from(screenPoint: screenPoint.cgPoint, windowFrame: $0.cgRect, baseCorner: .topLeft)
        }
        let winSize = windowFrame.map { CodableSize($0.cgRect.size) }
        let strategy: ClickTargetStrategy = elementTarget != nil
            ? .element
            : (winRelative != nil ? .windowRelative : .screenRelative)

        return .systemClick(
            button: button,
            clickCount: 1,
            modifiers: modifiers,
            strategy: strategy,
            elementTarget: elementTarget,
            windowRelative: winRelative,
            screenPoint: screenPoint,
            originalWindowSize: winSize
        )
    }

    public static func reduce(
        _ events: [RecordedRawEvent],
        options: ReducerOptions = ReducerOptions()
    ) -> [MacroAction] {
        var reducer = IncrementalEventReducer(options: options)
        for event in events {
            reducer.append(event)
        }
        return reducer.finalize()
    }

    fileprivate static func printableText(for keystroke: Keystroke, fallbackCharacters: String?) -> String? {
        if let mapped = keystroke.key.character(withShift: keystroke.modifiers.contains(.shift)) {
            return mapped
        }
        guard let chars = fallbackCharacters, !chars.isEmpty else { return nil }
        let scalars = chars.unicodeScalars
        guard scalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return chars
    }
}
