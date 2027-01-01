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
    /// Minimum pointer travel distance in points required to promote a mouse-down/drag/up sequence into a drag gesture.
    public var dragDistanceThreshold: Double
    /// Max interval between consecutive scroll events in the same app to coalesce into a single scroll gesture.
    public var scrollCoalesceInterval: TimeInterval

    public init(
        ignoreBundleID: String? = "app.keyloo.Keyloo",
        multiClickInterval: TimeInterval = 0.45,
        multiClickRadius: Double = 6.0,
        insertWaitThresholdSeconds: TimeInterval? = nil,
        dragDistanceThreshold: Double = 8.0,
        scrollCoalesceInterval: TimeInterval = 0.35
    ) {
        self.ignoreBundleID = ignoreBundleID
        self.multiClickInterval = multiClickInterval
        self.multiClickRadius = multiClickRadius
        self.insertWaitThresholdSeconds = insertWaitThresholdSeconds
        self.dragDistanceThreshold = dragDistanceThreshold
        self.scrollCoalesceInterval = scrollCoalesceInterval
    }
}

public struct IncrementalEventReducer: Sendable {
    fileprivate struct ClickMeta: Sendable {
        var timestamp: TimeInterval
        var point: CodablePoint
        var appBundleID: String?
    }

    fileprivate struct ActiveDragState: Sendable {
        var button: MouseButtonType
        var modifiers: ModifierFlags
        var startPoint: CodablePoint
        var lastPoint: CodablePoint
        var exceededThreshold: Bool
        var appScope: AppReference?
    }

    fileprivate struct ScrollMeta: Sendable {
        var timestamp: TimeInterval
        var appBundleID: String?
        var modifiers: ModifierFlags
    }

    /// Lightweight snapshot of reducer state that supports O(1) rollback for out-of-order suffix replay.
    public struct Checkpoint: Sendable {
        fileprivate let actionCount: Int
        fileprivate let lastAction: MacroAction?
        fileprivate let pointerGestureCount: Int
        fileprivate let lastPointerGesture: RecordedPointerGesture?
        fileprivate let activeTextBuffer: String
        fileprivate let activeTextApp: AppReference?
        fileprivate let lastEventTimestamp: TimeInterval?
        fileprivate let lastClickMeta: ClickMeta?
        fileprivate let lastActivatedBundleID: String?
        fileprivate let activeDrag: ActiveDragState?
        fileprivate let lastScrollMeta: ScrollMeta?
    }

    public let options: ReducerOptions

    private var actions: [MacroAction] = []
    public private(set) var pointerGestures: [RecordedPointerGesture] = []
    private var activeTextBuffer = ""
    private var activeTextApp: AppReference?
    private var lastEventTimestamp: TimeInterval?
    private var lastClickMeta: ClickMeta?
    private var lastActivatedBundleID: String?
    private var activeDrag: ActiveDragState?
    private var lastScrollMeta: ScrollMeta?

    public init(options: ReducerOptions = ReducerOptions()) {
        self.options = options
    }

    /// Captures a lightweight checkpoint of the current reducer state without copying the full actions array.
    public func makeCheckpoint() -> Checkpoint {
        Checkpoint(
            actionCount: actions.count,
            lastAction: actions.last,
            pointerGestureCount: pointerGestures.count,
            lastPointerGesture: pointerGestures.last,
            activeTextBuffer: activeTextBuffer,
            activeTextApp: activeTextApp,
            lastEventTimestamp: lastEventTimestamp,
            lastClickMeta: lastClickMeta,
            lastActivatedBundleID: lastActivatedBundleID,
            activeDrag: activeDrag,
            lastScrollMeta: lastScrollMeta
        )
    }

    /// Restores the reducer to a previously captured checkpoint in place.
    public mutating func restore(_ checkpoint: Checkpoint) {
        if actions.count > checkpoint.actionCount {
            actions.removeLast(actions.count - checkpoint.actionCount)
        }
        if checkpoint.actionCount > 0, let lastAction = checkpoint.lastAction {
            actions[checkpoint.actionCount - 1] = lastAction
        }
        if pointerGestures.count > checkpoint.pointerGestureCount {
            pointerGestures.removeLast(pointerGestures.count - checkpoint.pointerGestureCount)
        }
        if checkpoint.pointerGestureCount > 0, let lastGesture = checkpoint.lastPointerGesture {
            pointerGestures[checkpoint.pointerGestureCount - 1] = lastGesture
        }
        activeTextBuffer = checkpoint.activeTextBuffer
        activeTextApp = checkpoint.activeTextApp
        lastEventTimestamp = checkpoint.lastEventTimestamp
        lastClickMeta = checkpoint.lastClickMeta
        lastActivatedBundleID = checkpoint.lastActivatedBundleID
        activeDrag = checkpoint.activeDrag
        lastScrollMeta = checkpoint.lastScrollMeta
    }

    /// Number of reduced actions currently captured, counting any non-empty
    /// unflushed text buffer as one pending step.
    public var liveActionCount: Int {
        actions.count + (activeTextBuffer.isEmpty ? 0 : 1)
    }

