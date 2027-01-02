import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Bool = false

    var value: Bool {
        lock.withLock { _value }
    }

    func set(_ newValue: Bool = true) {
        lock.withLock { _value = newValue }
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Int = 0

    var value: Int {
        lock.withLock { _value }
    }

    @discardableResult
    func increment() -> Int {
        lock.withLock {
            _value += 1
            return _value
        }
    }
}

final class MacroRecorderTests: XCTestCase {
    private let notesApp = AppReference(bundleID: "com.apple.Notes", name: "Notes")
    private let keylooApp = AppReference(bundleID: "app.keyloo.Keyloo", name: "Keyloo")

    @MainActor
    private func waitUntil(
        timeoutSeconds: TimeInterval = 2.0,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }

    @MainActor
    func testMouseClickObserverReturnsUnder1msDuringSlowRecordingInspection() async {
        let notesApp = self.notesApp
        let inspectionFinished = LockedFlag()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            Thread.sleep(forTimeInterval: 0.15)
            defer { inspectionFinished.set() }
            return AXInspectResult(
                app: notesApp,
                windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                elementTarget: AXElementTarget(role: "AXButton", title: "Save")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        let start = DispatchTime.now().uptimeNanoseconds
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 120, y: 240), 10.0)
        let elapsedSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0

        XCTAssertLessThan(
            elapsedSeconds,
            0.001,
            "mouseClickObserver should return in under 1 ms when AX inspection sleeps for 150 ms "
                + "(took \(elapsedSeconds * 1000) ms)"
        )

