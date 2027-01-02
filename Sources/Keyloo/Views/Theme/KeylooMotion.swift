import SwiftUI

/// Shared motion primitives that consistently gate SwiftUI transitions and programmatic
/// animations with `@Environment(\.accessibilityReduceMotion)`.
public enum KeylooMotion {
    /// Fast ease-out duration for hover and press state transitions (0.12s).
    public static let interactionDuration: Double = 0.12
    /// Fast ease-out duration for keyboard focus ring visibility transitions (0.12s).
    public static let focusRingDuration: Double = 0.12
    /// Standard ease-in-out duration for programmatic scroll transitions (0.2s).
    public static let scrollDuration: Double = 0.2

    /// Returns the hover/press animation when Reduce Motion is off, or `nil` when enabled.
    public static func interaction(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: interactionDuration)
    }

    /// Returns the focus ring opacity animation when Reduce Motion is off, or `nil` when enabled.
    public static func focusRing(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: focusRingDuration)
    }

    /// Returns the programmatic scroll animation when Reduce Motion is off, or `nil` when enabled.
    public static func scroll(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: scrollDuration)
    }

    /// Runs `body` inside `SwiftUI.withAnimation` using `scroll(reduceMotion:)` when Reduce Motion
    /// is off, or executes `body` immediately without animation when Reduce Motion is on.
    public static func withScrollAnimation<Result>(
        reduceMotion: Bool,
        _ body: () throws -> Result
    ) rethrows -> Result {
        guard let animation = scroll(reduceMotion: reduceMotion) else {
            return try body()
        }
        return try SwiftUI.withAnimation(animation, body)
    }
}
