import ApplicationServices
import CoreGraphics
import Foundation
import KeylooCore

/// Abstraction over a CoreGraphics event tap handle to support deterministic testing.
protocol EventTapHandle: AnyObject {
    func setEnabled(_ enabled: Bool)
    func invalidate()
}

/// Abstraction over CoreGraphics event tap creation and Accessibility trust checks.
protocol EventTapBackend {
    func isAccessibilityTrusted() -> Bool
    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle?
}

/// Dedicated `.userInteractive` background `Thread` hosting its own `CFRunLoop`
/// so global `CGEventTap` callbacks never block on or get stalled by the main UI thread.
final class EventTapRunLoop: @unchecked Sendable {
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private var keepAliveSource: CFRunLoopSource?
    private var isStopped: Bool = false
    private let readySemaphore = DispatchSemaphore(value: 0)
    private let exitSemaphore = DispatchSemaphore(value: 0)
    private var thread: Thread?

    init(name: String = "app.keyloo.event-tap-runloop") {
        let worker = Thread { [weak self] in
            guard let self = self else { return }
            let currentLoop = CFRunLoopGetCurrent()
            var context = CFRunLoopSourceContext()
            let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
            if let source = source {
                CFRunLoopAddSource(currentLoop, source, .commonModes)
            }
            self.lock.withLock {
                self.runLoop = currentLoop
                self.keepAliveSource = source
            }
            self.readySemaphore.signal()
            CFRunLoopRun()
            self.lock.withLock {
                self.runLoop = nil
                self.keepAliveSource = nil
                self.isStopped = true
            }
            self.exitSemaphore.signal()
        }
        worker.name = name
        worker.qualityOfService = .userInteractive
        self.thread = worker
        worker.start()
        _ = readySemaphore.wait(timeout: .now() + 2.0)
    }

    deinit {
        stop()
    }

    var isRunning: Bool {
        lock.withLock { !isStopped && runLoop != nil }
    }

    func performSync(_ block: @escaping () -> Void) {
        let targetLoop: CFRunLoop? = lock.withLock {
            guard !isStopped else { return nil }
            return runLoop
        }
        guard let targetLoop = targetLoop else { return }

        if CFRunLoopGetCurrent() === targetLoop {
            block()
            return
        }

        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(targetLoop, CFRunLoopMode.commonModes.rawValue) {
            block()
            done.signal()
        }
        CFRunLoopWakeUp(targetLoop)
        _ = done.wait(timeout: .now() + 2.0)
    }

    func addSource(_ source: CFRunLoopSource) {
        performSync {
            if let current = CFRunLoopGetCurrent() {
                CFRunLoopAddSource(current, source, .commonModes)
            }
        }
    }

    func removeSource(_ source: CFRunLoopSource) {
        performSync {
            if let current = CFRunLoopGetCurrent() {
                CFRunLoopRemoveSource(current, source, .commonModes)
            }
        }
    }

    func stop() {
        let target: (loop: CFRunLoop, keepAlive: CFRunLoopSource?)? = lock.withLock {
            guard !isStopped, let loop = runLoop else { return nil }
            isStopped = true
            return (loop, keepAliveSource)
        }
        guard let target = target else { return }

        if CFRunLoopGetCurrent() === target.loop {
            if let source = target.keepAlive {
                CFRunLoopRemoveSource(target.loop, source, .commonModes)
            }
            CFRunLoopStop(target.loop)
            return
        }

        CFRunLoopPerformBlock(target.loop, CFRunLoopMode.commonModes.rawValue) {
            if let source = target.keepAlive {
                CFRunLoopRemoveSource(target.loop, source, .commonModes)
            }
            CFRunLoopStop(target.loop)
        }
        CFRunLoopWakeUp(target.loop)
        _ = exitSemaphore.wait(timeout: .now() + 2.0)
    }
}

private final class LiveEventTapHandle: EventTapHandle {
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapRunLoop: EventTapRunLoop?
    private let callback: (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?

    init?(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) {
        self.callback = callback
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard
            let createdTap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: options,
                eventsOfInterest: eventsOfInterest,
                callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                    guard let refcon = refcon else {
                        return Unmanaged.passUnretained(event)
                    }
                    let handle = Unmanaged<LiveEventTapHandle>.fromOpaque(refcon).takeUnretainedValue()
                    return handle.callback(type, event)
                },
                userInfo: userInfo
            )
        else {
            return nil
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0) else {
            CGEvent.tapEnable(tap: createdTap, enable: false)
            CFMachPortInvalidate(createdTap)
            return nil
        }

