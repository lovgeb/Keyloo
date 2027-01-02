import AppKit
import ApplicationServices
import Foundation
import XCTest

@testable import KeylooEngine

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

final class EnhancedAXModeManagerTests: XCTestCase {
    func testSlowSetterOffloadsToBackgroundAndReturnsUnder1msOnMainThread() {
        XCTAssertTrue(Thread.isMainThread)

        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.latency", qos: .utility)
        let recordedCalls = LockedBox<[(pid: pid_t, attribute: String, isMainThread: Bool)]>([])
        let bothCallsCompleted = expectation(description: "Both AX attributes set off main thread")

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { true },
            attributeSetter: { pid, attribute in
                let onMain = Thread.isMainThread
                Thread.sleep(forTimeInterval: 0.15)
                let count = recordedCalls.withLock { calls -> Int in
                    calls.append((pid: pid, attribute: attribute, isMainThread: onMain))
                    return calls.count
                }
                if count == 2 {
                    bothCallsCompleted.fulfill()
                }
                return .success
            }
        )

        // Warm up static bundle fragment lookup before timing
        manager.enableIfAppropriate(bundleIdentifier: "com.apple.Notes", processIdentifier: 1)

        let start = CFAbsoluteTimeGetCurrent()
        manager.enableIfAppropriate(bundleIdentifier: "com.google.Chrome", processIdentifier: 4242)
        let elapsedSeconds = CFAbsoluteTimeGetCurrent() - start

        XCTAssertLessThan(
            elapsedSeconds,
            0.001,
            "Expected enableIfAppropriate to return in under 1 ms on main thread, took \(elapsedSeconds * 1000) ms"
        )

        wait(for: [bothCallsCompleted], timeout: 2.0)

