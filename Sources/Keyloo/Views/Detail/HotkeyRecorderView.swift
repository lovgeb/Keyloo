import KeylooCore
import SwiftUI

public struct HotkeyRecorderView: View {
    @Binding var keystroke: Keystroke?
    var onRecordingStateChanged: ((Bool) -> Void)?

    @State private var isCapturing = false
    @State private var eventMonitor: Any?

    public init(keystroke: Binding<Keystroke?>, onRecordingStateChanged: ((Bool) -> Void)? = nil) {
        self._keystroke = keystroke
        self.onRecordingStateChanged = onRecordingStateChanged
    }

    public var body: some View {
        HStack(spacing: 4) {
            Button {
                if isCapturing {
                    stopCapture()
                } else {
                    startCapture()
                }
            } label: {
                HStack(spacing: 5) {
                    if isCapturing {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                        Text("Type shortcut…")
                            .font(.system(size: 12, weight: .medium))
                    } else if let keystroke = keystroke {
                        Text(keystroke.displayString)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    } else {
                        Text("Add hotkey")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(
                            isCapturing
                                ? Color(red: 0.18, green: 0.50, blue: 0.93).opacity(0.14)
                                : Color(NSColor.controlBackgroundColor)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(
                            isCapturing
                                ? Color(red: 0.18, green: 0.50, blue: 0.93)
                                : Color(NSColor.separatorColor),
                            lineWidth: isCapturing ? 1.5 : 0.8
                        )
                )
            }
            .buttonStyle(.plain)

            if keystroke != nil && !isCapturing {
                Button {
                    keystroke = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear hotkey")
            }
        }
        .onDisappear {
            stopCapture()
        }
    }

    private func startCapture() {
        stopCapture()
        isCapturing = true
        onRecordingStateChanged?(true)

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

            if code == KeyCode.escape.virtualKeyCode && mods.hotkeyComparable.isEmpty {
                stopCapture()
                return nil
            }
            if code == KeyCode.delete.virtualKeyCode && mods.hotkeyComparable.isEmpty {
                keystroke = nil
                stopCapture()
                return nil
            }
            if let key = KeyCode(keyCode: code) {
                keystroke = Keystroke(key: key, modifiers: mods)
                stopCapture()
                return nil
            }
            return nil
        }
    }

    private func stopCapture() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if isCapturing {
            isCapturing = false
            onRecordingStateChanged?(false)
        }
    }
}