        let dedicatedLoop = EventTapRunLoop(
            name: "app.keyloo.event-tap.\(options == .defaultTap ? "primary" : "passive")")
        guard dedicatedLoop.isRunning else {
            CGEvent.tapEnable(tap: createdTap, enable: false)
            CFMachPortInvalidate(createdTap)
            dedicatedLoop.stop()
            return nil
        }

        self.tap = createdTap
        self.runLoopSource = source
        self.tapRunLoop = dedicatedLoop
        dedicatedLoop.addSource(source)
        CGEvent.tapEnable(tap: createdTap, enable: true)
    }

    deinit {
        invalidate()
    }

    func setEnabled(_ enabled: Bool) {
        let currentTap = lock.withLock { tap }
        if let tap = currentTap {
            CGEvent.tapEnable(tap: tap, enable: enabled)
        }
    }

    func invalidate() {
        let teardown: (tap: CFMachPort?, source: CFRunLoopSource?, loop: EventTapRunLoop?) = lock.withLock {
            let current = (tap, runLoopSource, tapRunLoop)
            tap = nil
            runLoopSource = nil
            tapRunLoop = nil
            return current
        }

        if let tap = teardown.tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = teardown.source, let loop = teardown.loop {
            loop.removeSource(source)
        }
        if let tap = teardown.tap {
            CFMachPortInvalidate(tap)
        }
        teardown.loop?.stop()
    }
}

private struct LiveEventTapBackend: EventTapBackend {
    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        LiveEventTapHandle(
            options: options,
            eventsOfInterest: eventsOfInterest,
            callback: callback
        )
    }
}

/// Wraps a primary active `CGEvent` session tap for global hotkey listening and macro recording,
/// plus on-demand passive `.listenOnly` taps for mouse-wiggle aborts and drag/scroll recording.
/// Gracefully reports `isTapActive = false` when Accessibility permission has not been granted.
public final class SystemEventMonitor: @unchecked Sendable {
    public typealias KeyConsumer = (_ keystroke: Keystroke, _ event: CGEvent) -> Bool
    public typealias KeyObserver = (_ keystroke: Keystroke, _ characters: String?, _ timestamp: TimeInterval) -> Void
    public typealias MouseClickObserver = (
        _ button: MouseButtonType, _ modifiers: ModifierFlags, _ location: CGPoint, _ timestamp: TimeInterval
    ) -> Void
    public typealias MouseMoveObserver = (_ location: CGPoint, _ timestamp: TimeInterval) -> Void
    public typealias MouseDragObserver = (
        _ button: MouseButtonType, _ modifiers: ModifierFlags, _ location: CGPoint, _ timestamp: TimeInterval
    ) -> Void
    public typealias MouseUpObserver = (
        _ button: MouseButtonType, _ modifiers: ModifierFlags, _ location: CGPoint, _ timestamp: TimeInterval
    ) -> Void
    public typealias ScrollWheelObserver = (
        _ deltaX: Double, _ deltaY: Double, _ location: CGPoint, _ modifiers: ModifierFlags, _ timestamp: TimeInterval
    ) -> Void

    public static let primaryEventMask: CGEventMask =
        (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
        | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.otherMouseDown.rawValue)

    public static let mouseMoveEventMask: CGEventMask =
        (1 << CGEventType.mouseMoved.rawValue)

