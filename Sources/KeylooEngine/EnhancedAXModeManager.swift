import AppKit
import ApplicationServices
import Foundation

/// Automatically enables `AXEnhancedUserInterface` and `AXManualAccessibility` on Electron/Chromium apps
/// when they activate so deep accessibility trees become readable during recording and playback.
/// Accessibility IPC is dispatched asynchronously on a serial background queue and deduplicated per PID
/// until process termination so app activation never blocks the main thread or global event tap.
public final class EnhancedAXModeManager: @unchecked Sendable {
    public typealias TrustProvider = @Sendable () -> Bool
    public typealias AttributeSetter = @Sendable (_ pid: pid_t, _ attribute: String) -> AXError

    private static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"
    private static let manualAccessibilityAttribute = "AXManualAccessibility"

    private static let knownBundleFragments: [String] = [
        "com.google.chrome",
        "org.chromium",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "company.thebrowser.browser",  // Arc
        "com.microsoft.vscode",
        "com.todesktop",
        "com.tinyspeck.slackmacgap",
        "com.figma.desktop",
        "notion.id",
        "md.obsidian",
        "com.spotify.client",
        "com.hnc.discord",
        "com.linear",
        "electron"
    ]

    private let lock = NSLock()
    private var activateObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var enabledPIDs: Set<pid_t> = []
    private var inFlightPIDs: Set<pid_t> = []

    private let workerQueue: DispatchQueue
    private let notificationCenter: NotificationCenter
    private let trustProvider: TrustProvider
    private let attributeSetter: AttributeSetter

    public init(
        workerQueue: DispatchQueue = DispatchQueue(
            label: "app.keyloo.enhanced-ax",
            qos: .utility
        ),
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        trustProvider: @escaping TrustProvider = { AXIsProcessTrusted() },
        attributeSetter: @escaping AttributeSetter = { pid, attribute in
            let axApp = AXUIElementCreateApplication(pid)
            return AXUIElementSetAttributeValue(axApp, attribute as CFString, kCFBooleanTrue)
        }
    ) {
        self.workerQueue = workerQueue
        self.notificationCenter = notificationCenter
        self.trustProvider = trustProvider
        self.attributeSetter = attributeSetter
    }

    deinit {
        stop()
    }

    public func start() {
        lock.lock()
        let alreadyStarted = activateObserver != nil
        lock.unlock()
        guard !alreadyStarted else { return }

        let newActivateObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.enableIfAppropriate(for: app)
        }

        let newTerminateObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.handleApplicationTerminated(processIdentifier: app.processIdentifier)
        }

        var duplicateObservers: [NSObjectProtocol] = []
        lock.lock()
        if activateObserver == nil {
            activateObserver = newActivateObserver
            terminateObserver = newTerminateObserver
        } else {
            duplicateObservers = [newActivateObserver, newTerminateObserver]
        }
        lock.unlock()

        for duplicate in duplicateObservers {
            notificationCenter.removeObserver(duplicate)
        }

        if duplicateObservers.isEmpty, let front = NSWorkspace.shared.frontmostApplication {
            enableIfAppropriate(for: front)
        }
    }

    public func stop() {
        let removedActivate: NSObjectProtocol?
        let removedTerminate: NSObjectProtocol?

        lock.lock()
        removedActivate = activateObserver
        removedTerminate = terminateObserver
        activateObserver = nil
        terminateObserver = nil
        enabledPIDs.removeAll()
        inFlightPIDs.removeAll()
        lock.unlock()

        if let removedActivate = removedActivate {
            notificationCenter.removeObserver(removedActivate)
        }
        if let removedTerminate = removedTerminate {
            notificationCenter.removeObserver(removedTerminate)
        }
    }

    public func enableIfAppropriate(for app: NSRunningApplication) {
        enableIfAppropriate(
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier
        )
    }

    internal func enableIfAppropriate(bundleIdentifier: String?, processIdentifier: pid_t) {
        guard trustProvider() else { return }
        guard processIdentifier > 0 else { return }
        guard let bundleID = bundleIdentifier?.lowercased() else { return }
        guard Self.knownBundleFragments.contains(where: { bundleID.contains($0) }) else { return }

        lock.lock()
        if enabledPIDs.contains(processIdentifier) || inFlightPIDs.contains(processIdentifier) {
            lock.unlock()
            return
        }
        inFlightPIDs.insert(processIdentifier)
        lock.unlock()

        workerQueue.async { [weak self] in
            guard let self = self else { return }
            let enhancedResult = self.attributeSetter(processIdentifier, Self.enhancedUserInterfaceAttribute)
            let manualResult = self.attributeSetter(processIdentifier, Self.manualAccessibilityAttribute)
            let succeeded = (enhancedResult == .success || manualResult == .success)

            self.lock.lock()
            let wasInFlight = self.inFlightPIDs.remove(processIdentifier) != nil
            if wasInFlight && succeeded {
                self.enabledPIDs.insert(processIdentifier)
            }
            self.lock.unlock()
        }
    }

    internal func handleApplicationTerminated(processIdentifier: pid_t) {
        lock.lock()
        enabledPIDs.remove(processIdentifier)
        inFlightPIDs.remove(processIdentifier)
        lock.unlock()
    }
}
