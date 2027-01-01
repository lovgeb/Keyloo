import AppKit
import KeylooCore
import SwiftUI

public struct HotkeyRecorderView: View {
    private enum FocusTarget: Hashable {
        case recorder
        case clear
    }

    @Binding var keystroke: Keystroke?
    public var allowsClear: Bool
    var onRecordingStateChanged: ((Bool) -> Void)?

    @State private var isCapturing = false
    @State private var eventMonitor: Any?
    @FocusState private var focusedControl: FocusTarget?
    private var metrics = KeylooScaledMetrics()

    public init(
        keystroke: Binding<Keystroke?>,
        allowsClear: Bool = true,
        onRecordingStateChanged: ((Bool) -> Void)? = nil
    ) {
        self._keystroke = keystroke
        self.allowsClear = allowsClear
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
                            Text(allowsClear ? "Esc to cancel, Delete to clear" : "Esc to cancel")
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
                .keylooInputBorder(cornerRadius: 7, isHighlighted: isCapturing)
            }
            .buttonStyle(.accessibleIcon(cornerRadius: 7, isFocused: focusedControl == .recorder))
            .focused($focusedControl, equals: .recorder)
            .accessibilityLabel("Hotkey recorder")
            .accessibilityValue(accessibilityValueText)
            .accessibilityHint(accessibilityHintText)

            if allowsClear && keystroke != nil && !isCapturing {
                AccessibleIconButton(
                    systemImage: "xmark.circle.fill",
                    label: "Clear hotkey",
                    help: "Clear hotkey",
                    iconFont: KeylooTypography.controlIcon,
                    iconColor: .secondary,
                    iconPadding: 2
                ) {
                    clearHotkey()
                }
                .buttonStyle(.accessibleIcon(cornerRadius: 12, isFocused: focusedControl == .clear))
                .focused($focusedControl, equals: .clear)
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
            return allowsClear
                ? "Type a key combination, press Escape or Tab to cancel, or press Delete to clear."
                : "Type a key combination, or press Escape or Tab to cancel."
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
        announce(
            allowsClear
                ? "Recording shortcut. Press Escape or Tab to cancel, or Delete to clear."
                : "Recording shortcut. Press Escape or Tab to cancel."
        )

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

            switch HotkeyCaptureAction.evaluate(keyCode: code, modifiers: mods, allowsClear: allowsClear) {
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