        let captured = await waitUntil { inspectionFinished.value && recorder.liveActions.count == 1 }
        XCTAssertTrue(captured, "Expected delayed click inspection to append recorded event")

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 1)
        if case .systemClick(let button, let count, _, let strategy, let target, _, _, _) = result.actions[0].kind {
            XCTAssertEqual(button, .left)
            XCTAssertEqual(count, 1)
            XCTAssertEqual(strategy, .element)
            XCTAssertEqual(target?.title, "Save")
        } else {
            XCTFail("Expected systemClick action, got \(result.actions[0].kind)")
        }
    }

    @MainActor
    func testMouseClickObserverReturnsUnder1msDuringSlowElementPicking() async {
        let notesApp = self.notesApp
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            Thread.sleep(forTimeInterval: 0.15)
            return AXInspectResult(
                app: notesApp,
                windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                elementTarget: AXElementTarget(role: "AXButton", title: "Confirm")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        var pickedKind: MacroActionKind?
        var callbackCount = 0
        recorder.startElementPicking { kind in
            callbackCount += 1
            pickedKind = kind
        }

        let start = DispatchTime.now().uptimeNanoseconds
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 50, y: 60), 20.0)
        let elapsedSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0

        XCTAssertLessThan(
            elapsedSeconds,
            0.001,
            "Element picking mouseClickObserver should return in under 1 ms when AX inspection sleeps for 150 ms "
                + "(took \(elapsedSeconds * 1000) ms)"
        )

        let completed = await waitUntil { callbackCount == 1 }
        XCTAssertTrue(completed, "Expected element picking completion to be invoked")
        XCTAssertFalse(recorder.isPickingElement)

        if case .systemClick(_, _, _, let strategy, let target, _, let screenPoint, _) = pickedKind {
            XCTAssertEqual(strategy, .element)
            XCTAssertEqual(target?.title, "Confirm")
            XCTAssertEqual(screenPoint, CodablePoint(x: 50, y: 60))
        } else {
            XCTFail("Expected systemClick kind, got \(String(describing: pickedKind))")
        }
    }

    @MainActor
    func testDelayedClickInspectionPreservesChronologicalOrderWithKeystrokes() async {
        let notesApp = self.notesApp
        let inspectionStarted = LockedFlag()
        let allowInspectionToFinish = DispatchSemaphore(value: 0)
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            inspectionStarted.set()
            _ = allowInspectionToFinish.wait(timeout: .now() + 2.0)
            return AXInspectResult(
                app: notesApp,
                windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                elementTarget: AXElementTarget(role: "AXTextField", title: "Editor")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        // Fire click at t = 100.0 while inspection is blocked on the serial queue.
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 100, y: 120), 100.0)
        let started = await waitUntil { inspectionStarted.value }
        XCTAssertTrue(started)

        // Fire keystrokes at t = 100.1 and t = 100.2 that arrive on MainActor before the click finishes.
        monitor.keyObserver?(Keystroke(key: .a), "a", 100.1)
        monitor.keyObserver?(Keystroke(key: .b), "b", 100.2)

        let keysRecorded = await waitUntil { recorder.liveActions.count == 1 }
        XCTAssertTrue(keysRecorded, "Expected keystrokes to be recorded before delayed click completes")

        // Release the delayed click inspection.
        allowInspectionToFinish.signal()

        let allRecorded = await waitUntil { recorder.liveActions.count == 2 }
        XCTAssertTrue(allRecorded, "Expected delayed click to be inserted into rawEvents")

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 2)
        if case .systemClick(_, _, _, _, let target, _, _, _) = result.actions[0].kind {
            XCTAssertEqual(target?.title, "Editor")
        } else {
            XCTFail("Expected click action first, got \(result.actions[0].kind)")
        }
        XCTAssertEqual(result.actions[1].kind, .typedText(text: "ab"))
    }

    @MainActor
    func testStopRecordingDiscardsInFlightClickInspection() async {
        let notesApp = self.notesApp
        let inspectionStarted = LockedFlag()
        let inspectionFinished = LockedFlag()
        let allowInspectionToFinish = DispatchSemaphore(value: 0)
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            inspectionStarted.set()
            _ = allowInspectionToFinish.wait(timeout: .now() + 2.0)
            defer { inspectionFinished.set() }
            return AXInspectResult(
                app: notesApp,
                elementTarget: AXElementTarget(role: "AXButton", title: "Stale")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        monitor.mouseClickObserver?(.left, [], CGPoint(x: 40, y: 40), 200.0)
        let started = await waitUntil { inspectionStarted.value }
        XCTAssertTrue(started)

        let firstResult = recorder.stopRecording()
        XCTAssertTrue(firstResult.actions.isEmpty)

        // Start a new recording session to verify stale events from the previous session cannot leak in.
        recorder.startRecording()
        allowInspectionToFinish.signal()

        let finished = await waitUntil { inspectionFinished.value }
        XCTAssertTrue(finished)
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertTrue(recorder.liveActions.isEmpty)
        _ = recorder.stopRecording()
    }

    @MainActor
    func testStopElementPickingDiscardsInFlightInspection() async {
        let notesApp = self.notesApp
        let inspectionStarted = LockedFlag()
        let inspectionFinished = LockedFlag()
        let allowInspectionToFinish = DispatchSemaphore(value: 0)
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            inspectionStarted.set()
            _ = allowInspectionToFinish.wait(timeout: .now() + 2.0)
            defer { inspectionFinished.set() }
            return AXInspectResult(
                app: notesApp,
                elementTarget: AXElementTarget(role: "AXButton", title: "StalePick")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        var callbackCount = 0
        recorder.startElementPicking { _ in
            callbackCount += 1
        }

        monitor.mouseClickObserver?(.left, [], CGPoint(x: 30, y: 30), 300.0)
        let started = await waitUntil { inspectionStarted.value }
        XCTAssertTrue(started)

        recorder.stopElementPicking()
        allowInspectionToFinish.signal()

        let finished = await waitUntil { inspectionFinished.value }
        XCTAssertTrue(finished)
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(
            callbackCount, 0, "Stale picking inspection should not invoke completion after stopElementPicking()")
        XCTAssertFalse(recorder.isPickingElement)
    }

    @MainActor
    func testRapidClicksDuringElementPickingInvokeCompletionOnlyOnce() async {
        let notesApp = self.notesApp
        let firstStarted = LockedFlag()
        let completedInspections = LockedCounter()
        let allowFirstToFinish = DispatchSemaphore(value: 0)
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { point in
            if point.x < 50 {
                firstStarted.set()
                _ = allowFirstToFinish.wait(timeout: .now() + 2.0)
            }
            defer { completedInspections.increment() }
            return AXInspectResult(
                app: notesApp,
                elementTarget: AXElementTarget(role: "AXButton", title: point.x < 50 ? "First" : "Second")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        var receivedKinds: [MacroActionKind?] = []
        recorder.startElementPicking { kind in
            receivedKinds.append(kind)
        }

        // Enqueue two rapid clicks before the first inspection completes.
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 10, y: 10), 400.0)
        let started = await waitUntil { firstStarted.value }
        XCTAssertTrue(started)
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 200, y: 200), 400.01)

        allowFirstToFinish.signal()

        let bothInspected = await waitUntil { completedInspections.value == 2 }
        XCTAssertTrue(bothInspected)
        try? await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(receivedKinds.count, 1, "Rapid clicks during element picking should invoke completion only once")
        XCTAssertFalse(recorder.isPickingElement)
        if case .systemClick(_, _, _, _, let target, _, let screenPoint, _) = receivedKinds[0] {
            XCTAssertEqual(target?.title, "First")
            XCTAssertEqual(screenPoint, CodablePoint(x: 10, y: 10))
        } else {
            XCTFail("Expected first click action, got \(String(describing: receivedKinds[0]))")
        }
    }

    @MainActor
    func testElementPickingIgnoresIgnoredBundleIDAndRemainsActive() async {
        let keylooApp = self.keylooApp
        let notesApp = self.notesApp
        let inspectedCount = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { point in
            defer { inspectedCount.increment() }
            if point.x < 50 {
                return AXInspectResult(
                    app: keylooApp,
                    elementTarget: AXElementTarget(role: "AXButton", title: "KeylooButton")
                )
            }
            return AXInspectResult(
                app: notesApp,
                elementTarget: AXElementTarget(role: "AXButton", title: "NotesButton")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        var receivedKinds: [MacroActionKind?] = []
        recorder.startElementPicking { kind in
            receivedKinds.append(kind)
        }

        // First click hits Keyloo itself and must be ignored.
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 10, y: 10), 500.0)
        let firstInspected = await waitUntil { inspectedCount.value == 1 }
        XCTAssertTrue(firstInspected)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(receivedKinds.isEmpty)
        XCTAssertTrue(recorder.isPickingElement)

        // Second click hits Notes and should complete picking.
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 100, y: 100), 501.0)
        let completed = await waitUntil { receivedKinds.count == 1 }
        XCTAssertTrue(completed)
        XCTAssertFalse(recorder.isPickingElement)
        if case .systemClick(_, _, _, _, let target, _, _, _) = receivedKinds[0] {
            XCTAssertEqual(target?.title, "NotesButton")
        } else {
            XCTFail("Expected NotesButton click, got \(String(describing: receivedKinds[0]))")
        }
    }

    @MainActor
    func testLiveActionCountTracksIncrementalUpdatesAndResetsOnStop() async {
        let notesApp = self.notesApp
        let inspectedCount = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(elementInspector: { _ in
            defer { inspectedCount.increment() }
            return AXInspectResult(
                app: notesApp,
                windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                elementTarget: AXElementTarget(role: "AXButton", title: "OK")
            )
        })
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        var publishedCounts: [Int] = []
        let cancellable = recorder.$liveActionCount.sink { count in
            publishedCounts.append(count)
        }
        defer { cancellable.cancel() }

        recorder.startRecording()
        XCTAssertEqual(recorder.liveActionCount, 0)

        // First printable keystroke increments liveActionCount to 1; second coalesces without publishing again.
        monitor.keyObserver?(Keystroke(key: .h), "h", 600.0)
        let typedFirst = await waitUntil { recorder.liveActionCount == 1 }
        XCTAssertTrue(typedFirst)

        monitor.keyObserver?(Keystroke(key: .i), "i", 600.1)
        // Two Backspaces empty the active text buffer and decrement liveActionCount back to 0.
        monitor.keyObserver?(Keystroke(key: .delete), nil, 600.2)
        monitor.keyObserver?(Keystroke(key: .delete), nil, 600.3)
        let emptied = await waitUntil { recorder.liveActionCount == 0 }
        XCTAssertTrue(emptied)

        // Rapid double-click increments liveActionCount to 1 on first click and collapses the second
        // without incrementing.
        monitor.mouseClickObserver?(.left, [], CGPoint(x: 100, y: 100), 601.0)
        let firstClickRecorded = await waitUntil { recorder.liveActionCount == 1 }
        XCTAssertTrue(firstClickRecorded)

        monitor.mouseClickObserver?(.left, [], CGPoint(x: 101, y: 100), 601.1)
        let secondClickInspected = await waitUntil { inspectedCount.value == 2 }
        XCTAssertTrue(secondClickInspected)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(recorder.liveActionCount, 1)

        let result = recorder.stopRecording()
        XCTAssertEqual(recorder.liveActionCount, 0)
        XCTAssertEqual(result.actions.count, 1)
        if case .systemClick(_, let clickCount, _, _, let target, _, _, _) = result.actions[0].kind {
            XCTAssertEqual(clickCount, 2)
            XCTAssertEqual(target?.title, "OK")
        } else {
            XCTFail("Expected collapsed double-click action, got \(result.actions[0].kind)")
        }

        // Published values should reflect only genuine count transitions with no duplicate consecutive values.
        XCTAssertEqual(publishedCounts, [0, 1, 0, 1, 0])
    }

    @MainActor
    func testSecureFieldCheckerBlocksKeystrokesAndReturnsUnder1msDuringSlowInspection() async {
        let isSecure = LockedFlag()
        isSecure.set(true)
        let inspectionCount = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in AXInspectResult() },
            secureFieldChecker: {
                Thread.sleep(forTimeInterval: 0.15)
                inspectionCount.increment()
                return isSecure.value
            }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        let start = DispatchTime.now().uptimeNanoseconds
        monitor.keyObserver?(Keystroke(key: .p), "p", 700.0)
        let elapsedSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0

        XCTAssertLessThan(
            elapsedSeconds,
            0.001,
            "keyObserver should return in under 1 ms when secureFieldChecker sleeps for 150 ms "
                + "(took \(elapsedSeconds * 1000) ms)"
        )

        let secureChecked = await waitUntil { inspectionCount.value == 1 }
        XCTAssertTrue(secureChecked)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(recorder.liveActions.isEmpty, "Keystrokes in a secure text field must not be recorded")

        // Once focus leaves the secure field, normal keystrokes are recorded
        isSecure.set(false)
        monitor.keyObserver?(Keystroke(key: .o), "o", 700.5)
        monitor.keyObserver?(Keystroke(key: .k), "k", 700.6)

        let recordedNormal = await waitUntil { recorder.liveActionCount == 1 && inspectionCount.value == 3 }
        XCTAssertTrue(recordedNormal)

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 1)
        XCTAssertEqual(result.actions[0].kind, .typedText(text: "ok"))
    }

    @MainActor
    func testRapidKeystrokesDuringSlowSecureFieldCheckDoNotLeakWhenFocusLeavesMidFlight() async {
        let isSecure = LockedFlag()
        isSecure.set(true)
        let firstInspectionStarted = LockedFlag()
        let allowFirstInspectionToFinish = DispatchSemaphore(value: 0)
        let inspectionCount = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in AXInspectResult() },
            secureFieldChecker: {
                let count = inspectionCount.increment()
                if count == 1 {
                    firstInspectionStarted.set()
                    _ = allowFirstInspectionToFinish.wait(timeout: .now() + 2.0)
                    return true
                }
                return isSecure.value
            }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        // Emit rapid password keystrokes while the first async inspection is blocked on keyInspectionQueue.
        monitor.keyObserver?(Keystroke(key: .s), "s", 710.00)
        let started = await waitUntil { firstInspectionStarted.value }
        XCTAssertTrue(started)

        monitor.keyObserver?(Keystroke(key: .e), "e", 710.02)
        monitor.keyObserver?(Keystroke(key: .c), "c", 710.04)
        monitor.keyObserver?(Keystroke(key: .r), "r", 710.06)
        monitor.keyObserver?(Keystroke(key: .e), "e", 710.08)
        monitor.keyObserver?(Keystroke(key: .t), "t", 710.10)
        monitor.keyObserver?(Keystroke(key: .return), "\r", 710.12)

        // Focus leaves the password field before queued keystrokes run on keyInspectionQueue.
        isSecure.set(false)
        allowFirstInspectionToFinish.signal()

        // Wait briefly for queued blocks to drain, then verify zero password characters leaked.
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertTrue(
            recorder.liveActions.isEmpty,
            "Queued password keystrokes must not leak when focus leaves before inspection finishes"
        )
        XCTAssertEqual(
            inspectionCount.value,
            1,
            "Pending queued keystrokes should be invalidated without re-evaluating secureFieldChecker"
        )

        // Subsequent normal keystrokes after the secure burst finishes should still be recorded.
        monitor.keyObserver?(Keystroke(key: .o), "o", 711.0)
        monitor.keyObserver?(Keystroke(key: .k), "k", 711.1)
        let recordedNormal = await waitUntil { recorder.liveActions.first?.kind == .typedText(text: "ok") }
        XCTAssertTrue(recordedNormal)

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 1)
        XCTAssertEqual(result.actions[0].kind, .typedText(text: "ok"))
    }

    @MainActor
    func testSynchronousSecureEventInputAndFocusCacheDropPasswordKeystrokesUnder1ms() async {
        let clock = LockedClock(initial: 1_000.0)
        let secureEventInput = LockedFlag()
        let axBackend = MockAXFocusObserverBackend()
        let focusMonitor = SecureFieldFocusMonitor(
            backend: axBackend,
            postSecureTransitionWindow: 0.15,
            nowProvider: { clock.now }
        )
        let fallbackCalls = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in AXInspectResult() },
            secureFieldChecker: {
                fallbackCalls.increment()
                return false
            },
            secureFocusMonitor: focusMonitor,
            isSecureEventInputEnabled: { secureEventInput.value }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        let refreshQueue = DispatchQueue(label: "test.secureFocus.refresh")
        focusMonitor.updateFrontmostApplication(pid: 4242, refreshQueue: refreshQueue)
        let handle = axBackend.latestHandle(for: 4242)
        XCTAssertNotNil(handle)

        // 1. AXObserver reports secure text field focused -> keystrokes dropped synchronously in < 1 ms.
        handle?.emit(isSecure: true)
        let start = DispatchTime.now().uptimeNanoseconds
        monitor.keyObserver?(Keystroke(key: .p), "p", 720.00)
        monitor.keyObserver?(Keystroke(key: .w), "w", 720.01)
        monitor.keyObserver?(Keystroke(key: .d), "d", 720.02)
        let elapsedSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0
        XCTAssertLessThan(elapsedSeconds, 0.001)

        // 2. Focus leaves secure field; keystrokes inside the 0.15s transition window are still dropped.
        handle?.emit(isSecure: false)
        clock.advance(by: 0.05)
        monitor.keyObserver?(Keystroke(key: .x), "x", 720.07)

        // 3. After the transition window expires, normal typing is recorded.
        clock.advance(by: 0.20)
        monitor.keyObserver?(Keystroke(key: .h), "h", 720.30)
        monitor.keyObserver?(Keystroke(key: .i), "i", 720.31)
        let recorded = await waitUntil {
            fallbackCalls.value == 2 && recorder.liveActions.first?.kind == .typedText(text: "hi")
        }
        XCTAssertTrue(recorded)

        // 4. Synchronous Carbon Secure Event Input drops keystrokes immediately without calling fallback.
        let callsBeforeSecureInput = fallbackCalls.value
        secureEventInput.set(true)
        monitor.keyObserver?(Keystroke(key: .z), "z", 720.40)
        secureEventInput.set(false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(fallbackCalls.value, callsBeforeSecureInput)

        // 5. App termination cleanly invalidates the active AXObserver handle.
        focusMonitor.handleApplicationTerminated(pid: 4242)
        XCTAssertTrue(handle?.isInvalidated ?? false)

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 1)
        XCTAssertEqual(result.actions[0].kind, .typedText(text: "hi"))
    }

    @MainActor
    func testFocusCacheSelfHealsWhenAppFailsToEmitBlurNotification() async {
        let clock = LockedClock(initial: 2_000.0)
        let axBackend = MockAXFocusObserverBackend()
        axBackend.focusedElementIsSecure = true
        let focusMonitor = SecureFieldFocusMonitor(
            backend: axBackend,
            postSecureTransitionWindow: 0.15,
            nowProvider: { clock.now }
        )
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in AXInspectResult() },
            secureFieldChecker: { false },
            secureFocusMonitor: focusMonitor,
            isSecureEventInputEnabled: { false }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        let refreshQueue = DispatchQueue(label: "test.secureFocus.selfHeal")
        focusMonitor.updateFrontmostApplication(pid: 5150, refreshQueue: refreshQueue)
        let handle = axBackend.latestHandle(for: 5150)
        XCTAssertNotNil(handle)

        // App notifies focus entered password field, then focus moves away without emitting a blur notification.
        handle?.emit(isSecure: true)
        monitor.keyObserver?(Keystroke(key: .p), "p", 730.00)

        axBackend.focusedElementIsSecure = false
        // Pressing Tab drops the Tab keystroke and triggers async verification that clears the stale secure flag.
        monitor.keyObserver?(Keystroke(key: .tab), "\t", 730.05)

        let cleared = await waitUntil { !focusMonitor.isSecureFieldFocused }
        XCTAssertTrue(cleared, "Expected Tab navigation to re-verify and clear stale secure focus state")

        monitor.keyObserver?(Keystroke(key: .o), "o", 730.20)
        monitor.keyObserver?(Keystroke(key: .k), "k", 730.21)
        let recorded = await waitUntil { recorder.liveActions.first?.kind == .typedText(text: "ok") }
        XCTAssertTrue(recorded)

        let result = recorder.stopRecording()
        XCTAssertEqual(result.actions.count, 1)
        XCTAssertEqual(result.actions[0].kind, .typedText(text: "ok"))
        XCTAssertTrue(handle?.isInvalidated ?? false)
    }

    func testSecureTextFieldGuardWithMockAXAttributeProvider() {
        let provider = MockSecureFieldProvider()

        // 1. Focused element with AXSecureTextField subrole -> true
        let secureSubroleNode = MockSecureFieldElement(attributes: [
            kAXRoleAttribute: kAXTextFieldRole as NSString,
            kAXSubroleAttribute: kAXSecureTextFieldSubrole as NSString
        ])
        XCTAssertTrue(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: MockSecureFieldElement(focused: secureSubroleNode),
                provider: provider,
                isSecureEventInputEnabled: { false }
            )
        )

        // 2. Focused element with AXSecureTextField role -> true
        let secureRoleNode = MockSecureFieldElement(attributes: [
            kAXRoleAttribute: kAXSecureTextFieldSubrole as NSString
        ])
        XCTAssertTrue(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: MockSecureFieldElement(focused: secureRoleNode),
                provider: provider,
                isSecureEventInputEnabled: { false }
            )
        )

        // 3. Normal text field -> false
        let normalTextField = MockSecureFieldElement(attributes: [
            kAXRoleAttribute: kAXTextFieldRole as NSString
        ])
        XCTAssertFalse(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: MockSecureFieldElement(focused: normalTextField),
                provider: provider,
                isSecureEventInputEnabled: { false }
            )
        )

        // 4. Nil focused element (AX IPC failure) -> fails open (false)
        XCTAssertFalse(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: MockSecureFieldElement(focused: nil),
                provider: provider,
                isSecureEventInputEnabled: { false }
            )
        )

        // 5. IsSecureEventInputEnabled() == true always blocks even if AX IPC returns nil
        XCTAssertTrue(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: MockSecureFieldElement(focused: nil),
                provider: provider,
                isSecureEventInputEnabled: { true }
            )
        )
    }

    @MainActor
    func testStopRecordingTrimsTrailingDoubleEscapeAndPreservesSingleEscape() async {
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in AXInspectResult() },
            secureFieldChecker: { false }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)

        // Case 1: discardTrailingEscape = true trims 1 trailing plain Escape within 0.45s
        recorder.startRecording()
        monitor.keyObserver?(Keystroke(key: .a), "a", 800.0)
        monitor.keyObserver?(Keystroke(key: .escape), "\u{1B}", 800.5)
        let ready1 = await waitUntil { recorder.liveActionCount == 2 }
        XCTAssertTrue(ready1)

        let res1 = recorder.stopRecording(discardTrailingEscape: true, referenceTimestamp: 800.7)
        XCTAssertEqual(res1.actions.count, 1)
        XCTAssertEqual(res1.actions[0].kind, .typedText(text: "a"))

        // Case 2: Trailing double-Escape pair within 0.45s is trimmed even when discardTrailingEscape == false
        recorder.startRecording()
        monitor.keyObserver?(Keystroke(key: .b), "b", 810.0)
        monitor.keyObserver?(Keystroke(key: .escape), "\u{1B}", 810.4)
        monitor.keyObserver?(Keystroke(key: .escape), "\u{1B}", 810.6)
        let ready2 = await waitUntil { recorder.liveActionCount == 3 }
        XCTAssertTrue(ready2)

        let res2 = recorder.stopRecording(discardTrailingEscape: false, referenceTimestamp: 810.7)
        XCTAssertEqual(res2.actions.count, 1)
        XCTAssertEqual(res2.actions[0].kind, .typedText(text: "b"))

        // Case 3: Single intentional Escape with discardTrailingEscape == false is preserved
        recorder.startRecording()
        monitor.keyObserver?(Keystroke(key: .c), "c", 820.0)
        monitor.keyObserver?(Keystroke(key: .escape), "\u{1B}", 820.5)
        let ready3 = await waitUntil { recorder.liveActionCount == 2 }
        XCTAssertTrue(ready3)

        let res3 = recorder.stopRecording(discardTrailingEscape: false, referenceTimestamp: 820.7)
        XCTAssertEqual(res3.actions.count, 2)
        XCTAssertEqual(res3.actions[0].kind, .typedText(text: "c"))
        XCTAssertEqual(res3.actions[1].kind, .systemKeystroke(Keystroke(key: .escape)))
    }

    @MainActor
    func testCheckpointedOutOfOrderDelayedClicksMatchBatchReduce() async {
        let notesApp = self.notesApp
        let clickInspected = LockedCounter()
        let monitor = SystemEventMonitor()
        let recorder = MacroRecorder(
            elementInspector: { _ in
                clickInspected.increment()
                return AXInspectResult(
                    app: notesApp,
                    windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                    elementTarget: AXElementTarget(role: "AXButton", title: "Step")
                )
            },
            secureFieldChecker: { false }
        )
        recorder.ignoreBundleID = keylooApp.bundleID
        recorder.attach(to: monitor)
        recorder.startRecording()

        let totalBlocks = 15  // 15 * 100 = 1,500 keystrokes + 15 delayed clicks across multiple 64-event checkpoints
        var expectedEvents: [RecordedRawEvent] = []
        let keys: [(KeyCode, String)] = [(.a, "a"), (.b, "b"), (.c, "c"), (.d, "d")]

        let start = DispatchTime.now().uptimeNanoseconds
        for block in 0..<totalBlocks {
            let baseTime = 1_000.0 + Double(block) * 10.0
            let clickTime = baseTime + 0.01

            // Emit 100 keystrokes AFTER the click timestamp first
            for i in 0..<100 {
                let (key, char) = keys[i % keys.count]
                let ts = baseTime + 0.05 + Double(i) * 0.01
                monitor.keyObserver?(Keystroke(key: key), char, ts)
                expectedEvents.append(
                    RecordedRawEvent(
                        timestamp: ts,
                        app: notesApp,
                        payload: .keyDown(keystroke: Keystroke(key: key), characters: char)
                    )
                )
            }

            // Now emit the delayed click with an earlier timestamp so it triggers checkpoint rollback
            let clickPoint = CGPoint(x: 100 + CGFloat(block * 10), y: 150)
            monitor.mouseClickObserver?(.left, [], clickPoint, clickTime)
            expectedEvents.append(
                RecordedRawEvent(
                    timestamp: clickTime,
                    app: notesApp,
                    payload: .mouseClick(
                        button: .left,
                        modifiers: [],
                        screenPoint: CodablePoint(clickPoint),
                        windowFrame: CodableRect(x: 0, y: 0, width: 800, height: 600),
                        elementTarget: AXElementTarget(role: "AXButton", title: "Step"),
                        menuPath: nil,
                        menuBarItemTitle: nil,
                        dockItemName: nil,
                        dockTargetBundleID: nil
                    )
                )
            )
        }

        let allClicksArrived = await waitUntil(timeoutSeconds: 5.0) {
            clickInspected.value == totalBlocks && recorder.liveActionCount == totalBlocks * 2
        }
        XCTAssertTrue(allClicksArrived, "Expected all delayed clicks and keystrokes to be recorded")

        let result = recorder.stopRecording()
        let elapsedSeconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000.0

        expectedEvents.sort { $0.timestamp < $1.timestamp }
        let expectedActions = EventReducer.reduce(
            expectedEvents, options: ReducerOptions(ignoreBundleID: keylooApp.bundleID))

        XCTAssertEqual(result.actions.map(\.kind), expectedActions.map(\.kind))
        XCTAssertLessThan(
            elapsedSeconds,
            3.0,
            "Checkpointed out-of-order replay should complete quickly (took \(elapsedSeconds)s)"
        )
    }

    func testSecureTextFieldGuardUsesSingleBatchedAttributeCallForNonSecureFields() {
        let regularField = MockSecureFieldElement(attributes: [kAXRoleAttribute: "AXTextField" as NSString])
        let secureField = MockSecureFieldElement(
            attributes: [kAXSubroleAttribute: kAXSecureTextFieldSubrole as NSString]
        )
        let systemWideRegular = MockSecureFieldElement(focused: regularField)
        let systemWideSecure = MockSecureFieldElement(focused: secureField)

        let batchedProvider = CountingSecureFieldProvider(supportsBatching: true)
        XCTAssertFalse(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: systemWideRegular,
                provider: batchedProvider,
                isSecureEventInputEnabled: { false }
            )
        )
        XCTAssertEqual(batchedProvider.multiAttributeCalls, 1)
        XCTAssertEqual(batchedProvider.singleAttributeCalls, 0)

        let fallbackProvider = CountingSecureFieldProvider(supportsBatching: false)
        XCTAssertFalse(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: systemWideRegular,
                provider: fallbackProvider,
                isSecureEventInputEnabled: { false }
            )
        )
        XCTAssertEqual(fallbackProvider.singleAttributeCalls, 2)

        XCTAssertTrue(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: systemWideSecure,
                provider: batchedProvider,
                isSecureEventInputEnabled: { false }
            )
        )
        XCTAssertTrue(
            SecureTextFieldGuard.isFocusedElementSecureTextField(
                systemWide: systemWideSecure,
                provider: fallbackProvider,
                isSecureEventInputEnabled: { false }
            )
        )
    }
}

