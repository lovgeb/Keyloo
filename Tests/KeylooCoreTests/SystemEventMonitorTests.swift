import CoreGraphics
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class MockEventTapHandle: EventTapHandle {
    let options: CGEventTapOptions
    let eventsOfInterest: CGEventMask
    let callback: (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?

    private(set) var isEnabled: Bool = true
    private(set) var isInvalidated: Bool = false
    private(set) var enableCallCount: Int = 0

    init(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) {
        self.options = options
        self.eventsOfInterest = eventsOfInterest
        self.callback = callback
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            enableCallCount += 1
        }
    }

    func invalidate() {
        isEnabled = false
        isInvalidated = true
    }

    @discardableResult
    func deliver(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard !isInvalidated else { return Unmanaged.passUnretained(event) }
        return callback(type, event)
    }
}

private final class MockEventTapBackend: EventTapBackend {
    var trusted: Bool = true
    var failPrimaryTapCreation: Bool = false
    var failMouseMoveTapCreation: Bool = false

    private(set) var createdTaps: [MockEventTapHandle] = []

    var primaryTaps: [MockEventTapHandle] {
        createdTaps.filter { $0.options == .defaultTap }
    }

    var mouseMoveTaps: [MockEventTapHandle] {
        createdTaps.filter { $0.options == .listenOnly }
    }

    func isAccessibilityTrusted() -> Bool {
        trusted
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        if options == .defaultTap && failPrimaryTapCreation { return nil }
        if options == .listenOnly && failMouseMoveTapCreation { return nil }

        let handle = MockEventTapHandle(
            options: options,
            eventsOfInterest: eventsOfInterest,
            callback: callback
        )
        createdTaps.append(handle)
        return handle
    }
}

final class SystemEventMonitorTests: XCTestCase {
    func testPrimaryEventMaskExcludesMouseMoved() {
        let mouseMovedBit: CGEventMask = 1 << CGEventType.mouseMoved.rawValue
        XCTAssertEqual(SystemEventMonitor.primaryEventMask & mouseMovedBit, 0)
        XCTAssertNotEqual(SystemEventMonitor.primaryEventMask & (1 << CGEventType.keyDown.rawValue), 0)
        XCTAssertNotEqual(SystemEventMonitor.primaryEventMask & (1 << CGEventType.leftMouseDown.rawValue), 0)
        XCTAssertNotEqual(SystemEventMonitor.primaryEventMask & (1 << CGEventType.rightMouseDown.rawValue), 0)
        XCTAssertNotEqual(SystemEventMonitor.primaryEventMask & (1 << CGEventType.otherMouseDown.rawValue), 0)
        XCTAssertEqual(SystemEventMonitor.mouseMoveEventMask, mouseMovedBit)
    }

    func testIdleSessionCreatesOnlyPrimaryTapAndReceivesZeroMouseMoveCallbacks() {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        var mouseMoveCallbackCount = 0
        monitor.mouseMoveObserver = { _, _ in
            mouseMoveCallbackCount += 1
        }

        XCTAssertTrue(monitor.start())
        XCTAssertTrue(monitor.isTapActive)
        XCTAssertFalse(monitor.isMouseMoveTapActive)
        XCTAssertEqual(backend.primaryTaps.count, 1)
        XCTAssertEqual(backend.mouseMoveTaps.count, 0)
        XCTAssertEqual(backend.primaryTaps[0].options, .defaultTap)
        XCTAssertEqual(backend.primaryTaps[0].eventsOfInterest, SystemEventMonitor.primaryEventMask)
        XCTAssertEqual(mouseMoveCallbackCount, 0)
    }

    func testMouseMoveListenOnlyTapActivatesOnDemandAndInvalidatesOnDisable() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        var observedLocations: [CGPoint] = []
        monitor.mouseMoveObserver = { location, _ in
            observedLocations.append(location)
        }

        XCTAssertTrue(monitor.start())
        XCTAssertEqual(backend.mouseMoveTaps.count, 0)

        // Enable tracking (simulates macro start with mouse-wiggle abort enabled)
        monitor.trackMouseMoves = true
        XCTAssertTrue(monitor.isMouseMoveTapActive)
        XCTAssertEqual(backend.mouseMoveTaps.count, 1)

