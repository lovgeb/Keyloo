import AppKit
import KeylooCore
import SwiftUI

public struct HotkeyRecorderView: View {
    private enum FocusTarget: Hashable {
        case recorder
        case clear
    }

    @Binding var keystroke: Keystroke?
    var onRecordingStateChanged: ((Bool) -> Void)?

    @State private var isCapturing = false
    @State private var eventMonitor: Any?
    @FocusState private var focusedControl: FocusTarget?
    private var metrics = KeylooScaledMetrics()

    public init(keystroke: Binding<Keystroke?>, onRecordingStateChanged: ((Bool) -> Void)? = nil) {
        self._keystroke = keystroke
        self.onRecordingStateChanged = onRecordingStateChanged
    }

    public var body: some View {
        HStack(spacing: 4) {
            Button {
                if isCapturing {
                    stopCapture(announceCancellation: true)
                } else {
                    startCapture()
                }
            } label: {
                Group {
                    if isCapturing {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: metrics.smallDotSize, height: metrics.smallDotSize)
                                Text("Type shortcut…")
                                    .font(KeylooTypography.calloutMedium)
                            }
                            Text("Esc to cancel, Delete to clear")
                                .font(KeylooTypography.caption)
                                .foregroundColor(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else if let keystroke = keystroke {
                        Text(keystroke.displayString)
                            .font(KeylooTypography.calloutRoundedSemibold)
                    } else {
                        Text("Add hotkey")
                            .font(KeylooTypography.calloutMedium)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(
                            isCapturing
                                ? KeylooTheme.accentSubtleFill
                                : Color(NSColor.controlBackgroundColor)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(
                            isCapturing
                                ? KeylooTheme.accentFill
                                : Color(NSColor.separatorColor),
                            lineWidth: isCapturing ? 1.5 : 0.8
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(Color.accentColor, lineWidth: 2.5)
                        .padding(-3)
                        .opacity(focusedControl == .recorder ? 1 : 0)
                        .allowsHitTesting(false)
                )
            }
            .buttonStyle(.plain)
            .focused($focusedControl, equals: .recorder)
            .accessibilityLabel("Hotkey recorder")
            .accessibilityValue(accessibilityValueText)
            .accessibilityHint(accessibilityHintText)

            if keystroke != nil && !isCapturing {
                Button {
                    clearHotkey()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(KeylooTypography.controlIcon)
                        .foregroundColor(.secondary)
                        .padding(2)
                }
                .buttonStyle(.plain)
                .focused($focusedControl, equals: .clear)
                .overlay(
                    Circle()
                        .stroke(Color.accentColor, lineWidth: 2)
                        .padding(-2)
                        .opacity(focusedControl == .clear ? 1 : 0)
                        .allowsHitTesting(false)
                )
                .help("Clear hotkey")
                .accessibilityLabel("Clear hotkey")
            }
        }
        .onChange(of: focusedControl) { newFocus in
            if isCapturing && newFocus != .recorder {
                stopCapture(announceCancellation: true)
            }
        }
        .onDisappear {
            stopCapture(announceCancellation: false)
        }
    }

    private var accessibilityValueText: String {
        if isCapturing {
            return "Recording shortcut"
        } else if let keystroke = keystroke {
            return keystroke.displayString
        } else {
            return "None"
        }
    }

    private var accessibilityHintText: String {
        if isCapturing {
            return "Type a key combination, press Escape or Tab to cancel, or press Delete to clear."
        } else {
            return "Activate to record a keyboard shortcut."
        }
    }

    private func clearHotkey() {
        keystroke = nil
        announce("Hotkey cleared.")
    }

    private func startCapture() {
        stopCapture(announceCancellation: false)
        isCapturing = true
        onRecordingStateChanged?(true)
        announce("Recording shortcut. Press Escape or Tab to cancel, or Delete to clear.")

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = UInt16(event.keyCode)
            let flags = event.modifierFlags
            let mods: ModifierFlags = {
                var m: ModifierFlags = []
                if flags.contains(.control) { m.insert(.control) }
                if flags.contains(.option) { m.insert(.option) }
                if flags.contains(.shift) { m.insert(.shift) }
                if flags.contains(.command) { m.insert(.command) }
                if flags.contains(.function) { m.insert(.function) }
                return m
            }()

            switch HotkeyCaptureAction.evaluate(keyCode: code, modifiers: mods) {
            case .cancelAndPassThrough:
                stopCapture(announceCancellation: true)
                return event
            case .cancel:
                stopCapture(announceCancellation: true)
                return nil
            case .clear:
                keystroke = nil
                stopCapture(announceCancellation: false)
                announce("Hotkey cleared.")
                return nil
            case .record(let recorded):
                keystroke = recorded
                stopCapture(announceCancellation: false)
                announce("Hotkey set to \(recorded.displayString).")
                return nil
            case .ignore:
                return nil
            }
        }
    }

    private func stopCapture(announceCancellation: Bool = false) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if isCapturing {
            isCapturing = false
            onRecordingStateChanged?(false)
            if announceCancellation {
                announce("Shortcut recording cancelled.")
            }
        }
    }

    private func announce(_ message: String) {
        DispatchQueue.main.async {
            NSAccessibility.post(
                element: NSApplication.shared,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: message,
                    .priority: NSAccessibilityPriorityLevel.high.rawValue
                ]
            )
        }
    }
}