    public static let pointerGestureEventMask: CGEventMask =
        (1 << CGEventType.leftMouseDragged.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        | (1 << CGEventType.scrollWheel.rawValue)

    private struct State {
        var isTapActive: Bool = false
        var isMouseMoveTapActive: Bool = false
        var isPointerGestureTapActive: Bool = false
        var keyConsumer: KeyConsumer?
        var keyObserver: KeyObserver?
        var typedStringKeyObserver: KeyObserver?
        var onSecureInputKeyDown: (() -> Void)?
        var mouseClickObserver: MouseClickObserver?
        var primaryMouseDownObserver: (() -> Void)?
        var mouseMoveObserver: MouseMoveObserver?
        var mouseDragObserver: MouseDragObserver?
        var mouseUpObserver: MouseUpObserver?
        var scrollWheelObserver: ScrollWheelObserver?
        var trackMouseMoves: Bool = false
        var trackPointerGestures: Bool = false
        var primaryTapHandle: EventTapHandle?
        var mouseMoveTapHandle: EventTapHandle?
        var pointerGestureTapHandle: EventTapHandle?
    }

    private let lock = NSLock()
    private var state = State()
    private let backend: EventTapBackend
    private let isSecureEventInputEnabled: @Sendable () -> Bool

    public var isTapActive: Bool {
        lock.withLock { state.isTapActive }
    }

    public var isMouseMoveTapActive: Bool {
        lock.withLock { state.isMouseMoveTapActive }
    }

    public var isPointerGestureTapActive: Bool {
        lock.withLock { state.isPointerGestureTapActive }
    }

    public var keyConsumer: KeyConsumer? {
        get { lock.withLock { state.keyConsumer } }
        set { lock.withLock { state.keyConsumer = newValue } }
    }

    public var keyObserver: KeyObserver? {
        get { lock.withLock { state.keyObserver } }
        set { lock.withLock { state.keyObserver = newValue } }
    }

    public var typedStringKeyObserver: KeyObserver? {
        get { lock.withLock { state.typedStringKeyObserver } }
        set { lock.withLock { state.typedStringKeyObserver = newValue } }
    }

    public var onSecureInputKeyDown: (() -> Void)? {
        get { lock.withLock { state.onSecureInputKeyDown } }
        set { lock.withLock { state.onSecureInputKeyDown = newValue } }
    }

    public var mouseClickObserver: MouseClickObserver? {
        get { lock.withLock { state.mouseClickObserver } }
        set { lock.withLock { state.mouseClickObserver = newValue } }
    }

    public var primaryMouseDownObserver: (() -> Void)? {
        get { lock.withLock { state.primaryMouseDownObserver } }
        set { lock.withLock { state.primaryMouseDownObserver = newValue } }
    }

    public var mouseMoveObserver: MouseMoveObserver? {
        get { lock.withLock { state.mouseMoveObserver } }
        set { lock.withLock { state.mouseMoveObserver = newValue } }
    }

    public var mouseDragObserver: MouseDragObserver? {
        get { lock.withLock { state.mouseDragObserver } }
        set { lock.withLock { state.mouseDragObserver = newValue } }
    }

    public var mouseUpObserver: MouseUpObserver? {
        get { lock.withLock { state.mouseUpObserver } }
        set { lock.withLock { state.mouseUpObserver = newValue } }
    }

    public var scrollWheelObserver: ScrollWheelObserver? {
        get { lock.withLock { state.scrollWheelObserver } }
        set { lock.withLock { state.scrollWheelObserver = newValue } }
    }

    public var trackMouseMoves: Bool {
        get { lock.withLock { state.trackMouseMoves } }
        set {
            let changed: Bool = lock.withLock {
                guard state.trackMouseMoves != newValue else { return false }
                state.trackMouseMoves = newValue
                return true
            }
            guard changed else { return }
            if newValue {
                startMouseMoveTapIfNeeded()
            } else {
                stopMouseMoveTap()
            }
        }
    }

    public var trackPointerGestures: Bool {
        get { lock.withLock { state.trackPointerGestures } }
        set {
            let changed: Bool = lock.withLock {
                guard state.trackPointerGestures != newValue else { return false }
                state.trackPointerGestures = newValue
                return true
            }
            guard changed else { return }
            if newValue {
                startPointerGestureTapIfNeeded()
            } else {
                stopPointerGestureTap()
            }
        }
    }

    public convenience init() {
        self.init(backend: LiveEventTapBackend())
    }

    init(
        backend: EventTapBackend,
        isSecureEventInputEnabled: @escaping @Sendable () -> Bool = {
            SecureTextFieldGuard.isSecureEventInputEnabled()
        }
    ) {
        self.backend = backend
        self.isSecureEventInputEnabled = isSecureEventInputEnabled
    }

    deinit {
        stop()
    }

    public func start() -> Bool {
        let existing: (active: Bool, trackMoves: Bool, trackGestures: Bool) = lock.withLock {
            (state.isTapActive, state.trackMouseMoves, state.trackPointerGestures)
        }
        if existing.active {
            if existing.trackMoves {
                startMouseMoveTapIfNeeded()
            }
            if existing.trackGestures {
                startPointerGestureTapIfNeeded()
            }
            return true
        }
        guard backend.isAccessibilityTrusted() else {
            stopMouseMoveTap()
            stopPointerGestureTap()
            lock.withLock { state.isTapActive = false }
            return false
        }

        guard
            let handle = backend.createTap(
                options: .defaultTap,
                eventsOfInterest: Self.primaryEventMask,
                callback: { [weak self] type, event -> Unmanaged<CGEvent>? in
                    guard let self = self else {
                        return Unmanaged.passUnretained(event)
                    }
                    return self.handlePrimaryEvent(type: type, event: event)
                }
            )
        else {
            lock.withLock { state.isTapActive = false }
            return false
        }

        let postStart: (installed: Bool, trackMoves: Bool, trackGestures: Bool) = lock.withLock {
            if state.isTapActive {
                return (false, state.trackMouseMoves, state.trackPointerGestures)
            }
            state.primaryTapHandle = handle
            state.isTapActive = true
            return (true, state.trackMouseMoves, state.trackPointerGestures)
        }
        if !postStart.installed {
            handle.invalidate()
            return true
        }
        if postStart.trackMoves {
            startMouseMoveTapIfNeeded()
        }
        if postStart.trackGestures {
            startPointerGestureTapIfNeeded()
        }
        return true
    }

    public func stop() {
        stopMouseMoveTap()
        stopPointerGestureTap()
        let primaryHandle: EventTapHandle? = lock.withLock {
            let h = state.primaryTapHandle
            state.primaryTapHandle = nil
            state.isTapActive = false
            return h
        }
        primaryHandle?.invalidate()
    }

    private func startMouseMoveTapIfNeeded() {
        let shouldStart: Bool = lock.withLock {
            state.isTapActive && state.trackMouseMoves && !state.isMouseMoveTapActive
        }
        guard shouldStart else { return }
        guard backend.isAccessibilityTrusted() else {
            lock.withLock { state.isMouseMoveTapActive = false }
            return
        }

        guard
            let handle = backend.createTap(
                options: .listenOnly,
                eventsOfInterest: Self.mouseMoveEventMask,
                callback: { [weak self] type, event -> Unmanaged<CGEvent>? in
                    guard let self = self else {
                        return Unmanaged.passUnretained(event)
                    }
                    return self.handleMouseMoveEvent(type: type, event: event)
                }
            )
        else {
            lock.withLock { state.isMouseMoveTapActive = false }
            return
        }

        let installed: Bool = lock.withLock {
            guard state.isTapActive, state.trackMouseMoves, !state.isMouseMoveTapActive else {
                return false
            }
            state.mouseMoveTapHandle = handle
            state.isMouseMoveTapActive = true
            return true
        }
        if !installed {
            handle.invalidate()
        }
    }

    private func stopMouseMoveTap() {
        let handle: EventTapHandle? = lock.withLock {
            let h = state.mouseMoveTapHandle
            state.mouseMoveTapHandle = nil
            state.isMouseMoveTapActive = false
            return h
        }
        handle?.invalidate()
    }

    private func startPointerGestureTapIfNeeded() {
        let shouldStart: Bool = lock.withLock {
            state.isTapActive && state.trackPointerGestures && !state.isPointerGestureTapActive
        }
        guard shouldStart else { return }
        guard backend.isAccessibilityTrusted() else {
            lock.withLock { state.isPointerGestureTapActive = false }
            return
        }

        guard
            let handle = backend.createTap(
                options: .listenOnly,
                eventsOfInterest: Self.pointerGestureEventMask,
                callback: { [weak self] type, event -> Unmanaged<CGEvent>? in
                    guard let self = self else {
                        return Unmanaged.passUnretained(event)
                    }
                    return self.handlePointerGestureEvent(type: type, event: event)
                }
            )
        else {
            lock.withLock { state.isPointerGestureTapActive = false }
            return
        }

        let installed: Bool = lock.withLock {
            guard state.isTapActive, state.trackPointerGestures, !state.isPointerGestureTapActive else {
                return false
            }
            state.pointerGestureTapHandle = handle
            state.isPointerGestureTapActive = true
            return true
        }
        if !installed {
            handle.invalidate()
        }
    }

    private func stopPointerGestureTap() {
        let handle: EventTapHandle? = lock.withLock {
            let h = state.pointerGestureTapHandle
            state.pointerGestureTapHandle = nil
            state.isPointerGestureTapActive = false
            return h
        }
        handle?.invalidate()
    }

    private func handlePrimaryEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let handle = lock.withLock { state.primaryTapHandle }
            handle?.setEnabled(true)
            return Unmanaged.passUnretained(event)
        }