        let calls = recordedCalls.withLock { $0 }
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.map(\.pid), [4242, 4242])
        XCTAssertEqual(calls.map(\.attribute), ["AXEnhancedUserInterface", "AXManualAccessibility"])
        XCTAssertTrue(calls.allSatisfy { !$0.isMainThread }, "AX setter must run off the main thread")
    }

    func testRepeatedActivationsInvokeIPCOncePerPID() {
        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.dedup", qos: .utility)
        let firstCallStarted = DispatchSemaphore(value: 0)
        let releaseFirstCall = DispatchSemaphore(value: 0)
        let calls = LockedBox<[(pid: pid_t, attribute: String)]>([])

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { true },
            attributeSetter: { pid, attribute in
                let count = calls.withLock { list -> Int in
                    list.append((pid: pid, attribute: attribute))
                    return list.count
                }
                if count == 1 {
                    firstCallStarted.signal()
                    releaseFirstCall.wait()
                }
                return .success
            }
        )

        // First activation starts in-flight IPC
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1001)
        XCTAssertEqual(firstCallStarted.wait(timeout: .now() + 2.0), .success)

        // Repeated activations while in-flight must be deduplicated
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1001)
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1001)

        releaseFirstCall.signal()
        workerQueue.sync {}

        XCTAssertEqual(calls.withLock { $0.count }, 2)

        // Repeated activations after completion must also skip IPC
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1001)
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1001)
        workerQueue.sync {}

        XCTAssertEqual(calls.withLock { $0.count }, 2)

        // A different PID must still run IPC
        manager.enableIfAppropriate(bundleIdentifier: "com.microsoft.VSCode", processIdentifier: 1002)
        workerQueue.sync {}

        let finalCalls = calls.withLock { $0 }
        XCTAssertEqual(finalCalls.count, 4)
        XCTAssertEqual(finalCalls.filter { $0.pid == 1002 }.count, 2)
    }

    func testTerminationEvictsPIDForReuse() {
        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.terminate", qos: .utility)
        let callCount = LockedBox(0)

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { true },
            attributeSetter: { _, _ in
                callCount.withLock { $0 += 1 }
                return .success
            }
        )

        manager.enableIfAppropriate(bundleIdentifier: "com.figma.Desktop", processIdentifier: 2001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 2)

        // Cached PID skips IPC
        manager.enableIfAppropriate(bundleIdentifier: "com.figma.Desktop", processIdentifier: 2001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 2)

        // Termination evicts PID so macOS PID reuse re-enables AX mode
        manager.handleApplicationTerminated(processIdentifier: 2001)
        manager.enableIfAppropriate(bundleIdentifier: "com.figma.Desktop", processIdentifier: 2001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 4)
    }

    func testTransientFailuresAllowRetriesAndPartialSuccessCachesPID() {
        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.retry", qos: .utility)
        let attemptIndex = LockedBox(0)

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { true },
            attributeSetter: { _, attribute in
                let callNumber = attemptIndex.withLock { count -> Int in
                    count += 1
                    return count
                }
                switch callNumber {
                case 1, 2:
                    return .cannotComplete
                case 3, 4:
                    return .apiDisabled
                case 5:
                    XCTAssertEqual(attribute, "AXEnhancedUserInterface")
                    return .success
                case 6:
                    XCTAssertEqual(attribute, "AXManualAccessibility")
                    return .attributeUnsupported
                default:
                    return .success
                }
            }
        )

        // Attempt 1: both fail with .cannotComplete -> not cached
        manager.enableIfAppropriate(bundleIdentifier: "com.tinyspeck.slackmacgap", processIdentifier: 3001)
        workerQueue.sync {}
        XCTAssertEqual(attemptIndex.withLock { $0 }, 2)

        // Attempt 2: both fail with .apiDisabled -> not cached
        manager.enableIfAppropriate(bundleIdentifier: "com.tinyspeck.slackmacgap", processIdentifier: 3001)
        workerQueue.sync {}
        XCTAssertEqual(attemptIndex.withLock { $0 }, 4)

        // Attempt 3: one attribute returns .success -> cached
        manager.enableIfAppropriate(bundleIdentifier: "com.tinyspeck.slackmacgap", processIdentifier: 3001)
        workerQueue.sync {}
        XCTAssertEqual(attemptIndex.withLock { $0 }, 6)

        // Attempt 4: skipped because PID is now cached
        manager.enableIfAppropriate(bundleIdentifier: "com.tinyspeck.slackmacgap", processIdentifier: 3001)
        workerQueue.sync {}
        XCTAssertEqual(attemptIndex.withLock { $0 }, 6)
    }

    func testUntrustedNonMatchingAndStopBehavior() {
        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.stop", qos: .utility)
        let trusted = LockedBox(false)
        let callCount = LockedBox(0)

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { trusted.withLock { $0 } },
            attributeSetter: { _, _ in
                callCount.withLock { $0 += 1 }
                return .success
            }
        )

        // Untrusted skips IPC
        manager.enableIfAppropriate(bundleIdentifier: "md.obsidian", processIdentifier: 4001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 0)

        // Trusted but non-matching bundle ID skips IPC
        trusted.withLock { $0 = true }
        manager.enableIfAppropriate(bundleIdentifier: "com.apple.TextEdit", processIdentifier: 4002)
        manager.enableIfAppropriate(bundleIdentifier: nil, processIdentifier: 4003)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 0)

        // Matching bundle ID runs IPC once
        manager.enableIfAppropriate(bundleIdentifier: "md.obsidian", processIdentifier: 4001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 2)

        // stop() clears cached PIDs
        manager.stop()
        manager.enableIfAppropriate(bundleIdentifier: "md.obsidian", processIdentifier: 4001)
        workerQueue.sync {}
        XCTAssertEqual(callCount.withLock { $0 }, 4)
    }

    func testRetainedManagerCompletesAsyncWritesAcross100RepeatedActivations() {
        let workerQueue = DispatchQueue(label: "app.keyloo.enhanced-ax.test.retained", qos: .utility)
        let completionCount = LockedBox(0)

        let manager = EnhancedAXModeManager(
            workerQueue: workerQueue,
            notificationCenter: NotificationCenter(),
            trustProvider: { true },
            attributeSetter: { _, _ in
                completionCount.withLock { $0 += 1 }
                return .success
            }
        )

        // Live dependencies retain the injected manager so async writes are not dropped.
        let deps = LiveMacroActionExecutor.Dependencies.live(enhancedAXManager: manager)
        _ = LiveMacroActionExecutor(dependencies: deps)

        for _ in 0..<100 {
            manager.enableIfAppropriate(bundleIdentifier: "com.google.Chrome", processIdentifier: 5050)
        }
        workerQueue.sync {}

        XCTAssertEqual(
            completionCount.withLock { $0 },
            2,
            "100 repeated activations for the same PID should invoke attributeSetter once per attribute"
        )
    }
}
