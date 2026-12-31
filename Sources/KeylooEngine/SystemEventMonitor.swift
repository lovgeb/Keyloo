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

private final class LiveEventTapHandle: EventTapHandle {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let callback: (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?

    init?(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) {
        self.callback = callback
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let createdTap = CGEvent.tapCreate(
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
        ) else {
            return nil
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, createdTap, 0) else {
            CGEvent.tapEnable(tap: createdTap, enable: false)
            CFMachPortInvalidate(createdTap)
            return nil
        }

        self.tap = createdTap
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: createdTap, enable: true)
    }

    deinit {
        invalidate()
    }

    func setEnabled(_ enabled: Bool) {
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: enabled)
        }
    }

    func invalidate() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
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
/// plus a separate on-demand passive `.listenOnly` tap for mouse-wiggle aborts during macro runs.
/// Gracefully reports `isTapActive = false` when Accessibility permission has not been granted.
public final class SystemEventMonitor {
    public typealias KeyConsumer = (_ keystroke: Keystroke, _ event: CGEvent) -> Bool
    public typealias KeyObserver = (_ keystroke: Keystroke, _ characters: String?, _ timestamp: TimeInterval) -> Void
    public typealias MouseClickObserver = (_ button: MouseButtonType, _ modifiers: ModifierFlags, _ location: CGPoint, _ timestamp: TimeInterval) -> Void
    public typealias MouseMoveObserver = (_ location: CGPoint, _ timestamp: TimeInterval) -> Void

    public static let primaryEventMask: CGEventMask =
        (1 << CGEventType.keyDown.rawValue) |
        (1 << CGEventType.leftMouseDown.rawValue) |
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.otherMouseDown.rawValue)

    public static let mouseMoveEventMask: CGEventMask =
        (1 << CGEventType.mouseMoved.rawValue)

    public private(set) var isTapActive: Bool = false
    public private(set) var isMouseMoveTapActive: Bool = false

    public var keyConsumer: KeyConsumer?
    public var keyObserver: KeyObserver?
    public var mouseClickObserver: MouseClickObserver?
    public var mouseMoveObserver: MouseMoveObserver?

    public var trackMouseMoves: Bool = false {
        didSet {
            guard trackMouseMoves != oldValue else { return }
            if trackMouseMoves {
                startMouseMoveTapIfNeeded()
            } else {
                stopMouseMoveTap()
            }
        }
    }

    private let backend: EventTapBackend
    private var primaryTapHandle: EventTapHandle?
    private var mouseMoveTapHandle: EventTapHandle?

    public convenience init() {
        self.init(backend: LiveEventTapBackend())
    }

    init(backend: EventTapBackend) {
        self.backend = backend
    }

    deinit {
        stop()
    }

    @discardableResult
    public func start() -> Bool {
        if isTapActive {
            if trackMouseMoves {
                startMouseMoveTapIfNeeded()
            }
            return true
        }
        guard backend.isAccessibilityTrusted() else {
            stopMouseMoveTap()
            isTapActive = false
            return false
        }

        guard let handle = backend.createTap(
            options: .defaultTap,
            eventsOfInterest: Self.primaryEventMask,
            callback: { [weak self] type, event -> Unmanaged<CGEvent>? in
                guard let self = self else {
                    return Unmanaged.passUnretained(event)
                }
                return self.handlePrimaryEvent(type: type, event: event)
            }
        ) else {
            isTapActive = false
            return false
        }

        primaryTapHandle = handle
        isTapActive = true
        if trackMouseMoves {
            startMouseMoveTapIfNeeded()
        }
        return true
    }

    public func stop() {
        stopMouseMoveTap()
        if let handle = primaryTapHandle {
            handle.invalidate()
            primaryTapHandle = nil
        }
        isTapActive = false
    }

    private func startMouseMoveTapIfNeeded() {
        guard isTapActive, trackMouseMoves else { return }
        guard !isMouseMoveTapActive else { return }
        guard backend.isAccessibilityTrusted() else {
            isMouseMoveTapActive = false
            return
        }

        guard let handle = backend.createTap(
            options: .listenOnly,
            eventsOfInterest: Self.mouseMoveEventMask,
            callback: { [weak self] type, event -> Unmanaged<CGEvent>? in
                guard let self = self else {
                    return Unmanaged.passUnretained(event)
                }
                return self.handleMouseMoveEvent(type: type, event: event)
            }
        ) else {
            isMouseMoveTapActive = false
            return
        }

        mouseMoveTapHandle = handle
        isMouseMoveTapActive = true
    }

    private func stopMouseMoveTap() {
        if let handle = mouseMoveTapHandle {
            handle.invalidate()
            mouseMoveTapHandle = nil
        }
        isMouseMoveTapActive = false
    }

    private func handlePrimaryEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            primaryTapHandle?.setEnabled(true)
            return Unmanaged.passUnretained(event)
        }

        let now = Date().timeIntervalSince1970

        switch type {
        case .keyDown:
            let keyCodeRaw = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if let keyCode = KeyCode(keyCode: keyCodeRaw) {
                let modifiers = ModifierFlags(cgEventFlags: event.flags)
                let keystroke = Keystroke(key: keyCode, modifiers: modifiers)

                if let consumer = keyConsumer, consumer(keystroke, event) {
                    return nil // Swallow matched hotkey
                }

                let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                if !isAutorepeat, let observer = keyObserver {
                    let chars = Self.extractUnicodeString(from: event)
                    observer(keystroke, chars, now)
                }
            }

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if let observer = mouseClickObserver {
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
            if trackMouseMoves {
                mouseMoveTapHandle?.setEnabled(true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .mouseMoved, trackMouseMoves, let observer = mouseMoveObserver {
            observer(event.location, Date().timeIntervalSince1970)
        }

        return Unmanaged.passUnretained(event)
    }

    private static func extractUnicodeString(from event: CGEvent) -> String? {
        var length: Int = 0
        var buffer = [UniChar](repeating: 0, count: 16)
        event.keyboardGetUnicodeString(maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
        guard length > 0 else { return nil }
        return String(utf16CodeUnits: buffer, count: length)
    }
}
