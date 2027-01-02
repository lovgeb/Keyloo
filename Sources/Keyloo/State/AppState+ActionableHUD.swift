import AppKit
import Combine
import Foundation
import KeylooCore
import KeylooEngine

@MainActor
extension AppState {
    internal func setupActionableHUDObservers() {
        runner.$lastFailure
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] failure in
                guard let self = self else { return }
                if let failure {
                    self.resetActionableHUDInteractionStateForNewNotice()
                    self.updateHUDVisibility()
                    let stepLabel = failure.failedStepIndex.map { " at step \($0)" } ?? ""
                    AccessibilityAnnouncer.shared.announce(
                        "Macro \(failure.macroName) failed\(stepLabel): \(failure.message)",
                        priority: .high
                    )
                    self.autoFocusHUDIfVoiceOverEnabled()
                    self.scheduleErrorHUDAutoDismiss(for: failure.id)
                } else {
                    self.errorHUDDismissTask?.cancel()
                    self.errorHUDDismissTask = nil
                    self.feedbackStore.isActionableHUDHovering = false
                    self.feedbackStore.isActionableHUDPinned = false
                    self.updateHUDVisibility()
                }
            }
            .store(in: &cancellables)
    }

    public var hasActionableHUDNotice: Bool {
        !recorder.isRecording
            && !runner.isWaitingForCyborg
            && !runner.isRunning
            && (runner.lastFailure != nil || feedbackStore.browserScopeNotice != nil)
    }

    public var isActionableHUDAutoDismissPaused: Bool {
        feedbackStore.isActionableHUDHovering
            || feedbackStore.isActionableHUDFocused
            || feedbackStore.isActionableHUDPinned
            || isVoiceOverEnabledProvider()
    }

    public var isActionableHUDPinned: Bool {
        feedbackStore.isActionableHUDPinned
    }

    public var effectiveActionableHUDAutoDismissSeconds: TimeInterval? {
        guard preferences.autoDismissActionableHUD else { return nil }
        return KeylooPreferences.clampedActionableHUDAutoDismissSeconds(
            preferences.actionableHUDAutoDismissSeconds
        )
    }

    public var isErrorHUDAutoDismissScheduled: Bool {
        errorHUDDismissTask != nil
    }

    public var isBrowserScopeNoticeAutoDismissScheduled: Bool {
        browserScopeNoticeDismissTask != nil
    }

    public var canTriggerHUDPrimaryRecovery: Bool {
        guard hasActionableHUDNotice else { return false }
        if runner.lastFailure != nil {
            return true
        }
        return feedbackStore.browserScopeNotice?.showsOpenSettingsButton == true
    }

    public var hudPrimaryRecoveryTitle: String {
        if let failure = runner.lastFailure {
            if failure.errorKind == .accessibilityPermissionMissing {
                return "Open Accessibility Settings"
            }
            return "Retry Failed Macro"
        }
        if feedbackStore.browserScopeNotice?.showsOpenSettingsButton == true {
            return "Open Automation Settings"
        }
        return "Retry / Open Settings"
    }

    public var canInspectActiveHUDFailure: Bool {
        guard hasActionableHUDNotice, let failure = runner.lastFailure else { return false }
        return failure.errorKind != .accessibilityPermissionMissing
    }

    @discardableResult
    public func focusHUDIfActionable() -> Bool {
        guard hasActionableHUDNotice else { return false }
        if activeAppWhenHUDFocused == nil, !feedbackStore.isActionableHUDFocused {
            let front = NSWorkspace.shared.frontmostApplication
            let frontRef = front.map { AXElementInspector.appReference(from: $0) }
            let context = QuickLauncherContext.resolve(
                frontmostApp: frontRef,
                selfBundleID: Bundle.main.bundleIdentifier,
                cachedWebsiteHost: nil
            )
            activeAppWhenHUDFocused = context.activeApp
        }
        onFocusHUD?()
        return true
    }

    internal func autoFocusHUDIfVoiceOverEnabled() {
        guard isVoiceOverEnabledProvider(), hasActionableHUDNotice else { return }
        focusHUDIfActionable()
    }

    public func setActionableHUDHovering(_ hovering: Bool) {
        guard feedbackStore.isActionableHUDHovering != hovering else { return }
        feedbackStore.isActionableHUDHovering = hovering
        resyncActionableHUDAutoDismiss()
    }

    public func setErrorHUDHovering(_ hovering: Bool) {
        setActionableHUDHovering(hovering)
    }

    public func setActionableHUDFocused(_ focused: Bool) {
        if feedbackStore.isActionableHUDFocused != focused {
            feedbackStore.isActionableHUDFocused = focused
        }
        if !focused {
            activeAppWhenHUDFocused = nil
        }
        resyncActionableHUDAutoDismiss()
    }

    public func toggleActionableHUDPinned() {
        setActionableHUDPinned(!feedbackStore.isActionableHUDPinned)
    }

    public func setActionableHUDPinned(_ pinned: Bool) {
        guard feedbackStore.isActionableHUDPinned != pinned else { return }
        feedbackStore.isActionableHUDPinned = pinned
        resyncActionableHUDAutoDismiss()
    }

    public func resyncActionableHUDAutoDismiss() {
        if let failure = runner.lastFailure {
            scheduleErrorHUDAutoDismiss(for: failure.id)
        } else {
            errorHUDDismissTask?.cancel()
            errorHUDDismissTask = nil
        }

        if let notice = feedbackStore.browserScopeNotice {
            scheduleBrowserScopeNoticeAutoDismiss(for: notice.id)
        } else {
            browserScopeNoticeDismissTask?.cancel()
            browserScopeNoticeDismissTask = nil
        }
    }

    internal func resetActionableHUDInteractionStateForNewNotice() {
        feedbackStore.isActionableHUDHovering = false
        feedbackStore.isActionableHUDPinned = false
    }

    internal func scheduleErrorHUDAutoDismiss(for failureID: UUID) {
        errorHUDDismissTask?.cancel()
        errorHUDDismissTask = nil
        guard runner.lastFailure?.id == failureID,
            !isActionableHUDAutoDismissPaused,
            let delaySeconds = effectiveActionableHUDAutoDismissSeconds
        else {
            return
        }
        let delayNanoseconds = UInt64(max(0.1, delaySeconds) * 1_000_000_000)
        errorHUDDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self,
                !Task.isCancelled,
                !self.isActionableHUDAutoDismissPaused,
                self.effectiveActionableHUDAutoDismissSeconds != nil,
                self.runner.lastFailure?.id == failureID
            else {
                return
            }
            self.dismissRunFailure(restorePreviousApp: false)
        }
    }

    public func dismissRunFailure(restorePreviousApp: Bool = false) {
        let previousApp = activeAppWhenHUDFocused
        let shouldRestore = restorePreviousApp && previousApp != nil
        errorHUDDismissTask?.cancel()
        errorHUDDismissTask = nil
        feedbackStore.isActionableHUDHovering = false
        feedbackStore.isActionableHUDPinned = false
        if shouldRestore {
            activeAppWhenHUDFocused = nil
        }
        runner.clearLastFailure()
        updateHUDVisibility()
        if shouldRestore {
            reactivateApp(previousApp)
        }
    }

    public func dismissActiveActionableHUD(restorePreviousApp: Bool = false) {
        if runner.lastFailure != nil {
            dismissRunFailure(restorePreviousApp: restorePreviousApp)
        } else if feedbackStore.browserScopeNotice != nil {
            dismissBrowserScopeNotice(restorePreviousApp: restorePreviousApp)
        } else if restorePreviousApp, let previousApp = activeAppWhenHUDFocused {
            activeAppWhenHUDFocused = nil
            reactivateApp(previousApp)
        }
    }

    public func triggerHUDPrimaryRecovery() {
        guard hasActionableHUDNotice else { return }
        if let failure = runner.lastFailure {
            if failure.errorKind == .accessibilityPermissionMissing {
                activeAppWhenHUDFocused = nil
                permissions.openAccessibilitySettings()
                dismissRunFailure(restorePreviousApp: false)
            } else {
                retryFailedMacro(failure)
            }
            return
        }
        if feedbackStore.browserScopeNotice?.showsOpenSettingsButton == true {
            openAutomationSettingsFromNotice()
        }
    }

    public func inspectActiveHUDFailure() {
        guard canInspectActiveHUDFailure, let failure = runner.lastFailure else { return }
        inspectFailure(failure)
    }

    public func inspectFailure(_ failure: MacroRunFailure) {
        activeAppWhenHUDFocused = nil
        selectedMacroID = failure.macroID
        if let actionID = failure.failedActionID {
            selectionStore.highlightAction(actionID)
        }
        onShowMainWindow?()
    }

    public func highlightAction(id actionID: UUID, in macroID: UUID) {
        if selectedMacroID != macroID {
            selectedMacroID = macroID
        }
        selectionStore.highlightAction(actionID)
    }

    public func retryFailedMacro(_ failure: MacroRunFailure) {
        let previousApp = activeAppWhenHUDFocused
        activeAppWhenHUDFocused = nil
        guard let macro = macros.first(where: { $0.id == failure.macroID }) else {
            dismissRunFailure(restorePreviousApp: previousApp != nil)
            showToast("That macro no longer exists")
            return
        }
        errorHUDDismissTask?.cancel()
        errorHUDDismissTask = nil
        feedbackStore.isActionableHUDHovering = false
        feedbackStore.isActionableHUDPinned = false
        if reactivateApp(previousApp) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                self.runMacro(macro)
            }
        } else {
            runMacro(macro)
        }
    }
}