        let now = Date().timeIntervalSince1970

        switch type {
        case .keyDown:
            let keyCodeRaw = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if let keyCode = KeyCode(keyCode: keyCodeRaw) {
                let modifiers = ModifierFlags(cgEventFlags: event.flags)
                let keystroke = Keystroke(key: keyCode, modifiers: modifiers)

                let (consumer, observer, typedObserver, secureHandler) = lock.withLock {
                    (
                        state.keyConsumer,
                        state.keyObserver,
                        state.typedStringKeyObserver,
                        state.onSecureInputKeyDown
                    )
                }

                if let consumer = consumer, consumer(keystroke, event) {
                    return nil  // Swallow matched hotkey
                }

                let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                if !isAutorepeat {
                    if isSecureEventInputEnabled() {
                        secureHandler?()
                    } else if observer != nil || typedObserver != nil {
                        let chars = Self.extractUnicodeString(from: event)
                        observer?(keystroke, chars, now)
                        typedObserver?(keystroke, chars, now)
                    }
                }
            }

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let (observer, primaryDownObserver) = lock.withLock {
                (state.mouseClickObserver, state.primaryMouseDownObserver)
            }
            primaryDownObserver?()
            if let observer = observer {
                let button: MouseButtonType
                switch type {
                case .leftMouseDown: button = .left
                case .rightMouseDown: button = .right
                default: button = .other
                }
                let mods = ModifierFlags(cgEventFlags: event.flags)
                let location = event.location
                observer(button, mods, location, now)
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleMouseMoveEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let handle: EventTapHandle? = lock.withLock {
                state.trackMouseMoves ? state.mouseMoveTapHandle : nil
            }
            handle?.setEnabled(true)
            return Unmanaged.passUnretained(event)
        }

        if type == .mouseMoved {
            let observer: MouseMoveObserver? = lock.withLock {
                state.trackMouseMoves ? state.mouseMoveObserver : nil
            }
            observer?(event.location, Date().timeIntervalSince1970)
        }

        return Unmanaged.passUnretained(event)
    }

