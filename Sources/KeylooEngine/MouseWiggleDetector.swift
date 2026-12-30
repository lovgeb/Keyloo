import CoreGraphics
import Foundation

/// Detects rapid back-and-forth horizontal mouse wiggling as a hands-free macro abort gesture.
public final class MouseWiggleDetector {
    public var windowSeconds: TimeInterval
    public var minimumSegmentDX: CGFloat
    public var requiredReversals: Int

    private var samples: [(point: CGPoint, timestamp: TimeInterval)] = []

    public init(
        windowSeconds: TimeInterval = 0.55,
        minimumSegmentDX: CGFloat = 25.0,
        requiredReversals: Int = 4
    ) {
        self.windowSeconds = windowSeconds
        self.minimumSegmentDX = minimumSegmentDX
        self.requiredReversals = requiredReversals
    }

    public func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    /// Feeds a mouse move sample and returns `true` when a wiggle gesture is detected.
    public func recordMousePoint(_ point: CGPoint, timestamp: TimeInterval) -> Bool {
        samples.append((point, timestamp))
        let cutoff = timestamp - windowSeconds
        samples.removeAll { $0.timestamp < cutoff }

        guard samples.count >= 4 else { return false }

        var lastDirection = 0 // -1 left, +1 right
        var anchorX = samples[0].point.x
        var reversals = 0

        for sample in samples.dropFirst() {
            let dx = sample.point.x - anchorX
            if abs(dx) >= minimumSegmentDX {
                let direction = dx > 0 ? 1 : -1
                if lastDirection != 0 && direction != lastDirection {
                    reversals += 1
                    if reversals >= requiredReversals {
                        reset()
                        return true
                    }
                }
                lastDirection = direction
                anchorX = sample.point.x
            }
        }

        return false
    }
}
