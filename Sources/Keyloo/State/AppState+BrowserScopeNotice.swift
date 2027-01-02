import AppKit
import Combine
import Foundation
import KeylooCore
import KeylooEngine

@MainActor
internal struct BrowserScopeNoticeTimerState {
    var dismissTask: Task<Void, Never>?
    var dismissDelay: TimeInterval = AppState.browserScopeNoticeAutoDismissSeconds
    var isHovering: Bool = false
    var autoDismissDelayOverride: TimeInterval?
}

@MainActor
extension AppState {
    public static let browserScopeNoticeAutoDismissSeconds: TimeInterval = 8.0
    public static let unsupportedBrowserNoticeAutoDismissSeconds: TimeInterval = 6.0

    internal func setupBrowserScopeObservers() {
        shortcutRecognizer.onWebsiteScopeBlocked = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.handleWebsiteScopeBlocked(reason)
            }
        }

        permissions.$automationStatus
            .removeDuplicates()
            .sink { [weak self] status in
                guard let self = self else { return }
                if status == .granted {
                    self.browserHostCache.clearAutomationDeniedState(refreshIfActive: true)
                    self.shortcutRecognizer.resetWebsiteScopeBlockedThrottle()
                    if case .automationDenied = self.feedbackStore.browserScopeNotice?.kind {
                        self.dismissBrowserScopeNotice()
                    }
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.browserHostCache.clearAutomationDeniedState(refreshIfActive: true)
                self.shortcutRecognizer.resetWebsiteScopeBlockedThrottle()
            }
            .store(in: &cancellables)
    }

    public func handleWebsiteScopeBlocked(_ reason: WebsiteScopeBlockedReason) {
        let notice: BrowserScopeNotice
        let dismissDelay: TimeInterval

        switch reason {
        case .automationDenied(let bundleID):
            let browserName = Self.displayNameForBrowser(bundleID: bundleID)
            notice = BrowserScopeNotice(
                kind: .automationDenied(bundleID: bundleID),
                title: "Automation Permission Needed",
                message:
                    "Allow Keyloo to control \(browserName) in System Settings → Privacy & Security → Automation "
                    + "to run website hotkeys.",
                showsOpenSettingsButton: true
            )
            dismissDelay = Self.browserScopeNoticeAutoDismissSeconds

        case .unsupportedBrowser(let bundleID):
            let browserName = Self.displayNameForBrowser(bundleID: bundleID)
            notice = BrowserScopeNotice(
                kind: .unsupportedBrowser(bundleID: bundleID),
                title: "Unsupported Browser",
                message:
                    "Website hotkeys are not supported in \(browserName). "
                    + "Use Safari, Chrome, Arc, Brave, Edge, Firefox, Zen, Vivaldi, or Orion.",
                showsOpenSettingsButton: false
            )
            dismissDelay = Self.unsupportedBrowserNoticeAutoDismissSeconds
        }

        let effectiveDelay = browserScopeNoticeState.autoDismissDelayOverride ?? dismissDelay
        browserScopeNoticeState.dismissDelay = effectiveDelay
        if !notice.showsOpenSettingsButton {
            browserScopeNoticeState.isHovering = false
        }
        feedbackStore.browserScopeNotice = notice
        updateHUDVisibility()
        AccessibilityAnnouncer.shared.announce("\(notice.title). \(notice.message)", priority: .high)
        scheduleBrowserScopeNoticeAutoDismiss(for: notice.id, delaySeconds: effectiveDelay)
    }

    public func openAutomationSettingsFromNotice() {
        permissions.openAutomationSettings()
        dismissBrowserScopeNotice()
    }

    public func dismissBrowserScopeNotice() {
        browserScopeNoticeState.dismissTask?.cancel()
        browserScopeNoticeState.dismissTask = nil
        browserScopeNoticeState.isHovering = false
        if feedbackStore.browserScopeNotice != nil {
            feedbackStore.browserScopeNotice = nil
            updateHUDVisibility()
        }
    }

    public func setBrowserScopeNoticeHovering(_ hovering: Bool) {
        guard let notice = feedbackStore.browserScopeNotice, notice.showsOpenSettingsButton else {
            browserScopeNoticeState.isHovering = false
            return
        }
        browserScopeNoticeState.isHovering = hovering
        if hovering {
            browserScopeNoticeState.dismissTask?.cancel()
            browserScopeNoticeState.dismissTask = nil
        } else {
            scheduleBrowserScopeNoticeAutoDismiss(
                for: notice.id,
                delaySeconds: browserScopeNoticeState.dismissDelay
            )
        }
    }

    private func scheduleBrowserScopeNoticeAutoDismiss(for noticeID: UUID, delaySeconds: TimeInterval) {
        browserScopeNoticeState.dismissTask?.cancel()
        guard let notice = feedbackStore.browserScopeNotice,
            notice.id == noticeID,
            !(browserScopeNoticeState.isHovering && notice.showsOpenSettingsButton)
        else {
            return
        }
        let delayNanoseconds = UInt64(max(0.1, delaySeconds) * 1_000_000_000)
        browserScopeNoticeState.dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self,
                !Task.isCancelled,
                let currentNotice = self.feedbackStore.browserScopeNotice,
                currentNotice.id == noticeID,
                !(self.browserScopeNoticeState.isHovering && currentNotice.showsOpenSettingsButton)
            else {
                return
            }
            self.dismissBrowserScopeNotice()
        }
    }

    internal static func displayNameForBrowser(bundleID: String) -> String {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
            let name = running.localizedName,
            !name.isEmpty
        {
            return name
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = appURL.deletingPathExtension().lastPathComponent
            if !name.isEmpty {
                return name
            }
        }
        switch bundleID.lowercased() {
        case "com.apple.safari":
            return "Safari"
        case "com.apple.safaritechnologypreview":
            return "Safari Technology Preview"
        case "com.google.chrome":
            return "Google Chrome"
        case "com.google.chrome.canary":
            return "Google Chrome Canary"
        case "company.thebrowser.browser":
            return "Arc"
        case "com.brave.browser":
            return "Brave Browser"
        case "com.microsoft.edgemac":
            return "Microsoft Edge"
        case "com.vivaldi.vivaldi":
            return "Vivaldi"
        case "com.kagi.kagimacos":
            return "Orion"
        default:
            return "this browser"
        }
    }
}