private final class CountingSecureFieldProvider: AXAttributeProvider {
    typealias Element = MockSecureFieldElement

    let supportsBatching: Bool
    private(set) var singleAttributeCalls = 0
    private(set) var multiAttributeCalls = 0

    init(supportsBatching: Bool) {
        self.supportsBatching = supportsBatching
    }

    func isSameElement(_ lhs: MockSecureFieldElement, _ rhs: MockSecureFieldElement) -> Bool { lhs === rhs }

    func copyAttribute(_ element: MockSecureFieldElement, _ attribute: String) -> AnyObject? {
        singleAttributeCalls += 1
        return element.attributes[attribute]
    }

    func copyMultipleAttributes(_ element: MockSecureFieldElement, _ attributes: [String]) -> [String: AnyObject]? {
        multiAttributeCalls += 1
        guard supportsBatching else { return nil }
        var result: [String: AnyObject] = [:]
        for attribute in attributes {
            if let value = element.attributes[attribute] {
                result[attribute] = value
            }
        }
        return result
    }

    func copyElement(_ element: MockSecureFieldElement, _ attribute: String) -> MockSecureFieldElement? {
        attribute == kAXFocusedUIElementAttribute ? element.focused : nil
    }

    func copyElementArray(_ element: MockSecureFieldElement, _ attribute: String) -> [MockSecureFieldElement]? {
        nil
    }
}