    public mutating func append(_ event: RecordedRawEvent) {
        if let ignore = options.ignoreBundleID,
            let bundleID = event.app?.bundleID,
            bundleID.caseInsensitiveCompare(ignore) == .orderedSame
        {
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
            activeDrag = nil
            lastScrollMeta = nil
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
            activeDrag = nil
            lastScrollMeta = nil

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
            let isPlainPrintable =
                !mods.contains(.command)
                && !mods.contains(.control)
                && (!mods.contains(.option) || !(characters ?? "").isEmpty)

            if isPlainPrintable,
                let char = EventReducer.printableText(for: keystroke, fallbackCharacters: characters)
            {
                if let existingApp = activeTextApp,
                    let currentApp = event.app,
                    existingApp.bundleID != currentApp.bundleID
                {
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
            lastScrollMeta = nil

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
                activeDrag = nil
                actions.append(MacroAction(kind: kind, appScope: event.app))
                lastEventTimestamp = event.timestamp
                return
            }

            activeDrag =
                button == .left
                ? ActiveDragState(
                    button: button,
                    modifiers: modifiers,
                    startPoint: screenPoint,
                    lastPoint: screenPoint,
                    exceededThreshold: false,
                    appScope: event.app
                ) : nil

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
                hypot(screenPoint.x - prev.point.x, screenPoint.y - prev.point.y) <= options.multiClickRadius
            {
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
                    point: screenPoint,
                    appBundleID: event.app?.bundleID
                )
                lastEventTimestamp = event.timestamp
                return
            }

            actions.append(MacroAction(kind: kind, appScope: event.app))
            lastClickMeta = ClickMeta(
                timestamp: event.timestamp,
                point: screenPoint,
                appBundleID: event.app?.bundleID
            )
            lastEventTimestamp = event.timestamp

        case .mouseDragged(let button, let modifiers, let screenPoint):
            guard button == .left else { return }
            lastScrollMeta = nil
            if var drag = activeDrag {
                drag.lastPoint = screenPoint
                if !drag.exceededThreshold {
                    let distance = hypot(
                        screenPoint.x - drag.startPoint.x,
                        screenPoint.y - drag.startPoint.y
                    )
                    if distance >= options.dragDistanceThreshold {
                        drag.exceededThreshold = true
                        lastClickMeta = nil
                    }
                }
                activeDrag = drag
            } else {
                activeDrag = ActiveDragState(
                    button: button,
                    modifiers: modifiers,
                    startPoint: screenPoint,
                    lastPoint: screenPoint,
                    exceededThreshold: false,
                    appScope: event.app
                )
            }
            lastEventTimestamp = event.timestamp

        case .mouseUp(let button, _, let screenPoint):
            guard button == .left, var drag = activeDrag else { return }
            activeDrag = nil
            drag.lastPoint = screenPoint
            let distance = hypot(
                screenPoint.x - drag.startPoint.x,
                screenPoint.y - drag.startPoint.y
            )
            if drag.exceededThreshold || distance >= options.dragDistanceThreshold {
                lastClickMeta = nil
                pointerGestures.append(
                    .mouseDrag(
                        button: drag.button,
                        modifiers: drag.modifiers,
                        startPoint: drag.startPoint,
                        endPoint: drag.lastPoint,
                        appScope: drag.appScope ?? event.app
                    )
                )
            }
            lastEventTimestamp = event.timestamp

        case .scrollWheel(let deltaX, let deltaY, let screenPoint, let modifiers):
            guard deltaX != 0 || deltaY != 0 else { return }
            maybeInsertWait(at: event.timestamp, app: event.app)
            flushTextBuffer()
            lastClickMeta = nil
            activeDrag = nil

            if let prevScroll = lastScrollMeta,
                let lastGesture = pointerGestures.last,
                case .mouseScroll(let prevDX, let prevDY, _, let prevMods, let prevApp) = lastGesture,
                prevScroll.appBundleID == event.app?.bundleID,
                prevMods == modifiers,
                event.timestamp - prevScroll.timestamp <= options.scrollCoalesceInterval
            {
                pointerGestures[pointerGestures.count - 1] = .mouseScroll(
                    deltaX: prevDX + deltaX,
                    deltaY: prevDY + deltaY,
                    screenPoint: screenPoint,
                    modifiers: prevMods,
                    appScope: prevApp ?? event.app
                )
            } else {
                pointerGestures.append(
                    .mouseScroll(
                        deltaX: deltaX,
                        deltaY: deltaY,
                        screenPoint: screenPoint,
                        modifiers: modifiers,
                        appScope: event.app
                    )
                )
            }
            lastScrollMeta = ScrollMeta(
                timestamp: event.timestamp,
                appBundleID: event.app?.bundleID,
                modifiers: modifiers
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
            let previous = lastEventTimestamp
        else { return }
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
        let strategy: ClickTargetStrategy =
            elementTarget != nil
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

    public static func reduceWithPointerGestures(
        _ events: [RecordedRawEvent],
        options: ReducerOptions = ReducerOptions()
    ) -> (actions: [MacroAction], pointerGestures: [RecordedPointerGesture]) {
        var reducer = IncrementalEventReducer(options: options)
        for event in events {
            reducer.append(event)
        }
        let actions = reducer.finalize()
        return (actions, reducer.pointerGestures)
    }

    fileprivate static func printableText(for keystroke: Keystroke, fallbackCharacters: String?) -> String? {
        if let chars = fallbackCharacters, !chars.isEmpty {
            let isPrintableUnicode = chars.unicodeScalars.allSatisfy { scalar in
                !CharacterSet.controlCharacters.contains(scalar)
                    && !(0xF700...0xF8FF).contains(scalar.value)
            }
            return isPrintableUnicode ? chars : nil
        }
        if keystroke.modifiers.hotkeyComparable.contains(.option) {
            return nil
        }
        return keystroke.key.character(withShift: keystroke.modifiers.contains(.shift))
    }
}
