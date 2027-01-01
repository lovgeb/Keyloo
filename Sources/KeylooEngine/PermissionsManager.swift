import AppKit
import ApplicationServices
import Combine
import Foundation

/// Live Automation (AppleEvents) permission state determined without prompting the user.
public enum AutomationPermissionStatus: Equatable, Sendable {
    case unknown
    case granted
    case denied
    case notDetermined
}

@MainActor
public final class PermissionsManager: ObservableObject {
    @Published public private(set) var isAccessibilityTrusted: Bool = false
    @Published public private(set) var automationStatus: AutomationPermissionStatus = .unknown

    public var isAutomationGranted: Bool? {
        switch automationStatus {
        case .granted:
            return true
        case .denied:
            return false
        case .unknown, .notDetermined:
            return nil
        }
    }

    private static let defaultAutomationBrowserBundleIDs: [String] = [
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac"
    ]

    private let trustProvider: () -> Bool
    private let promptTrustProvider: () -> Bool
    private let openAccessibilitySettingsHandler: () -> Void
    private let automationStatusProvider: (@Sendable () -> AutomationPermissionStatus)?
    private let automationCheckQueue: DispatchQueue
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
            automationStatusProvider: {
                PermissionsManager.checkAutomationPermission()
            },
            notificationCenter: .default
        )
    }

    init(
        trustProvider: @escaping () -> Bool,
        promptTrustProvider: @escaping () -> Bool = { false },
        openAccessibilitySettingsHandler: @escaping () -> Void = {},
        automationStatusProvider: (@Sendable () -> AutomationPermissionStatus)? = nil,
        automationCheckQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.permissions.automation",
            qos: .utility
        ),
        notificationCenter: NotificationCenter = .default
    ) {
        self.trustProvider = trustProvider
        self.promptTrustProvider = promptTrustProvider
        self.openAccessibilitySettingsHandler = openAccessibilitySettingsHandler
        self.automationStatusProvider = automationStatusProvider
        self.automationCheckQueue = automationCheckQueue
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
        refreshAutomationStatus()
    }

    /// Queries macOS Automation permission asynchronously on a background queue without prompting.
    public func refreshAutomationStatus() {
        guard let provider = automationStatusProvider else { return }
        automationCheckQueue.async { [weak self] in
            let status = provider()
            Task { @MainActor [weak self] in
                self?.updateAutomationStatus(status)
            }
        }
    }

    private func updateAutomationStatus(_ status: AutomationPermissionStatus) {
        if automationStatus != status {
            automationStatus = status
        }
    }

    /// Performs a non-prompting `AEDeterminePermissionToAutomateTarget` check (`askUserIfNeeded: false`)
    /// against running scriptable browsers (or the default supported browsers if none are running).
    public nonisolated static func checkAutomationPermission(
        targetBundleIDs: [String]? = nil
    ) -> AutomationPermissionStatus {
        let targets: [String]
        if let explicitTargets = targetBundleIDs {
            targets = explicitTargets
        } else {
            let runningScriptable = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
                guard let id = app.bundleIdentifier,
                    ActiveBrowserHostCache.isScriptableBrowser(bundleID: id)
                else {
                    return nil
                }
                return id
            }
            targets = runningScriptable.isEmpty ? defaultAutomationBrowserBundleIDs : runningScriptable
        }

        let statuses: [OSStatus] = targets.compactMap { bundleID -> OSStatus? in
            let descriptor = NSAppleEventDescriptor(bundleIdentifier: bundleID)
            guard let aeDesc = descriptor.aeDesc else {
                return nil
            }
            return AEDeterminePermissionToAutomateTarget(
                aeDesc,
                AEEventClass(typeWildCard),
                AEEventID(typeWildCard),
                false
            )
        }
        return automationStatus(fromOSStatuses: statuses)
    }

    internal nonisolated static func automationStatus(
        fromOSStatuses statuses: [OSStatus]
    ) -> AutomationPermissionStatus {
        let deniedCode = OSStatus(errAEEventNotPermitted)
        let consentRequiredCode = OSStatus(errAEEventWouldRequireUserConsent)
        let grantedCode = OSStatus(noErr)

        if statuses.contains(deniedCode) {
            return .denied
        }
        if statuses.contains(grantedCode) {
            return .granted
        }
        if statuses.contains(consentRequiredCode) {
            return .notDetermined
        }
        return .unknown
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