private final class MockSecureFieldElement {
    let attributes: [String: AnyObject]
    let focused: MockSecureFieldElement?

    init(attributes: [String: AnyObject] = [:], focused: MockSecureFieldElement? = nil) {
        self.attributes = attributes
        self.focused = focused
    }
}

private struct MockSecureFieldProvider: AXAttributeProvider {
    typealias Element = MockSecureFieldElement

    func isSameElement(_ lhs: MockSecureFieldElement, _ rhs: MockSecureFieldElement) -> Bool { lhs === rhs }

    func copyAttribute(_ element: MockSecureFieldElement, _ attribute: String) -> AnyObject? {
        element.attributes[attribute]
    }

    func copyMultipleAttributes(_ element: MockSecureFieldElement, _ attributes: [String]) -> [String: AnyObject]? {
        nil
    }

    func copyElement(_ element: MockSecureFieldElement, _ attribute: String) -> MockSecureFieldElement? {
        attribute == kAXFocusedUIElementAttribute ? element.focused : nil
    }

    func copyElementArray(_ element: MockSecureFieldElement, _ attribute: String) -> [MockSecureFieldElement]? {
        nil
    }
}

private final class LockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: TimeInterval

    init(initial: TimeInterval) {
        self._now = initial
    }

    var now: TimeInterval {
        lock.withLock { _now }
    }

    func advance(by delta: TimeInterval) {
        lock.withLock { _now += delta }
    }
}

