import AppKit
import Foundation
import Keyloo
import SwiftUI
import XCTest

@MainActor
private final class ScheduledAnnouncement {
    let delay: TimeInterval
    private let action: @MainActor () -> Void
    private(set) var isCancelled = false

    init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.action = action
    }

    func cancel() {
        isCancelled = true
    }

    func fire() {
        action()
    }
}

final class AccessibilityAnnouncerTests: XCTestCase {
    @MainActor
    func testAnnounceDeduplicatesWithinWindowAndAllowsAfterWindow() {
        var now: TimeInterval = 100.0
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            deduplicationWindow: 0.75,
            nowProvider: { now },
            poster: { message, priority in
                posted.append((message, priority))
            }
        )

        announcer.announce("   \n\t  ", priority: .high)
        XCTAssertTrue(posted.isEmpty)

        announcer.announce("Hotkey conflict", priority: .high)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].message, "Hotkey conflict")
        XCTAssertEqual(posted[0].priority, .high)

        now += 0.5
        announcer.announce("Hotkey conflict", priority: .high)
        XCTAssertEqual(posted.count, 1)

        announcer.announce("Invalid host", priority: .high)
        XCTAssertEqual(posted.count, 2)
        XCTAssertEqual(posted[1].message, "Invalid host")

        now += 0.75
        announcer.announce("Invalid host", priority: .medium)
        XCTAssertEqual(posted.count, 3)
        XCTAssertEqual(posted[2].message, "Invalid host")
        XCTAssertEqual(posted[2].priority, .medium)
    }

    @MainActor
    func testDebouncedAnnouncementFiresAfterDelay() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced(
            "No matching apps",
            priority: .medium,
            debounce: 0.4,
            key: "app-search"
        )

        XCTAssertTrue(posted.isEmpty)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].delay, 0.4, accuracy: 0.0001)
        XCTAssertTrue(announcer.hasPendingAnnouncement(forKey: "app-search"))

        scheduled[0].fire()

        XCTAssertFalse(announcer.hasPendingAnnouncement(forKey: "app-search"))
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].message, "No matching apps")
        XCTAssertEqual(posted[0].priority, .medium)
    }

    @MainActor
    func testDebouncedAnnouncementCancelsSupersededPostForSameKey() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced("First warning", priority: .high, debounce: 0.4, key: "url")
        announcer.announceDebounced("Second warning", priority: .high, debounce: 0.4, key: "url")

        XCTAssertEqual(scheduled.count, 2)
        XCTAssertTrue(scheduled[0].isCancelled)
        XCTAssertFalse(scheduled[1].isCancelled)

        // Even if the superseded callback fires late, its token is invalidated.
        scheduled[0].fire()
        XCTAssertTrue(posted.isEmpty)
        XCTAssertTrue(announcer.hasPendingAnnouncement(forKey: "url"))

        scheduled[1].fire()
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].message, "Second warning")
        XCTAssertEqual(posted[0].priority, .high)
        XCTAssertFalse(announcer.hasPendingAnnouncement(forKey: "url"))
    }

    @MainActor
    func testDebouncedAnnouncementTracksKeysIndependently() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced("Invalid URL", priority: .high, debounce: 0.4, key: "url")
        announcer.announceDebounced("No matching apps", priority: .medium, debounce: 0.4, key: "search")

        XCTAssertEqual(scheduled.count, 2)
        XCTAssertFalse(scheduled[0].isCancelled)
        XCTAssertFalse(scheduled[1].isCancelled)
        XCTAssertTrue(announcer.hasPendingAnnouncement(forKey: "url"))
        XCTAssertTrue(announcer.hasPendingAnnouncement(forKey: "search"))

        scheduled[0].fire()
        scheduled[1].fire()

        XCTAssertEqual(posted.count, 2)
        XCTAssertEqual(posted[0].message, "Invalid URL")
        XCTAssertEqual(posted[0].priority, .high)
        XCTAssertEqual(posted[1].message, "No matching apps")
        XCTAssertEqual(posted[1].priority, .medium)
    }

    @MainActor
    func testCancelPendingAnnouncementPreventsDelivery() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced("Invalid URL", priority: .high, debounce: 0.4, key: "url")
        announcer.cancelPendingAnnouncement(forKey: "url")

        XCTAssertEqual(scheduled.count, 1)
        XCTAssertTrue(scheduled[0].isCancelled)
        XCTAssertFalse(announcer.hasPendingAnnouncement(forKey: "url"))

        scheduled[0].fire()
        XCTAssertTrue(posted.isEmpty)
    }

    @MainActor
    func testEmptyDebouncedMessageCancelsPendingAnnouncement() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced("Invalid URL", priority: .high, debounce: 0.4, key: "url")
        announcer.announceDebounced("   ", priority: .high, debounce: 0.4, key: "url")

        XCTAssertEqual(scheduled.count, 1)
        XCTAssertTrue(scheduled[0].isCancelled)
        XCTAssertFalse(announcer.hasPendingAnnouncement(forKey: "url"))

        scheduled[0].fire()
        XCTAssertTrue(posted.isEmpty)
    }

    @MainActor
    func testZeroDebouncePostsImmediatelyAndCancelsPending() {
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            nowProvider: { 100.0 },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announceDebounced("Pending error", priority: .high, debounce: 0.4, key: "host")
        announcer.announceDebounced("Invalid host", priority: .high, debounce: 0, key: "host")

        XCTAssertEqual(scheduled.count, 1)
        XCTAssertTrue(scheduled[0].isCancelled)
        XCTAssertFalse(announcer.hasPendingAnnouncement(forKey: "host"))
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].message, "Invalid host")
        XCTAssertEqual(posted[0].priority, .high)
    }

    @MainActor
    func testDebouncedAnnouncementPreservesDeduplicationWindow() {
        var now: TimeInterval = 100.0
        var scheduled: [ScheduledAnnouncement] = []
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []

        let announcer = AccessibilityAnnouncer(
            deduplicationWindow: 0.75,
            nowProvider: { now },
            poster: { message, priority in
                posted.append((message, priority))
            },
            delayScheduler: { delay, action in
                let entry = ScheduledAnnouncement(delay: delay, action: action)
                scheduled.append(entry)
                return { entry.cancel() }
            }
        )

        announcer.announce("No matching apps", priority: .medium)
        XCTAssertEqual(posted.count, 1)

        announcer.announceDebounced("No matching apps", priority: .medium, debounce: 0.4, key: "search")
        now += 0.4
        scheduled[0].fire()
        XCTAssertEqual(posted.count, 1)

        announcer.announceDebounced("No matching apps", priority: .medium, debounce: 0.4, key: "search")
        now += 0.4
        scheduled[1].fire()
        XCTAssertEqual(posted.count, 2)
    }

    @MainActor
    func testDefaultSchedulerFiresAndCancelsWithTaskSleep() async throws {
        var posted: [(message: String, priority: NSAccessibilityPriorityLevel)] = []
        let delivered = expectation(description: "Debounced announcement delivered")

        let announcer = AccessibilityAnnouncer(
            poster: { message, priority in
                posted.append((message, priority))
                if message == "Kept message" {
                    delivered.fulfill()
                }
            }
        )

        announcer.announceDebounced("Cancelled message", priority: .medium, debounce: 0.03, key: "cancelled")
        announcer.cancelPendingAnnouncement(forKey: "cancelled")
        announcer.announceDebounced("Kept message", priority: .high, debounce: 0.03, key: "kept")

        await fulfillment(of: [delivered], timeout: 1.0)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].message, "Kept message")
        XCTAssertEqual(posted[0].priority, .high)
    }

    @MainActor
    func testInlineValidationHelpersConstructWithExpectedDefaults() {
        XCTAssertEqual(InlineValidationStyle.error.systemImage, "exclamationmark.triangle.fill")
        XCTAssertEqual(InlineValidationStyle.warning.systemImage, "exclamationmark.triangle.fill")
        XCTAssertEqual(InlineValidationStyle.info.systemImage, "info.circle.fill")
        XCTAssertEqual(InlineValidationStyle.error.defaultAnnouncementPriority, .high)
        XCTAssertEqual(InlineValidationStyle.warning.defaultAnnouncementPriority, .medium)
        XCTAssertEqual(InlineValidationStyle.info.defaultAnnouncementPriority, .medium)

        let announcer = AccessibilityAnnouncer(poster: { _, _ in })
        _ = InlineValidationBanner(
            "Invalid host",
            style: .error,
            priority: .high,
            debounce: 0,
            key: "test.host",
            announcer: announcer
        )
        _ = Text("No matching apps").announceStatus(
            "No matching apps",
            priority: .medium,
            debounce: 0.4,
            key: "test.search",
            announcer: announcer
        )
    }
}
