import AppKit
import ApplicationServices
import Combine
import Foundation

@MainActor
public final class PermissionsManager: ObservableObject {
    @Published public private(set) var isAccessibilityTrusted: Bool = false

    private let trustProvider: () -> Bool
    private let promptTrustProvider: () -> Bool
    private let openAccessibilitySettingsHandler: () -> Void
    private let notificationCenter: NotificationCenter

    private var timer: Timer?
    private var didBecomeActiveObserver: NSObjectProtocol?
    private var isMonitoring: Bool = false
    private var pollingInterval: TimeInterval = 1.5
    private var hasPromptedWhileUntrusted: Bool = false

    private static let accessibilitySettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    var isPollingTimerActive: Bool {
        timer?.isValid == true
    }

    var hasDidBecomeActiveObserver: Bool {
        didBecomeActiveObserver != nil
    }

    public convenience init() {
        self.init(
            trustProvider: { AXIsProcessTrusted() },
            promptTrustProvider: {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                let options: NSDictionary = [key: true]
                return AXIsProcessTrustedWithOptions(options)
            },
            openAccessibilitySettingsHandler: {
                if let url = URL(string: Self.accessibilitySettingsURL) {
                    NSWorkspace.shared.open(url)
                }
            },
            notificationCenter: .default
        )
    }

    init(
        trustProvider: @escaping () -> Bool,
        promptTrustProvider: @escaping () -> Bool = { false },
        openAccessibilitySettingsHandler: @escaping () -> Void = {},
        notificationCenter: NotificationCenter = .default
    ) {
        self.trustProvider = trustProvider
        self.promptTrustProvider = promptTrustProvider
        self.openAccessibilitySettingsHandler = openAccessibilitySettingsHandler
        self.notificationCenter = notificationCenter
        refresh()
    }

    deinit {
        timer?.invalidate()
        if let observer = didBecomeActiveObserver {
            notificationCenter.removeObserver(observer)
        }
    }

    public func refresh() {
        updateTrustStatus(trustProvider())
    }

    public func startMonitoring(interval: TimeInterval = 1.5) {
        isMonitoring = true
        pollingInterval = interval
        registerDidBecomeActiveObserverIfNeeded()
        stopPollingTimer()
        refresh()
    }

    public func stopMonitoring() {
        isMonitoring = false
        stopPollingTimer()
        if let observer = didBecomeActiveObserver {
            notificationCenter.removeObserver(observer)
            didBecomeActiveObserver = nil
        }
    }

    public func requestAccessibilityPrompt() {
        if hasPromptedWhileUntrusted {
            refresh()
            if !isAccessibilityTrusted {
                openAccessibilitySettings()
            }
            return
        }
        let trusted = promptTrustProvider()
        updateTrustStatus(trusted)
        if !trusted {
            hasPromptedWhileUntrusted = true
        }
    }

    private func updateTrustStatus(_ trusted: Bool) {
        if trusted {
            hasPromptedWhileUntrusted = false
        }
        if isAccessibilityTrusted != trusted {
            isAccessibilityTrusted = trusted
        }
        updatePollingTimerState()
    }

    private func updatePollingTimerState() {
        guard isMonitoring else {
            stopPollingTimer()
            return
        }
        if isAccessibilityTrusted {
            stopPollingTimer()
        } else if timer == nil || timer?.isValid == false {
            startPollingTimer(interval: pollingInterval)
        }
    }

    private func startPollingTimer(interval: TimeInterval) {
        stopPollingTimer()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    private func stopPollingTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func registerDidBecomeActiveObserverIfNeeded() {
        guard didBecomeActiveObserver == nil else { return }
        didBecomeActiveObserver = notificationCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        }
    }

    public func openAccessibilitySettings() {
        openAccessibilitySettingsHandler()
    }

    public func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
