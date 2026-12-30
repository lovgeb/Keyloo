import ApplicationServices
import CoreGraphics
import Foundation
import KeylooCore

/// Wraps a `CGEvent` session tap for global hotkey listening, macro recording, and mouse-wiggle aborts.
/// Gracefully reports `isTapActive = false` when Accessibility permission has not been granted.
public final class SystemEventMonitor {
    public typealias KeyConsumer = (_ keystroke: Keystroke, _ event: CGEvent) -> Bool
    public typealias KeyObserver = (_ keystroke: Keystroke, _ characters: String?, _ timestamp: TimeInterval) -> Void
    public typealias MouseClickObserver = (_ button: MouseButtonType, _ modifiers: ModifierFlags, _ location: CGPoint, _ timestamp: TimeInterval) -> Void
    public typealias MouseMoveObserver = (_ location: CGPoint, _ timestamp: TimeInterval) -> Void

    public private(set) var isTapActive: Bool = false

    public var keyConsumer: KeyConsumer?
    public var keyObserver: KeyObserver?
    public var mouseClickObserver: MouseClickObserver?
    public var mouseMoveObserver: MouseMoveObserver?

    public var trackMouseMoves: Bool = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init() {}

    deinit {
        stop()
    }

    @discardableResult
    public func start() -> Bool {
        if isTapActive { return true }
        guard AXIsProcessTrusted() else {
            isTapActive = false
            return false
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<SystemEventMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return monitor.handleEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            isTapActive = false
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let source = source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        isTapActive = true
        return true
    }

    public func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isTapActive = false
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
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

        case .mouseMoved:
            if trackMouseMoves, let observer = mouseMoveObserver {
                observer(event.location, now)
            }

        default:
            break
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