private final class MockAXFocusObserverHandle: AXFocusObserverHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var _isInvalidated: Bool = false
    private let onFocusChanged: @Sendable (Bool) -> Void

    init(onFocusChanged: @escaping @Sendable (Bool) -> Void) {
        self.onFocusChanged = onFocusChanged
    }

    var isInvalidated: Bool {
        lock.withLock { _isInvalidated }
    }

    func emit(isSecure: Bool) {
        guard !isInvalidated else { return }
        onFocusChanged(isSecure)
    }

    func invalidate() {
        lock.withLock { _isInvalidated = true }
    }
}

private final class MockAXFocusObserverBackend: AXFocusObserverBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _trusted: Bool = true
    private var _focusedElementIsSecure: Bool = false
    private var handlesByPID: [pid_t: [MockAXFocusObserverHandle]] = [:]

    var focusedElementIsSecure: Bool {
        get { lock.withLock { _focusedElementIsSecure } }
        set { lock.withLock { _focusedElementIsSecure = newValue } }
    }

    func isAccessibilityTrusted() -> Bool {
        lock.withLock { _trusted }
    }

    func observeFocusedElementChanges(
        pid: pid_t,
        onFocusChanged: @escaping @Sendable (_ isSecure: Bool) -> Void
    ) -> AXFocusObserverHandle? {
        let handle = MockAXFocusObserverHandle(onFocusChanged: onFocusChanged)
        lock.withLock {
            handlesByPID[pid, default: []].append(handle)
        }
        return handle
    }

    func isFocusedElementSecureTextField() -> Bool {
        lock.withLock { _focusedElementIsSecure }
    }

    func latestHandle(for pid: pid_t) -> MockAXFocusObserverHandle? {
        lock.withLock { handlesByPID[pid]?.last }
    }
}
