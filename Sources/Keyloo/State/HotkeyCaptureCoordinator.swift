import AppKit
import Combine
import Foundation
import KeylooCore

/// Shared coordinator that owns single-active hotkey capture sessions and their local AppKit event monitors.
@MainActor
public final class HotkeyCaptureCoordinator: ObservableObject {
    public typealias LocalMonitorInstaller = (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?
    public typealias LocalMonitorRemover = (Any) -> Void
    public typealias AnnouncementHandler = @MainActor (String) -> Void

    private struct ActiveSession {
        let id: UUID
        let mode: HotkeyRecorderMode
        weak var anchorView: NSView?
        let onRecord: (Keystroke) -> Void
        let onClear: () -> Void
        let onRecordingStateChanged: ((Bool) -> Void)?
    }

    public static let shared = HotkeyCaptureCoordinator()

    @Published public private(set) var activeRecorderID: UUID?

    private var activeSession: ActiveSession?
    private var keyDownMonitor: Any?
    private var mouseDownMonitor: Any?
    private var notificationObservers: [NSObjectProtocol] = []

    private let installLocalMonitor: LocalMonitorInstaller
    private let removeLocalMonitor: LocalMonitorRemover
    private let notificationCenter: NotificationCenter
    private let announceHandler: AnnouncementHandler

    public init(
        installLocalMonitor: @escaping LocalMonitorInstaller = { mask, handler in
            NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler)
        },
        removeLocalMonitor: @escaping LocalMonitorRemover = { monitor in
            NSEvent.removeMonitor(monitor)
        },
        notificationCenter: NotificationCenter = .default,
        announceHandler: AnnouncementHandler? = nil
    ) {
        self.installLocalMonitor = installLocalMonitor
        self.removeLocalMonitor = removeLocalMonitor
        self.notificationCenter = notificationCenter
        self.announceHandler =
            announceHandler ?? { message in
                AccessibilityAnnouncer.shared.announce(message, priority: .high)
            }
    }

    public var isCapturing: Bool {
        activeRecorderID != nil
    }

    public func isCapturing(_ recorderID: UUID) -> Bool {
        activeRecorderID == recorderID
    }

    public func startCapture(
        for recorderID: UUID,
        mode: HotkeyRecorderMode,
        anchorView: NSView? = nil,
        onRecord: @escaping (Keystroke) -> Void,
        onClear: @escaping () -> Void = {},
        onRecordingStateChanged: ((Bool) -> Void)? = nil
    ) {
        if let previous = activeSession {
            if previous.id == recorderID {
                activeSession = ActiveSession(
                    id: recorderID,
                    mode: mode,
                    anchorView: anchorView ?? previous.anchorView,
                    onRecord: onRecord,
                    onClear: onClear,
                    onRecordingStateChanged: onRecordingStateChanged
                )
                return
            }
            previous.onRecordingStateChanged?(false)
        }

        activeSession = ActiveSession(
            id: recorderID,
            mode: mode,
            anchorView: anchorView,
            onRecord: onRecord,
            onClear: onClear,
            onRecordingStateChanged: onRecordingStateChanged
        )
        activeRecorderID = recorderID
        ensureMonitorsInstalled()
        onRecordingStateChanged?(true)

        switch mode {
        case .clearableShortcut:
            announceHandler("Recording shortcut. Press Escape or Tab to cancel, or Delete to clear.")
        case .requiredKeystroke:
            announceHandler("Recording keystroke. Press any key, or press Tab or click outside to cancel.")
        }
    }

    public func stopCapture(for recorderID: UUID, announceCancellation: Bool = false) {
        guard activeSession?.id == recorderID else { return }
        stopActiveCapture(announceCancellation: announceCancellation)
    }

    public func stopActiveCapture(announceCancellation: Bool = false) {
        removeAllMonitors()
        guard let finished = activeSession else {
            activeRecorderID = nil
            return
        }
        activeSession = nil
        activeRecorderID = nil
        finished.onRecordingStateChanged?(false)
        if announceCancellation {
            announceHandler("Shortcut recording cancelled.")
        }
    }

