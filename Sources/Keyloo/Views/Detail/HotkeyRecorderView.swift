import AppKit
import KeylooCore
import SwiftUI

@MainActor
public struct HotkeyRecorderView: View {
    private enum FocusTarget: Hashable {
        case recorder
        case clear
    }

    @Binding private var keystroke: Keystroke?
    public let mode: HotkeyRecorderMode
    public let accessibilityContext: String?
    private let onRecordingStateChanged: ((Bool) -> Void)?

    @ObservedObject private var coordinator: HotkeyCaptureCoordinator
    @State private var recorderID = UUID()
    @State private var anchorView: NSView?
    @FocusState private var focusedControl: FocusTarget?
    private var metrics = KeylooScaledMetrics()

    public var allowsClear: Bool {
        mode == .clearableShortcut
    }

    private var isCapturing: Bool {
        coordinator.isCapturing(recorderID)
    }

    /// Clearable shortcut mode for optional shortcut bindings (`Binding<Keystroke?>`).
    public init(
        keystroke: Binding<Keystroke?>,
        allowsClear: Bool = true,
        coordinator: HotkeyCaptureCoordinator = .shared,
        accessibilityContext: String? = nil,
        onRecordingStateChanged: ((Bool) -> Void)? = nil
    ) {
        self._keystroke = keystroke
        self.mode = allowsClear ? .clearableShortcut : .requiredKeystroke
        self.accessibilityContext = accessibilityContext
        self._coordinator = ObservedObject(wrappedValue: coordinator)
        self.onRecordingStateChanged = onRecordingStateChanged
    }

    /// Required keystroke mode for non-optional keystroke bindings (`Binding<Keystroke>`).
    /// Hides the Clear button and records unmodified Escape and Delete as valid keystrokes.
    public init(
        requiredKeystroke: Binding<Keystroke>,
        coordinator: HotkeyCaptureCoordinator = .shared,
        accessibilityContext: String? = nil,
        onRecordingStateChanged: ((Bool) -> Void)? = nil
    ) {
        self._keystroke = Binding(
            get: { requiredKeystroke.wrappedValue },
            set: { updated in
                if let updated {
                    requiredKeystroke.wrappedValue = updated
                }
            }
        )
        self.mode = .requiredKeystroke
        self.accessibilityContext = accessibilityContext
        self._coordinator = ObservedObject(wrappedValue: coordinator)
        self.onRecordingStateChanged = onRecordingStateChanged
    }

    public var body: some View {
        HStack(spacing: 4) {
            Button {
                if isCapturing {
                    coordinator.stopCapture(for: recorderID, announceCancellation: true)
                } else {
                    startCapture()
                }
            } label: {
                KeycapBadge(
                    size: .interactive,
                    style: keycapStyle,
                    isBorderEmphasized: isCapturing
                ) {
                    if isCapturing {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(KeylooTheme.recordFill)
                                    .frame(width: metrics.smallDotSize, height: metrics.smallDotSize)
                                Text("Type shortcut…")
                                    .font(KeylooTypography.calloutMedium)
                            }
                            Text(captureCaptionText)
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
                .background(
                    HotkeyRecorderAnchorView { view in
                        if anchorView !== view {
                            anchorView = view
                        }
                    }
                )
            }
            .buttonStyle(
                InteractivePillButtonStyle(
                    cornerRadius: 7,
                    isHighlighted: isCapturing,
                    isFocused: focusedControl == .recorder
                )
            )
            .focused($focusedControl, equals: .recorder)
            .accessibilityLabel(recorderAccessibilityLabel)
            .accessibilityValue(accessibilityValueText)
            .accessibilityHint(accessibilityHintText)

            if allowsClear && keystroke != nil && !isCapturing {
                AccessibleIconButton(
                    systemImage: "xmark.circle.fill",
                    label: clearAccessibilityLabel,
                    help: clearAccessibilityLabel,
                    iconFont: KeylooTypography.controlIcon,
                    iconColor: .secondary,
                    iconPadding: 2
                ) {
                    clearHotkey()
                }
                .buttonStyle(.interactiveIcon(cornerRadius: 12, isFocused: focusedControl == .clear))
                .focused($focusedControl, equals: .clear)
            }
        }
        .onChange(of: focusedControl) { newFocus in
            if isCapturing && newFocus != .recorder {
                coordinator.stopCapture(for: recorderID, announceCancellation: true)
            }
        }
        .onDisappear {
            coordinator.stopCapture(for: recorderID, announceCancellation: false)
        }
    }

    private var normalizedAccessibilityContext: String? {
        guard let context = accessibilityContext?.trimmingCharacters(in: .whitespacesAndNewlines),
            !context.isEmpty
        else {
            return nil
        }
        return context
    }

    public var recorderAccessibilityLabel: String {
        if let context = normalizedAccessibilityContext {
            return "\(context) hotkey"
        }
        return "Hotkey recorder"
    }

    public var clearAccessibilityLabel: String {
        if let context = normalizedAccessibilityContext {
            return "Clear \(context) hotkey"
        }
        return "Clear hotkey"
    }

    private var keycapStyle: KeycapBadgeStyle {
        if isCapturing {
            return .recording
        }
        return keystroke != nil ? .standard : .placeholder
    }

    private var captureCaptionText: String {
        switch mode {
        case .clearableShortcut:
            return "Esc to cancel, Delete to clear"
        case .requiredKeystroke:
            return "Tab or click outside to cancel"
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
            switch mode {
            case .clearableShortcut:
                return "Type a key combination, press Escape or Tab to cancel, or press Delete to clear."
            case .requiredKeystroke:
                return "Type any key combination including Escape or Delete, or press Tab or click outside to cancel."
            }
        } else {
            return "Activate to record a keyboard shortcut."
        }
    }

    private func clearHotkey() {
        guard allowsClear else { return }
        keystroke = nil
        coordinator.announce("Hotkey cleared.")
    }

    private func startCapture() {
        coordinator.startCapture(
            for: recorderID,
            mode: mode,
            anchorView: anchorView,
            onRecord: { recorded in
                keystroke = recorded
            },
            onClear: {
                if allowsClear {
                    keystroke = nil
                }
            },
            onRecordingStateChanged: onRecordingStateChanged
        )
    }
}

private final class PassthroughAnchorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct HotkeyRecorderAnchorView: NSViewRepresentable {
    let onResolveView: @MainActor (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughAnchorNSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        DispatchQueue.main.async {
            onResolveView(view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolveView(nsView)
        }
    }
}
