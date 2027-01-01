import CoreGraphics
import Foundation

/// Detects rapid back-and-forth horizontal mouse wiggling as a hands-free macro abort gesture.
public final class MouseWiggleDetector: @unchecked Sendable {
    private let lock = NSLock()
    private var _windowSeconds: TimeInterval
    private var _minimumSegmentDX: CGFloat
    private var _requiredReversals: Int
    private var samples: [(point: CGPoint, timestamp: TimeInterval)] = []

    public var windowSeconds: TimeInterval {
        get { lock.withLock { _windowSeconds } }
        set { lock.withLock { _windowSeconds = newValue } }
    }

    public var minimumSegmentDX: CGFloat {
        get { lock.withLock { _minimumSegmentDX } }
        set { lock.withLock { _minimumSegmentDX = newValue } }
    }

    public var requiredReversals: Int {
        get { lock.withLock { _requiredReversals } }
        set { lock.withLock { _requiredReversals = newValue } }
    }

    public init(
        windowSeconds: TimeInterval = 0.55,
        minimumSegmentDX: CGFloat = 25.0,
        requiredReversals: Int = 4
    ) {
        self._windowSeconds = windowSeconds
        self._minimumSegmentDX = minimumSegmentDX
        self._requiredReversals = requiredReversals
    }

    public func reset() {
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
        }
    }

    /// Feeds a mouse move sample and returns `true` when a wiggle gesture is detected.
    public func recordMousePoint(_ point: CGPoint, timestamp: TimeInterval) -> Bool {
        lock.withLock {
            samples.append((point, timestamp))
            let cutoff = timestamp - _windowSeconds
            samples.removeAll { $0.timestamp < cutoff }

            guard samples.count >= 4 else { return false }

            var lastDirection = 0  // -1 left, +1 right
            var anchorX = samples[0].point.x
            var reversals = 0

            for sample in samples.dropFirst() {
                let dx = sample.point.x - anchorX
                if abs(dx) >= _minimumSegmentDX {
                    let direction = dx > 0 ? 1 : -1
                    if lastDirection != 0 && direction != lastDirection {
                        reversals += 1
                        if reversals >= _requiredReversals {
                            samples.removeAll(keepingCapacity: true)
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
}