    /// Processes a captured key-down event against the active session.
    /// Returns `true` when the event should be consumed, or `false` to pass it through to AppKit.
    @discardableResult
    public func handleKeyDown(keyCode: UInt16, modifiers: ModifierFlags) -> Bool {
        guard let session = activeSession else { return false }

        switch HotkeyCaptureAction.evaluate(keyCode: keyCode, modifiers: modifiers, mode: session.mode) {
        case .cancelAndPassThrough:
            stopActiveCapture(announceCancellation: true)
            return false
        case .cancel:
            stopActiveCapture(announceCancellation: true)
            return true
        case .clear:
            session.onClear()
            stopActiveCapture(announceCancellation: false)
            announceHandler("Hotkey cleared.")
            return true
        case .record(let recorded):
            session.onRecord(recorded)
            stopActiveCapture(announceCancellation: false)
            announceHandler("Hotkey set to \(recorded.displayString).")
            return true
        case .ignore:
            return true
        }
    }

    /// Dismisses the active capture session when a mouse-down occurs outside the active recorder control.
    public func handleMouseDown(isInsideActiveRecorder: Bool) {
        guard activeSession != nil, !isInsideActiveRecorder else { return }
        stopActiveCapture(announceCancellation: true)
    }

    public func announce(_ message: String) {
        announceHandler(message)
    }

    private func ensureMonitorsInstalled() {
        if keyDownMonitor == nil {
            keyDownMonitor = installLocalMonitor(.keyDown) { [weak self] event in
                guard let self else { return event }
                let modifiers = Self.modifierFlags(from: event.modifierFlags)
                let consumed = self.handleKeyDown(keyCode: UInt16(event.keyCode), modifiers: modifiers)
                return consumed ? nil : event
            }
        }

        if mouseDownMonitor == nil {
            let mouseMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            mouseDownMonitor = installLocalMonitor(mouseMask) { [weak self] event in
                guard let self else { return event }
                let isInside = Self.isMouseEvent(event, inside: self.activeSession?.anchorView)
                self.handleMouseDown(isInsideActiveRecorder: isInside)
                return event
            }
        }

        if notificationObservers.isEmpty {
            let windowResignObserver = notificationCenter.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let session = self.activeSession else { return }
                    let activeWindow = session.anchorView?.window
                    let resignedWindow = notification.object as? NSWindow
                    if activeWindow == nil || resignedWindow == nil || resignedWindow === activeWindow {
                        self.stopActiveCapture(announceCancellation: true)
                    }
                }
            }

            let windowCloseObserver = notificationCenter.addObserver(
                forName: NSWindow.willCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let session = self.activeSession else { return }
                    let activeWindow = session.anchorView?.window
                    let closingWindow = notification.object as? NSWindow
                    if activeWindow == nil || closingWindow == nil || closingWindow === activeWindow {
                        self.stopActiveCapture(announceCancellation: false)
                    }
                }
            }

            let appResignObserver = notificationCenter.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stopActiveCapture(announceCancellation: true)
                }
            }

            notificationObservers = [windowResignObserver, windowCloseObserver, appResignObserver]
        }
    }

    private func removeAllMonitors() {
        if let monitor = keyDownMonitor {
            removeLocalMonitor(monitor)
            keyDownMonitor = nil
        }
        if let monitor = mouseDownMonitor {
            removeLocalMonitor(monitor)
            mouseDownMonitor = nil
        }
        for observer in notificationObservers {
            notificationCenter.removeObserver(observer)
        }
        notificationObservers.removeAll()
    }

    private static func isMouseEvent(_ event: NSEvent, inside anchorView: NSView?) -> Bool {
        guard let anchorView, let anchorWindow = anchorView.window else {
            return false
        }
        guard event.window === anchorWindow else {
            return false
        }
        let localPoint = anchorView.convert(event.locationInWindow, from: nil)
        return anchorView.bounds.contains(localPoint)
    }

    private static func modifierFlags(from flags: NSEvent.ModifierFlags) -> ModifierFlags {
        var result: ModifierFlags = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.function) { result.insert(.function) }
        return result
    }
}
