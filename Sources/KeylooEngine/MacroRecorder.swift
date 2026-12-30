import AppKit
import Combine
import Foundation
import KeylooCore

@MainActor
public final class MacroRecorder: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isPickingElement: Bool = false
    @Published public private(set) var liveActions: [MacroAction] = []
    @Published public private(set) var rawEventCount: Int = 0
    @Published public private(set) var startedAt: Date?

    public var ignoreBundleID: String = Bundle.main.bundleIdentifier ?? "app.keyloo.Keyloo"
    public var insertWaitThresholdSeconds: TimeInterval?

    private var rawEvents: [RecordedRawEvent] = []
    private var workspaceObserver: NSObjectProtocol?
    private weak var eventMonitor: SystemEventMonitor?
    private var pickElementCompletion: ((MacroActionKind?) -> Void)?

    public init() {}

    public func attach(to monitor: SystemEventMonitor) {
        self.eventMonitor = monitor
    }

    public func startRecording() {
        guard !isRecording else { return }
        stopElementPicking()

        rawEvents = []
        liveActions = []
        rawEventCount = 0
        startedAt = Date()
        isRecording = true

        eventMonitor?.keyObserver = { [weak self] keystroke, chars, timestamp in
            let clipboard = (keystroke.key == .v && keystroke.modifiers.hotkeyComparable == [.command])
                ? NSPasteboard.general.string(forType: .string)
                : nil
            let app = AXElementInspector.frontmostAppReference()
            let event = RecordedRawEvent(
                timestamp: timestamp,
                app: app,
                payload: .keyDown(keystroke: keystroke, characters: chars, clipboardText: clipboard)
            )
            Task { @MainActor [weak self] in
                self?.append(event)
            }
        }

        eventMonitor?.mouseClickObserver = { [weak self] button, modifiers, location, timestamp in
            let inspection = AXElementInspector.inspectElement(at: location)
            let event = RecordedRawEvent(
                timestamp: timestamp,
                app: inspection.app ?? AXElementInspector.frontmostAppReference(),
                payload: .mouseClick(
                    button: button,
                    modifiers: modifiers,
                    screenPoint: CodablePoint(location),
                    windowFrame: inspection.windowFrame.map { CodableRect($0) },
                    elementTarget: inspection.elementTarget,
                    menuPath: inspection.menuPath,
                    menuBarItemTitle: inspection.menuBarItemTitle,
                    dockItemName: inspection.dockItemName,
                    dockTargetBundleID: inspection.dockTargetBundleID
                )
            )
            Task { @MainActor [weak self] in
                self?.append(event)
            }
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let runningApp = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let appRef = AXElementInspector.appReference(from: runningApp)
            let winTitle = AXElementInspector.frontWindowElement(pid: runningApp.processIdentifier).flatMap { _ in nil as String? }
            let event = RecordedRawEvent(
                timestamp: Date().timeIntervalSince1970,
                app: appRef,
                payload: .appActivated(app: appRef, windowTitle: winTitle)
            )
            Task { @MainActor [weak self] in
                self?.append(event)
            }
        }
    }

    public func stopRecording() -> (actions: [MacroAction], startedAt: Date?, stoppedAt: Date) {
        let stopped = Date()
        let start = startedAt
        let finalActions = reduceCurrentEvents()

        isRecording = false
        startedAt = nil
        eventMonitor?.keyObserver = nil
        eventMonitor?.mouseClickObserver = nil
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }

        rawEvents = []
        liveActions = []
        rawEventCount = 0
        return (finalActions, start, stopped)
    }

    /// One-shot mode to re-capture a single click target on screen.
    public func startElementPicking(completion: @escaping (MacroActionKind?) -> Void) {
        guard !isRecording else {
            completion(nil)
            return
        }
        stopElementPicking()
        isPickingElement = true
        pickElementCompletion = completion

        eventMonitor?.mouseClickObserver = { [weak self] button, modifiers, location, _ in
            let inspection = AXElementInspector.inspectElement(at: location)
            // Ignore clicks on Keyloo itself while picking
            if let bundleID = inspection.app?.bundleID,
               bundleID.caseInsensitiveCompare(self?.ignoreBundleID ?? "") == .orderedSame {
                return
            }

            let kind: MacroActionKind
            if let dockName = inspection.dockItemName, !dockName.isEmpty {
                kind = .dockItemClick(itemName: dockName, targetBundleID: inspection.dockTargetBundleID)
            } else if let barTitle = inspection.menuBarItemTitle, !barTitle.isEmpty {
                kind = .menuBarItemSelect(itemTitle: barTitle, menuPath: inspection.menuPath ?? [])
            } else if let path = inspection.menuPath, !path.isEmpty {
                kind = .menuItemClick(menuPath: path)
            } else {
                let winRel = inspection.windowFrame.map {
                    RelativePoint.from(screenPoint: location, windowFrame: $0, baseCorner: .topLeft)
                }
                let winSize = inspection.windowFrame.map { CodableSize($0.size) }
                let strategy: ClickTargetStrategy = inspection.elementTarget != nil
                    ? .element
                    : (winRel != nil ? .windowRelative : .screenRelative)
                kind = .systemClick(
                    button: button,
                    clickCount: 1,
                    modifiers: modifiers,
                    strategy: strategy,
                    elementTarget: inspection.elementTarget,
                    windowRelative: winRel,
                    screenPoint: CodablePoint(location),
                    originalWindowSize: winSize
                )
            }

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let cb = self.pickElementCompletion
                self.stopElementPicking()
                cb?(kind)
            }
        }
    }

    public func stopElementPicking() {
        if isPickingElement {
            isPickingElement = false
            pickElementCompletion = nil
            if !isRecording {
                eventMonitor?.mouseClickObserver = nil
            }
        }
    }

    private func append(_ event: RecordedRawEvent) {
        guard isRecording else { return }
        if let bundleID = event.app?.bundleID,
           bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame {
            return
        }
        rawEvents.append(event)
        rawEventCount = rawEvents.count
        liveActions = reduceCurrentEvents()
    }

    private func reduceCurrentEvents() -> [MacroAction] {
        EventReducer.reduce(
            rawEvents,
            options: ReducerOptions(
                ignoreBundleID: ignoreBundleID,
                insertWaitThresholdSeconds: insertWaitThresholdSeconds
            )
        )
    }
}
