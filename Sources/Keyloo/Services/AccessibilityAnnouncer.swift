import AppKit
import Foundation

/// Centralized macOS VoiceOver announcement service backed by `NSAccessibility.post`.
/// Deduplicates repeated messages within a short time window to avoid spoken spam
/// and supports keyed debounced scheduling for live-typed validation feedback.
@MainActor
public final class AccessibilityAnnouncer {
    public typealias AnnouncementPoster = @MainActor (String, NSAccessibilityPriorityLevel) -> Void
    public typealias DelayCanceller = @MainActor () -> Void
    public typealias DelayScheduler = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> DelayCanceller

    public static let shared = AccessibilityAnnouncer()

    private let deduplicationWindow: TimeInterval
    private let nowProvider: () -> TimeInterval
    private let poster: AnnouncementPoster
    private let delayScheduler: DelayScheduler

    private var lastMessage: String?
    private var lastTimestamp: TimeInterval?
    private var pendingCancellers: [String: DelayCanceller] = [:]
    private var pendingTokens: [String: UUID] = [:]

    public init(
        deduplicationWindow: TimeInterval = 0.75,
        nowProvider: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        poster: AnnouncementPoster? = nil,
        delayScheduler: DelayScheduler? = nil
    ) {
        self.deduplicationWindow = deduplicationWindow
        self.nowProvider = nowProvider
        self.poster = poster ?? Self.defaultPost
        self.delayScheduler = delayScheduler ?? Self.defaultSchedule
    }

    /// Posts an accessibility announcement without moving keyboard focus.
    public func announce(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let now = nowProvider()
        if let lastMessage,
            let lastTimestamp,
            lastMessage == trimmed,
            now - lastTimestamp < deduplicationWindow
        {
            return
        }

        lastMessage = trimmed
        lastTimestamp = now
        poster(trimmed, priority)
    }

    /// Schedules a debounced accessibility announcement for `key` on `@MainActor`.
    /// Cancels any previously pending announcement for the same key.
    /// If `debounce <= 0`, posts immediately; if `message` is empty, only cancels pending work.
    public func announceDebounced(
        _ message: String,
        priority: NSAccessibilityPriorityLevel = .medium,
        debounce: TimeInterval,
        key: String
    ) {
        cancelPendingAnnouncement(forKey: key)

        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard debounce > 0 else {
            announce(trimmed, priority: priority)
            return
        }

        let token = UUID()
        pendingTokens[key] = token
        pendingCancellers[key] = delayScheduler(debounce) { [weak self] in
            guard let self, self.pendingTokens[key] == token else { return }
            self.pendingTokens.removeValue(forKey: key)
            self.pendingCancellers.removeValue(forKey: key)
            self.announce(trimmed, priority: priority)
        }
    }

    /// Cancels any pending debounced announcement registered for `key`.
    public func cancelPendingAnnouncement(forKey key: String) {
        pendingTokens.removeValue(forKey: key)
        pendingCancellers.removeValue(forKey: key)?()
    }

    /// Returns whether a debounced announcement is currently scheduled for `key`.
    public func hasPendingAnnouncement(forKey key: String) -> Bool {
        pendingTokens[key] != nil
    }

    private static func defaultSchedule(
        delay: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> DelayCanceller {
        let task = Task { @MainActor in
            let clampedDelay = max(0, delay)
            let nanoseconds = UInt64((clampedDelay * 1_000_000_000).rounded())
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            action()
        }
        return {
            task.cancel()
        }
    }

    private static func defaultPost(message: String, priority: NSAccessibilityPriorityLevel) {
        guard let app = NSApp else { return }
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: message,
            .priority: NSNumber(value: priority.rawValue)
        ]
        NSAccessibility.post(
            element: app as Any,
            notification: .announcementRequested,
            userInfo: userInfo
        )
    }
}
