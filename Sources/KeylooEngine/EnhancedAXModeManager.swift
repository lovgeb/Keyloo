import AppKit
import ApplicationServices
import Foundation

/// Automatically enables `AXEnhancedUserInterface` and `AXManualAccessibility` on Electron/Chromium apps
/// when they activate so deep accessibility trees become readable during recording and playback.
public final class EnhancedAXModeManager {
    private var observer: NSObjectProtocol?

    private static let knownBundleFragments: [String] = [
        "com.google.chrome",
        "org.chromium",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "company.thebrowser.browser", // Arc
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

    public init() {}

    deinit {
        stop()
    }

    public func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.enableIfAppropriate(for: app)
        }
        if let front = NSWorkspace.shared.frontmostApplication {
            enableIfAppropriate(for: front)
        }
    }

    public func stop() {
        if let observer = observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }

    public func enableIfAppropriate(for app: NSRunningApplication) {
        guard AXIsProcessTrusted() else { return }
        guard let bundleID = app.bundleIdentifier?.lowercased() else { return }
        guard Self.knownBundleFragments.contains(where: { bundleID.contains($0) }) else { return }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
