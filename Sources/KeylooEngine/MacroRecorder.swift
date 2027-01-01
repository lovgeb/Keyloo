import AppKit
import Combine
import Foundation
import KeylooCore

@MainActor
public final class MacroRecorder: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isPickingElement: Bool = false
    @Published public private(set) var liveActionCount: Int = 0
    @Published public private(set) var startedAt: Date?

    /// Snapshot of currently captured actions, computed on demand without
    /// triggering per-event array allocations during live recording.
    public var liveActions: [MacroAction] {
        guard isRecording else { return [] }
        var snapshot = incrementalReducer
        return snapshot.finalize()
    }

    public var ignoreBundleID: String = Bundle.main.bundleIdentifier ?? "app.keyloo.Keyloo"
    public var insertWaitThresholdSeconds: TimeInterval?

    private final class FrontmostAppCache: @unchecked Sendable {
        private let lock = NSLock()
        private var current: AppReference?

        func get() -> AppReference? {
            lock.withLock { current }
        }

        func set(_ app: AppReference?) {
            lock.withLock { current = app }
        }
    }

    private static let checkpointStride = 64
    private static let doubleEscapeTrimWindow: TimeInterval = 0.45

    private var rawEvents: [RecordedRawEvent] = []
    private var incrementalReducer = IncrementalEventReducer()
    private var checkpoints: [(processedCount: Int, checkpoint: IncrementalEventReducer.Checkpoint)] = []
    private var workspaceObserver: NSObjectProtocol?
    private weak var eventMonitor: SystemEventMonitor?
    private var pickElementCompletion: ((MacroActionKind?) -> Void)?
    private let inspectionQueue = DispatchQueue(
        label: "app.keyloo.MacroRecorder.axInspection",
        qos: .userInitiated
    )
    private let keyInspectionQueue = DispatchQueue(
        label: "app.keyloo.MacroRecorder.keyInspection",
        qos: .userInitiated
    )
    private let frontmostAppCache = FrontmostAppCache()
    private let elementInspector: @Sendable (CGPoint) -> AXInspectResult
    private let secureFieldChecker: @Sendable () -> Bool
    private var recordingSessionToken: Int = 0
    private var pickingSessionToken: Int = 0

    /// Snapshot of currently captured drag and scroll gestures during live recording.
    public var livePointerGestures: [RecordedPointerGesture] {
        guard isRecording else { return [] }
        return incrementalReducer.pointerGestures
    }

    public init(
        elementInspector: @escaping @Sendable (CGPoint) -> AXInspectResult = {
            AXElementInspector.inspectElement(at: $0)
        },
        secureFieldChecker: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isFocusedElementSecureTextField()
        }
    ) {
        self.elementInspector = elementInspector
        self.secureFieldChecker = secureFieldChecker
    }

    public func attach(to monitor: SystemEventMonitor) {
        self.eventMonitor = monitor
    }

    public func startRecording() {
        guard !isRecording else { return }
        stopElementPicking()

        recordingSessionToken &+= 1
        let sessionToken = recordingSessionToken
        let ignoreBundleID = self.ignoreBundleID
        let inspectElement = self.elementInspector
        let isSecureField = self.secureFieldChecker
        let inspectionQueue = self.inspectionQueue
        let keyInspectionQueue = self.keyInspectionQueue
        let frontmostCache = self.frontmostAppCache

        frontmostCache.set(AXElementInspector.frontmostAppReference())

        rawEvents = []
        checkpoints = []
        incrementalReducer = IncrementalEventReducer(
            options: ReducerOptions(
                ignoreBundleID: ignoreBundleID,
                insertWaitThresholdSeconds: insertWaitThresholdSeconds
            )
        )
        if liveActionCount != 0 {
            liveActionCount = 0
        }
        startedAt = Date()
        isRecording = true

        eventMonitor?.keyObserver = { [weak self] keystroke, chars, timestamp in
            keyInspectionQueue.async {
                guard !isSecureField() else { return }
                let app = frontmostCache.get()
                if let bundleID = app?.bundleID,
                    bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame
                {
                    return
                }
                let event = RecordedRawEvent(
                    timestamp: timestamp,
                    app: app,
                    payload: .keyDown(keystroke: keystroke, characters: chars, clipboardText: nil)
                )
                Task { @MainActor [weak self] in
                    guard let self = self, self.recordingSessionToken == sessionToken else { return }
                    self.append(event)
                }
            }
        }

        eventMonitor?.mouseClickObserver = { [weak self] button, modifiers, location, timestamp in
            inspectionQueue.async {
                let inspection = inspectElement(location)
                let resolvedApp = inspection.app ?? frontmostCache.get()
                if let bundleID = resolvedApp?.bundleID,
                    bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame
                {
                    return
                }
                let event = RecordedRawEvent(
                    timestamp: timestamp,
                    app: resolvedApp,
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
                    guard let self = self, self.recordingSessionToken == sessionToken else { return }
                    self.append(event)
                }
            }
        }

        eventMonitor?.mouseDragObserver = { [weak self] button, modifiers, location, timestamp in
            let app = frontmostCache.get()
            let event = RecordedRawEvent(
                timestamp: timestamp,
                app: app,
                payload: .mouseDragged(
                    button: button,
                    modifiers: modifiers,
                    screenPoint: CodablePoint(location)
                )
            )
            Task { @MainActor [weak self] in
                guard let self = self, self.recordingSessionToken == sessionToken else { return }
                self.append(event)
            }
        }

        eventMonitor?.mouseUpObserver = { [weak self] button, modifiers, location, timestamp in
            let app = frontmostCache.get()
            let event = RecordedRawEvent(
                timestamp: timestamp,
                app: app,
                payload: .mouseUp(
                    button: button,
                    modifiers: modifiers,
                    screenPoint: CodablePoint(location)
                )
            )
            Task { @MainActor [weak self] in
                guard let self = self, self.recordingSessionToken == sessionToken else { return }
                self.append(event)
            }
        }

        eventMonitor?.scrollWheelObserver = { [weak self] deltaX, deltaY, location, modifiers, timestamp in
            let app = frontmostCache.get()
            let event = RecordedRawEvent(
                timestamp: timestamp,
                app: app,
                payload: .scrollWheel(
                    deltaX: deltaX,
                    deltaY: deltaY,
                    screenPoint: CodablePoint(location),
                    modifiers: modifiers
                )
            )
            Task { @MainActor [weak self] in
                guard let self = self, self.recordingSessionToken == sessionToken else { return }
                self.append(event)
            }
        }

        eventMonitor?.trackPointerGestures = true

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let runningApp = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let appRef = AXElementInspector.appReference(from: runningApp)
            frontmostCache.set(appRef)
            let event = RecordedRawEvent(
                timestamp: Date().timeIntervalSince1970,
                app: appRef,
                payload: .appActivated(app: appRef, windowTitle: nil)
            )
            Task { @MainActor [weak self] in
                guard let self = self, self.recordingSessionToken == sessionToken else { return }
                self.append(event)
            }
        }
    }

    public func stopRecording(
        discardTrailingEscape: Bool = false,
        referenceTimestamp: TimeInterval? = nil
    ) -> (actions: [MacroAction], startedAt: Date?, stoppedAt: Date) {
        let stopped = Date()
        let start = startedAt
        let refTime = referenceTimestamp ?? stopped.timeIntervalSince1970

        trimTrailingAbortEscapes(
            discardSingleTrailingEscape: discardTrailingEscape,
            referenceTimestamp: refTime
        )

        let finalActions = incrementalReducer.finalize()

        recordingSessionToken &+= 1
        isRecording = false
        startedAt = nil
        eventMonitor?.trackPointerGestures = false
        eventMonitor?.keyObserver = nil
        eventMonitor?.mouseClickObserver = nil
        eventMonitor?.mouseDragObserver = nil
        eventMonitor?.mouseUpObserver = nil
        eventMonitor?.scrollWheelObserver = nil
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }

        rawEvents = []
        checkpoints = []
        incrementalReducer = IncrementalEventReducer()
        if liveActionCount != 0 {
            liveActionCount = 0
        }
        return (finalActions, start, stopped)
    }

    /// One-shot mode to re-capture a single click target on screen.
    public func startElementPicking(completion: @escaping (MacroActionKind?) -> Void) {
        guard !isRecording else {
            completion(nil)
            return
        }
        stopElementPicking()
        pickingSessionToken &+= 1
        let sessionToken = pickingSessionToken
        let ignoreBundleID = self.ignoreBundleID
        let inspectElement = self.elementInspector
        let inspectionQueue = self.inspectionQueue

        isPickingElement = true
        pickElementCompletion = completion

        eventMonitor?.mouseClickObserver = { [weak self] button, modifiers, location, _ in
            inspectionQueue.async {
                let inspection = inspectElement(location)
                // Ignore clicks on Keyloo itself while picking
                if let bundleID = inspection.app?.bundleID,
                    bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame
                {
                    return
                }

                let kind = EventReducer.classifyClick(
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

                Task { @MainActor [weak self] in
                    guard let self = self,
                        self.isPickingElement,
                        self.pickingSessionToken == sessionToken
                    else {
                        return
                    }
                    let cb = self.pickElementCompletion
                    self.stopElementPicking()
                    cb?(kind)
                }
            }
        }
    }

    public func stopElementPicking() {
        pickingSessionToken &+= 1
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
            bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame
        {
            return
        }
        if let last = rawEvents.last, event.timestamp < last.timestamp {
            var insertionIndex = rawEvents.count - 1
            while insertionIndex > 0 && rawEvents[insertionIndex - 1].timestamp > event.timestamp {
                insertionIndex -= 1
            }
            rawEvents.insert(event, at: insertionIndex)
            replayFromCheckpoint(affectedIndex: insertionIndex)
        } else {
            rawEvents.append(event)
            incrementalReducer.append(event)
            if rawEvents.count % Self.checkpointStride == 0 {
                checkpoints.append((processedCount: rawEvents.count, checkpoint: incrementalReducer.makeCheckpoint()))
            }
        }
        let updatedCount = incrementalReducer.liveActionCount
        if liveActionCount != updatedCount {
            liveActionCount = updatedCount
        }
    }

    private func replayFromCheckpoint(affectedIndex: Int) {
        while let lastCheckpoint = checkpoints.last, lastCheckpoint.processedCount > affectedIndex {
            checkpoints.removeLast()
        }

        let startIndex: Int
        if let base = checkpoints.last {
            incrementalReducer.restore(base.checkpoint)
            startIndex = base.processedCount
        } else {
            incrementalReducer = IncrementalEventReducer(options: incrementalReducer.options)
            startIndex = 0
        }

        for index in startIndex..<rawEvents.count {
            incrementalReducer.append(rawEvents[index])
            let processed = index + 1
            if processed % Self.checkpointStride == 0 {
                checkpoints.append((processedCount: processed, checkpoint: incrementalReducer.makeCheckpoint()))
            }
        }
    }

    private static func isPlainEscape(_ event: RecordedRawEvent) -> Bool {
        if case .keyDown(let keystroke, _, _) = event.payload {
            return keystroke.key == .escape && keystroke.modifiers.hotkeyComparable.isEmpty
        }
        return false
    }

    private func trimTrailingAbortEscapes(
        discardSingleTrailingEscape: Bool,
        referenceTimestamp: TimeInterval
    ) {
        guard let last = rawEvents.last, Self.isPlainEscape(last) else { return }
        guard referenceTimestamp - last.timestamp <= Self.doubleEscapeTrimWindow,
            last.timestamp <= referenceTimestamp + 0.05
        else {
            return
        }

        var trimmedCount = 0
        if rawEvents.count >= 2 {
            let secondLast = rawEvents[rawEvents.count - 2]
            if Self.isPlainEscape(secondLast) && last.timestamp - secondLast.timestamp <= Self.doubleEscapeTrimWindow {
                trimmedCount = 2
            }
        }

        if trimmedCount == 0 && discardSingleTrailingEscape {
            trimmedCount = 1
        }

        guard trimmedCount > 0 else { return }
        let affectedIndex = rawEvents.count - trimmedCount
        rawEvents.removeLast(trimmedCount)
        replayFromCheckpoint(affectedIndex: affectedIndex)
    }
}
