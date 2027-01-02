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

    private final class KeyInspectionGate: @unchecked Sendable {
        private let lock = NSLock()
        private var latestSequence: UInt64 = 0
        private var dropThroughSequence: UInt64 = 0

        func nextSequence() -> UInt64 {
            lock.withLock {
                latestSequence &+= 1
                return latestSequence
            }
        }

        func invalidatePending() {
            lock.withLock {
                dropThroughSequence = latestSequence
            }
        }

        func isInvalidated(_ sequence: UInt64) -> Bool {
            lock.withLock {
                sequence <= dropThroughSequence
            }
        }

        func reset() {
            lock.withLock {
                latestSequence = 0
                dropThroughSequence = 0
            }
        }
    }

    private static let checkpointStride = 64
    private static let doubleEscapeTrimWindow: TimeInterval = 0.45

    private var rawEvents: [RecordedRawEvent] = []
    private var incrementalReducer = IncrementalEventReducer()
    private var checkpoints: [(processedCount: Int, checkpoint: IncrementalEventReducer.Checkpoint)] = []
    private var workspaceObserver: NSObjectProtocol?
    private var workspaceTerminationObserver: NSObjectProtocol?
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
    private let keyInspectionGate = KeyInspectionGate()
    private let elementInspector: @Sendable (CGPoint) -> AXInspectResult
    private let frontWindowTitleProvider: @Sendable (pid_t) -> String?
    private let secureFieldChecker: @Sendable () -> Bool
    private let secureFocusMonitor: SecureFieldFocusMonitor
    private let isSecureEventInputEnabled: @Sendable () -> Bool
    private var recordingSessionToken: Int = 0
    private var pickingSessionToken: Int = 0

    public convenience init(
        elementInspector: @escaping @Sendable (CGPoint) -> AXInspectResult = {
            AXElementInspector.inspectElement(at: $0)
        },
        secureFieldChecker: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isFocusedElementSecureTextField()
        }
    ) {
        self.init(
            elementInspector: elementInspector,
            frontWindowTitleProvider: { AXElementInspector.frontWindowTitle(pid: $0) },
            secureFieldChecker: secureFieldChecker,
            secureFocusMonitor: SecureFieldFocusMonitor(),
            isSecureEventInputEnabled: { SecureTextFieldGuard.isSecureEventInputEnabled() }
        )
    }

    init(
        elementInspector: @escaping @Sendable (CGPoint) -> AXInspectResult = {
            AXElementInspector.inspectElement(at: $0)
        },
        frontWindowTitleProvider: @escaping @Sendable (pid_t) -> String? = {
            AXElementInspector.frontWindowTitle(pid: $0)
        },
        secureFieldChecker: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isFocusedElementSecureTextField()
        },
        secureFocusMonitor: SecureFieldFocusMonitor,
        isSecureEventInputEnabled: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isSecureEventInputEnabled()
        }
    ) {
        self.elementInspector = elementInspector
        self.frontWindowTitleProvider = frontWindowTitleProvider
        self.secureFieldChecker = secureFieldChecker
        self.secureFocusMonitor = secureFocusMonitor
        self.isSecureEventInputEnabled = isSecureEventInputEnabled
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
        let fetchFrontWindowTitle = self.frontWindowTitleProvider
        let isSecureField = self.secureFieldChecker
        let isSecureEventInput = self.isSecureEventInputEnabled
        let focusMonitor = self.secureFocusMonitor
        let keyGate = self.keyInspectionGate
        let inspectionQueue = self.inspectionQueue
        let keyInspectionQueue = self.keyInspectionQueue
        let frontmostCache = self.frontmostAppCache

        keyGate.reset()
        focusMonitor.onSecureFocusEvent = {
            keyGate.invalidatePending()
        }
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        frontmostCache.set(frontmostApp.map { AXElementInspector.appReference(from: $0) })
        focusMonitor.start(frontmostPID: frontmostApp?.processIdentifier, refreshQueue: keyInspectionQueue)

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
            if isSecureEventInput() {
                keyGate.invalidatePending()
                return
            }

            let focusDecision = focusMonitor.evaluateSynchronously()
            if focusDecision.shouldDrop {
                keyGate.invalidatePending()
                if focusDecision.shouldVerifyOnNavigation, Self.isFocusTransitionKey(keystroke.key) {
                    keyInspectionQueue.async {
                        focusMonitor.verifyFocusedElementIfNeeded(expectedGeneration: focusDecision.generation)
                    }
                }
                return
            }

            let sequence = keyGate.nextSequence()
            keyInspectionQueue.async {
                guard !keyGate.isInvalidated(sequence) else { return }
                guard !isSecureEventInput() else {
                    keyGate.invalidatePending()
                    return
                }
                guard !focusMonitor.evaluateSynchronously().shouldDrop else {
                    keyGate.invalidatePending()
                    return
                }
                guard !isSecureField() else {
                    keyGate.invalidatePending()
                    return
                }
                let app = frontmostCache.get()
                if let bundleID = app?.bundleID,
                    bundleID.caseInsensitiveCompare(ignoreBundleID) == .orderedSame
                {
                    return
                }
                let event = RecordedRawEvent(
                    timestamp: timestamp,
                    app: app,
                    payload: .keyDown(keystroke: keystroke, characters: chars)
                )
                Task { @MainActor [weak self] in
                    guard let self = self, self.recordingSessionToken == sessionToken else { return }
                    self.append(event)
                }
            }
        }

        eventMonitor?.mouseClickObserver = { [weak self] button, modifiers, location, timestamp in
            let cachedSecureGeneration: UInt64? =
                focusMonitor.isSecureFieldFocused ? focusMonitor.currentGeneration : nil
            inspectionQueue.async {
                if let expectedGeneration = cachedSecureGeneration {
                    focusMonitor.verifyFocusedElementIfNeeded(expectedGeneration: expectedGeneration)
                }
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
            let pid = runningApp.processIdentifier
            let timestamp = Date().timeIntervalSince1970
            frontmostCache.set(appRef)
            focusMonitor.updateFrontmostApplication(
                pid: pid,
                refreshQueue: keyInspectionQueue
            )
            inspectionQueue.async {
                let resolvedTitle = MacroActionKind.normalizedOptionalWindowTitle(fetchFrontWindowTitle(pid))
                let event = RecordedRawEvent(
                    timestamp: timestamp,
                    app: appRef,
                    payload: .appActivated(app: appRef, windowTitle: resolvedTitle)
                )
                Task { @MainActor [weak self] in
                    guard let self = self, self.recordingSessionToken == sessionToken else { return }
                    self.append(event)
                }
            }
        }

        workspaceTerminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let runningApp = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            focusMonitor.handleApplicationTerminated(pid: runningApp.processIdentifier)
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
        secureFocusMonitor.onSecureFocusEvent = nil
        secureFocusMonitor.stop()
        keyInspectionGate.reset()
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
        if let observer = workspaceTerminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceTerminationObserver = nil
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

    nonisolated private static func isFocusTransitionKey(_ key: KeyCode) -> Bool {
        switch key {
        case .tab, .return, .keypadEnter, .escape:
            return true
        default:
            return false
        }
    }

    private static func isPlainEscape(_ event: RecordedRawEvent) -> Bool {
        if case .keyDown(let keystroke, _) = event.payload {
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
