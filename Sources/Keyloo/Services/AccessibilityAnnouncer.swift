import AppKit
import Foundation

/// Centralized macOS VoiceOver announcement service backed by `NSAccessibility.post`.
/// Deduplicates repeated messages within a short time window to avoid spoken spam.
@MainActor
public final class AccessibilityAnnouncer {
    public typealias AnnouncementPoster = @MainActor (String, NSAccessibilityPriorityLevel) -> Void

    public static let shared = AccessibilityAnnouncer()

    private let deduplicationWindow: TimeInterval
    private let nowProvider: () -> TimeInterval
    private let poster: AnnouncementPoster

    private var lastMessage: String?
    private var lastTimestamp: TimeInterval?

    public init(
        deduplicationWindow: TimeInterval = 0.75,
        nowProvider: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        poster: AnnouncementPoster? = nil
    ) {
        self.deduplicationWindow = deduplicationWindow
        self.nowProvider = nowProvider
        self.poster = poster ?? Self.defaultPost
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