    private func handlePointerGestureEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let handle: EventTapHandle? = lock.withLock {
                state.trackPointerGestures ? state.pointerGestureTapHandle : nil
            }
            handle?.setEnabled(true)
            return Unmanaged.passUnretained(event)
        }

        let now = Date().timeIntervalSince1970
        let mods = ModifierFlags(cgEventFlags: event.flags)
        let location = event.location

        switch type {
        case .leftMouseDragged:
            let observer: MouseDragObserver? = lock.withLock {
                state.trackPointerGestures ? state.mouseDragObserver : nil
            }
            observer?(.left, mods, location, now)

        case .leftMouseUp:
            let observer: MouseUpObserver? = lock.withLock {
                state.trackPointerGestures ? state.mouseUpObserver : nil
            }
            observer?(.left, mods, location, now)

        case .scrollWheel:
            let observer: ScrollWheelObserver? = lock.withLock {
                state.trackPointerGestures ? state.scrollWheelObserver : nil
            }
            if let observer = observer {
                var deltaY = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                var deltaX = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
                if deltaX == 0 && deltaY == 0 {
                    deltaY = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
                    deltaX = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
                }
                observer(deltaX, deltaY, location, mods, now)
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    private static func extractUnicodeString(from event: CGEvent) -> String? {
        var length: Int = 0
        var buffer = [UniChar](repeating: 0, count: 16)
        event.keyboardGetUnicodeString(
            maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
        guard length > 0 else { return nil }
        return String(utf16CodeUnits: buffer, count: length)
    }
}