        let mouseTap = try XCTUnwrap(backend.mouseMoveTaps.first)
        XCTAssertEqual(mouseTap.options, .listenOnly)
        XCTAssertEqual(mouseTap.eventsOfInterest, SystemEventMonitor.mouseMoveEventMask)
        XCTAssertFalse(mouseTap.isInvalidated)

        let moveEvent = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil,
                mouseType: .mouseMoved,
                mouseCursorPosition: CGPoint(x: 150, y: 260),
                mouseButton: .left
            )
        )
        let returnedEvent = mouseTap.deliver(type: .mouseMoved, event: moveEvent)
        // Passive tap must never swallow mouseMoved events
        XCTAssertNotNil(returnedEvent)
        XCTAssertEqual(observedLocations.count, 1)
        XCTAssertEqual(observedLocations[0].x, 150, accuracy: 0.5)
        XCTAssertEqual(observedLocations[0].y, 260, accuracy: 0.5)

        // Disable tracking (simulates macro stop or preference toggle off)
        monitor.trackMouseMoves = false
        XCTAssertFalse(monitor.isMouseMoveTapActive)
        XCTAssertTrue(mouseTap.isInvalidated)

        // Primary tap remains active and unaffected
        XCTAssertTrue(monitor.isTapActive)
        XCTAssertFalse(backend.primaryTaps[0].isInvalidated)
    }

    func testStopInvalidatesBothPrimaryAndMouseMoveTaps() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        XCTAssertTrue(monitor.start())
        monitor.trackMouseMoves = true
        XCTAssertTrue(monitor.isTapActive)
        XCTAssertTrue(monitor.isMouseMoveTapActive)

        let primaryTap = try XCTUnwrap(backend.primaryTaps.first)
        let mouseTap = try XCTUnwrap(backend.mouseMoveTaps.first)

        monitor.stop()
        XCTAssertFalse(monitor.isTapActive)
        XCTAssertFalse(monitor.isMouseMoveTapActive)
        XCTAssertTrue(primaryTap.isInvalidated)
        XCTAssertTrue(mouseTap.isInvalidated)
    }

    func testDoesNotCreateMouseMoveTapWithoutAccessibilityPermission() {
        let backend = MockEventTapBackend()
        backend.trusted = false
        let monitor = SystemEventMonitor(backend: backend)

        XCTAssertFalse(monitor.start())
        monitor.trackMouseMoves = true
        XCTAssertFalse(monitor.isTapActive)
        XCTAssertFalse(monitor.isMouseMoveTapActive)
        XCTAssertTrue(backend.createdTaps.isEmpty)

        // Once trusted and started, pending trackMouseMoves activates both taps
        backend.trusted = true
        XCTAssertTrue(monitor.start())
        XCTAssertTrue(monitor.isTapActive)
        XCTAssertTrue(monitor.isMouseMoveTapActive)
        XCTAssertEqual(backend.primaryTaps.count, 1)
        XCTAssertEqual(backend.mouseMoveTaps.count, 1)
    }

    func testMouseMoveTapRecoversFromTapDisabledByTimeoutWithoutAffectingPrimaryTap() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        XCTAssertTrue(monitor.start())
        monitor.trackMouseMoves = true

        let primaryTap = try XCTUnwrap(backend.primaryTaps.first)
        let mouseTap = try XCTUnwrap(backend.mouseMoveTaps.first)
        let dummyEvent = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil,
                mouseType: .mouseMoved,
                mouseCursorPosition: .zero,
                mouseButton: .left
            )
        )

        mouseTap.setEnabled(false)
        let returned = mouseTap.deliver(type: .tapDisabledByTimeout, event: dummyEvent)
        XCTAssertNotNil(returned)
        XCTAssertTrue(mouseTap.isEnabled)
        XCTAssertEqual(mouseTap.enableCallCount, 1)
        XCTAssertEqual(primaryTap.enableCallCount, 0)
    }

    func testPrimaryHotkeyConsumptionContinuesUninterruptedAcrossMouseTapLifecycle() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        var consumedHotkeys: [Keystroke] = []
        monitor.keyConsumer = { keystroke, _ in
            if keystroke.key == .space {
                consumedHotkeys.append(keystroke)
                return true
            }
            return false
        }

        XCTAssertTrue(monitor.start())
        let primaryTap = try XCTUnwrap(backend.primaryTaps.first)
        let spaceEvent = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: KeyCode.space.virtualKeyCode, keyDown: true)
        )

        // Before mouse tap starts
        XCTAssertNil(primaryTap.deliver(type: .keyDown, event: spaceEvent))
        // While mouse tap is active
        monitor.trackMouseMoves = true
        XCTAssertTrue(monitor.isMouseMoveTapActive)
        XCTAssertNil(primaryTap.deliver(type: .keyDown, event: spaceEvent))
        // After mouse tap stops
        monitor.trackMouseMoves = false
        XCTAssertFalse(monitor.isMouseMoveTapActive)
        XCTAssertNil(primaryTap.deliver(type: .keyDown, event: spaceEvent))

        XCTAssertEqual(consumedHotkeys.count, 3)
    }

    func testMouseWiggleAbortTriggersThroughPassiveTap() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)
        let detector = MouseWiggleDetector()

        var aborted = false
        monitor.mouseMoveObserver = { location, timestamp in
            if detector.recordMousePoint(location, timestamp: timestamp) {
                aborted = true
            }
        }

        XCTAssertTrue(monitor.start())
        monitor.trackMouseMoves = true
        let mouseTap = try XCTUnwrap(backend.mouseMoveTaps.first)

        // Feed rapid back-and-forth horizontal movements exceeding minimumSegmentDX (25pt)
        let xs: [CGFloat] = [100, 160, 100, 160, 100, 160]
        for x in xs {
            let moveEvent = try XCTUnwrap(
                CGEvent(
                    mouseEventSource: nil,
                    mouseType: .mouseMoved,
                    mouseCursorPosition: CGPoint(x: x, y: 200),
                    mouseButton: .left
                )
            )
            XCTAssertNotNil(mouseTap.deliver(type: .mouseMoved, event: moveEvent))
        }

        XCTAssertTrue(aborted)
    }

    func testEventTapRunLoopExecutesCallbacksWhileMainThreadIsBlocked() {
        let tapLoop = EventTapRunLoop(name: "test.event-tap.background")
        XCTAssertTrue(tapLoop.isRunning)

        let mainBlocked = DispatchSemaphore(value: 0)
        let callbackFinished = DispatchSemaphore(value: 0)
        var executedOnMainThread = true

        DispatchQueue.global(qos: .userInitiated).async {
            _ = mainBlocked.wait(timeout: .now() + 2.0)
            tapLoop.performSync {
                executedOnMainThread = Thread.isMainThread
                callbackFinished.signal()
            }
        }

        // Signal that the main thread is now blocked and wait for the background run loop to complete.
        mainBlocked.signal()
        let result = callbackFinished.wait(timeout: .now() + 1.0)
        XCTAssertEqual(
            result, .success, "Background EventTapRunLoop must execute even while the main thread is blocked")
        XCTAssertFalse(executedOnMainThread, "EventTapRunLoop callback must not execute on the main thread")

        tapLoop.stop()
        XCTAssertFalse(tapLoop.isRunning)
    }

    func testPointerGestureTapActivatesOnDemandAndDeliversDragUpAndScroll() throws {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        var draggedPoints: [CGPoint] = []
        var upPoints: [CGPoint] = []
        var scrollDeltas: [(Double, Double)] = []

        monitor.mouseDragObserver = { _, _, location, _ in
            draggedPoints.append(location)
        }
        monitor.mouseUpObserver = { _, _, location, _ in
            upPoints.append(location)
        }
        monitor.scrollWheelObserver = { dx, dy, _, _, _ in
            scrollDeltas.append((dx, dy))
        }

        XCTAssertTrue(monitor.start())
        XCTAssertFalse(monitor.isPointerGestureTapActive)

        monitor.trackPointerGestures = true
        XCTAssertTrue(monitor.isPointerGestureTapActive)

        let gestureTap = try XCTUnwrap(
            backend.createdTaps.first { $0.eventsOfInterest == SystemEventMonitor.pointerGestureEventMask }
        )
        XCTAssertEqual(gestureTap.options, .listenOnly)

        let dragEvent = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseDragged,
                mouseCursorPosition: CGPoint(x: 120, y: 240),
                mouseButton: .left
            )
        )
        XCTAssertNotNil(gestureTap.deliver(type: .leftMouseDragged, event: dragEvent))

        let upEvent = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseUp,
                mouseCursorPosition: CGPoint(x: 180, y: 260),
                mouseButton: .left
            )
        )
        XCTAssertNotNil(gestureTap.deliver(type: .leftMouseUp, event: upEvent))

        let scrollEvent = try XCTUnwrap(
            CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 2,
                wheel1: -12,
                wheel2: 4,
                wheel3: 0
            )
        )
        XCTAssertNotNil(gestureTap.deliver(type: .scrollWheel, event: scrollEvent))

        XCTAssertEqual(draggedPoints.count, 1)
        XCTAssertEqual(draggedPoints[0].x, 120, accuracy: 0.5)
        XCTAssertEqual(upPoints.count, 1)
        XCTAssertEqual(upPoints[0].x, 180, accuracy: 0.5)
        XCTAssertEqual(scrollDeltas.count, 1)
        XCTAssertEqual(scrollDeltas[0].1, -12, accuracy: 0.5)

        monitor.trackPointerGestures = false
        XCTAssertFalse(monitor.isPointerGestureTapActive)
        XCTAssertTrue(gestureTap.isInvalidated)
    }

    func testRepeatedStartToggleAndStopLifecycleCleansUpHandles() {
        let backend = MockEventTapBackend()
        let monitor = SystemEventMonitor(backend: backend)

        for _ in 0..<10 {
            XCTAssertTrue(monitor.start())
            monitor.trackMouseMoves = true
            monitor.trackPointerGestures = true
            XCTAssertTrue(monitor.isTapActive)
            XCTAssertTrue(monitor.isMouseMoveTapActive)
            XCTAssertTrue(monitor.isPointerGestureTapActive)

            monitor.trackMouseMoves = false
            monitor.trackPointerGestures = false
            XCTAssertFalse(monitor.isMouseMoveTapActive)
            XCTAssertFalse(monitor.isPointerGestureTapActive)

            monitor.stop()
            XCTAssertFalse(monitor.isTapActive)
        }

        XCTAssertTrue(
            backend.createdTaps.allSatisfy(\.isInvalidated), "All tap handles must be invalidated after stop()")
    }

    func testMouseWiggleDetectorConcurrentAccess() {
        let detector = MouseWiggleDetector()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "test.wiggle.concurrent", attributes: .concurrent)

        for i in 0..<200 {
            group.enter()
            queue.async {
                let x: CGFloat = (i % 2 == 0) ? 100 : 180
                _ = detector.recordMousePoint(CGPoint(x: x, y: 200), timestamp: 100.0 + Double(i) * 0.01)
                if i % 25 == 0 {
                    detector.reset()
                }
                group.leave()
            }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 5.0), .success)
    }

    func testSecureEventInputSuppressesKeyObserverWhileAllowingKeyConsumer() throws {
        final class LockedBool: @unchecked Sendable {
            private let lock = NSLock()
            private var _value: Bool

            init(_ value: Bool) {
                self._value = value
            }

            var value: Bool {
                get { lock.withLock { _value } }
                set { lock.withLock { _value = newValue } }
            }
        }

        let backend = MockEventTapBackend()
        let isSecureInput = LockedBool(true)
        let monitor = SystemEventMonitor(
            backend: backend,
            isSecureEventInputEnabled: { isSecureInput.value }
        )

        var observedKeys: [KeyCode] = []
        var consumedKeys: [KeyCode] = []
        monitor.keyObserver = { keystroke, _, _ in
            observedKeys.append(keystroke.key)
        }
        monitor.keyConsumer = { keystroke, _ in
            if keystroke.key == .escape {
                consumedKeys.append(keystroke.key)
                return true
            }
            return false
        }

        XCTAssertTrue(monitor.start())
        let primaryTap = try XCTUnwrap(backend.primaryTaps.first)

        let passwordKey = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: KeyCode.p.virtualKeyCode, keyDown: true)
        )
        XCTAssertNotNil(primaryTap.deliver(type: .keyDown, event: passwordKey))
        XCTAssertTrue(observedKeys.isEmpty, "keyObserver must not be invoked when Secure Event Input is enabled")

        let hotkeyEvent = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: KeyCode.escape.virtualKeyCode, keyDown: true)
        )
        XCTAssertNil(primaryTap.deliver(type: .keyDown, event: hotkeyEvent))
        XCTAssertEqual(consumedKeys, [.escape])

        isSecureInput.value = false
        let normalKey = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: KeyCode.a.virtualKeyCode, keyDown: true)
        )
        XCTAssertNotNil(primaryTap.deliver(type: .keyDown, event: normalKey))
        XCTAssertEqual(observedKeys, [.a])
    }
}
