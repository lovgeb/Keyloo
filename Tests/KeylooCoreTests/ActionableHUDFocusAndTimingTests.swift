import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private struct FailingHUDTestExecutor: MacroActionExecutor {
    let error: MacroRunnerError

    func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        throw error
    }
}

@MainActor
final class ActionableHUDFocusAndTimingTests: XCTestCase {
    private func makeAppState(
        macros: [Macro] = [],
        runner: MacroRunner? = nil,
        suiteName: String? = nil
    ) throws -> (AppState, UserDefaults, URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-hud-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save(macros)

        let defaultsSuite = suiteName ?? "keyloo.hud.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        defaults.removePersistentDomain(forName: defaultsSuite)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            runner: runner
        )
        appState.isVoiceOverEnabledProvider = { false }
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: defaultsSuite)
            try? FileManager.default.removeItem(at: tempDir)
        }

        return (appState, defaults, tempDir)
    }

    private func waitForCondition(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        condition: @MainActor () -> Bool
    ) async {
        let step: UInt64 = 20_000_000
        var elapsed: UInt64 = 0
        while !condition(), elapsed < timeoutNanoseconds {
            try? await Task.sleep(nanoseconds: step)
            elapsed += step
        }
    }

    func testHUDPanelCanBecomeKeyTogglesActionableAndPassive() async throws {
        let failingMacro = Macro(
            name: "Submit Form",
            actions: [MacroAction(kind: .manualWait(seconds: 0.01))]
        )
        let cyborgMacro = Macro(
            name: "Wait For Input",
            actions: [MacroAction(kind: .cyborgWait(prompt: "Enter code", continueOnEnter: false))]
        )
        let runner = MacroRunner(executor: FailingHUDTestExecutor(error: .elementNotFound("Submit")))
        let (appState, _, _) = try makeAppState(macros: [failingMacro, cyborgMacro], runner: runner)
        let panel = FloatingHUDPanel(appState: appState)

        // Idle -> passive
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)

        // Toast -> passive
        appState.feedbackStore.statusMessage = "Copied"
        XCTAssertFalse(panel.canBecomeKey)
        appState.feedbackStore.statusMessage = nil

        // Browser scope notice -> actionable
        appState.handleWebsiteScopeBlocked(.automationDenied(bundleID: "com.apple.Safari"))
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        appState.dismissBrowserScopeNotice()
        XCTAssertFalse(panel.canBecomeKey)

        // Execution failure -> actionable
        appState.runMacro(failingMacro)
        await waitForCondition { appState.runner.lastFailure != nil }
        XCTAssertNotNil(appState.runner.lastFailure)
        XCTAssertTrue(panel.canBecomeKey)

        // Running / Cyborg Wait -> passive even if previous failure was active
        appState.runMacro(cyborgMacro)
        await waitForCondition { appState.runner.isWaitingForCyborg }
        XCTAssertTrue(appState.runner.isRunning)
        XCTAssertTrue(appState.runner.isWaitingForCyborg)
        XCTAssertFalse(panel.canBecomeKey)

        appState.runner.abort()
        await waitForCondition { !appState.runner.isRunning }
        XCTAssertFalse(panel.canBecomeKey)
    }

    func testFailureAutoDismissPausesOnAllConditionsAndDisable() async throws {
        let failingMacro = Macro(
            name: "Click Missing Button",
            actions: [MacroAction(kind: .manualWait(seconds: 0.01))]
        )
        let runner = MacroRunner(executor: FailingHUDTestExecutor(error: .elementNotFound("Save")))
        let (appState, _, _) = try makeAppState(macros: [failingMacro], runner: runner)

        var voiceOverEnabled = false
        appState.isVoiceOverEnabledProvider = { voiceOverEnabled }

        appState.runMacro(failingMacro)
        await waitForCondition { appState.runner.lastFailure != nil && appState.isErrorHUDAutoDismissScheduled }
        XCTAssertTrue(appState.isErrorHUDAutoDismissScheduled)
        XCTAssertEqual(appState.effectiveActionableHUDAutoDismissSeconds, 8.0)

        // Pause on hover
        appState.setActionableHUDHovering(true)
        XCTAssertTrue(appState.isActionableHUDAutoDismissPaused)
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)

        // Add key focus, then clear hover -> still paused
        appState.setActionableHUDFocused(true)
        appState.setActionableHUDHovering(false)
        XCTAssertTrue(appState.isActionableHUDAutoDismissPaused)
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)

        // Add pin, then clear key focus -> still paused
        appState.setActionableHUDPinned(true)
        appState.setActionableHUDFocused(false)
        XCTAssertTrue(appState.isActionableHUDAutoDismissPaused)
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)

        // Clear pin -> all pause conditions clear -> timer resumes
        appState.setActionableHUDPinned(false)
        XCTAssertFalse(appState.isActionableHUDAutoDismissPaused)
        XCTAssertTrue(appState.isErrorHUDAutoDismissScheduled)

        // Pause while VoiceOver is enabled
        voiceOverEnabled = true
        appState.resyncActionableHUDAutoDismiss()
        XCTAssertTrue(appState.isActionableHUDAutoDismissPaused)
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)

        voiceOverEnabled = false
        appState.resyncActionableHUDAutoDismiss()
        XCTAssertFalse(appState.isActionableHUDAutoDismissPaused)
        XCTAssertTrue(appState.isErrorHUDAutoDismissScheduled)

        // Turn off auto-dismiss (WCAG G198)
        appState.preferences.autoDismissActionableHUD = false
        XCTAssertNil(appState.effectiveActionableHUDAutoDismissSeconds)
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)

        // Re-enable auto-dismiss with extended 80s duration (WCAG G180)
        appState.preferences.actionableHUDAutoDismissSeconds = 80.0
        appState.preferences.autoDismissActionableHUD = true
        XCTAssertEqual(appState.effectiveActionableHUDAutoDismissSeconds, 80.0)
        XCTAssertTrue(appState.isErrorHUDAutoDismissScheduled)

        appState.dismissRunFailure()
        XCTAssertFalse(appState.isErrorHUDAutoDismissScheduled)
    }

    func testBrowserScopeNoticeAutoDismissPausesAndDisables() throws {
        let (appState, _, _) = try makeAppState()
        var voiceOverEnabled = false
        appState.isVoiceOverEnabledProvider = { voiceOverEnabled }

        appState.handleWebsiteScopeBlocked(.automationDenied(bundleID: "com.apple.Safari"))
        XCTAssertTrue(appState.hasActionableHUDNotice)
        XCTAssertTrue(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // Hover pauses timer
        appState.setActionableHUDHovering(true)
        XCTAssertFalse(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // Focus keeps timer paused after hover ends
        appState.setActionableHUDFocused(true)
        appState.setActionableHUDHovering(false)
        XCTAssertFalse(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // Pin keeps timer paused after focus ends
        appState.toggleActionableHUDPinned()
        XCTAssertTrue(appState.isActionableHUDPinned)
        appState.setActionableHUDFocused(false)
        XCTAssertFalse(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // Unpin resumes timer
        appState.toggleActionableHUDPinned()
        XCTAssertFalse(appState.isActionableHUDPinned)
        XCTAssertTrue(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // VoiceOver pauses timer
        voiceOverEnabled = true
        appState.resyncActionableHUDAutoDismiss()
        XCTAssertFalse(appState.isBrowserScopeNoticeAutoDismissScheduled)

        voiceOverEnabled = false
        appState.resyncActionableHUDAutoDismiss()
        XCTAssertTrue(appState.isBrowserScopeNoticeAutoDismissScheduled)

        // Disabling auto-dismiss cancels timer
        appState.preferences.autoDismissActionableHUD = false
        XCTAssertFalse(appState.isBrowserScopeNoticeAutoDismissScheduled)

        appState.dismissBrowserScopeNotice()
        XCTAssertFalse(appState.hasActionableHUDNotice)
    }

    func testHUDTimingPreferencesPersistAndClampDuration() throws {
        let defaultsSuite = "keyloo.hud.prefs.\(UUID().uuidString)"
        let (appState, defaults, tempDir) = try makeAppState(suiteName: defaultsSuite)

        XCTAssertTrue(appState.preferences.autoDismissActionableHUD)
        XCTAssertEqual(appState.preferences.actionableHUDAutoDismissSeconds, 8.0)
        XCTAssertEqual(appState.preferences.focusHUDHotkey, KeylooPreferences.defaultFocusHUDHotkey)

        // Clamping checks
        XCTAssertEqual(KeylooPreferences.clampedActionableHUDAutoDismissSeconds(2.0), 8.0)
        XCTAssertEqual(KeylooPreferences.clampedActionableHUDAutoDismissSeconds(45.0), 45.0)
        XCTAssertEqual(KeylooPreferences.clampedActionableHUDAutoDismissSeconds(120.0), 80.0)
        XCTAssertEqual(KeylooPreferences.clampedActionableHUDAutoDismissSeconds(.nan), 8.0)

        // Update and verify persistence across AppState reload
        let customFocusHotkey = Keystroke(key: .f, modifiers: [.control, .option, .command])
        appState.preferences.autoDismissActionableHUD = false
        appState.preferences.actionableHUDAutoDismissSeconds = 64.0
        appState.preferences.focusHUDHotkey = customFocusHotkey

        let reloaded = AppState(
            persistence: MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json")),
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults
        )
        reloaded.persistenceWriter.cancelPendingSave()

        XCTAssertFalse(reloaded.preferences.autoDismissActionableHUD)
        XCTAssertEqual(reloaded.preferences.actionableHUDAutoDismissSeconds, 64.0)
        XCTAssertEqual(reloaded.preferences.focusHUDHotkey, customFocusHotkey)

        // Legacy JSON missing new fields falls back to defaults
        let legacyData = Data("{\"showMenuBarIcon\":true}".utf8)
        let decodedLegacy = try JSONDecoder().decode(KeylooPreferences.self, from: legacyData)
        XCTAssertTrue(decodedLegacy.autoDismissActionableHUD)
        XCTAssertEqual(decodedLegacy.actionableHUDAutoDismissSeconds, 8.0)
        XCTAssertEqual(decodedLegacy.focusHUDHotkey, KeylooPreferences.defaultFocusHUDHotkey)

        // Explicit null focusHUDHotkey stays nil
        let clearedData = Data("{\"focusHUDHotkey\":null}".utf8)
        let decodedCleared = try JSONDecoder().decode(KeylooPreferences.self, from: clearedData)
        XCTAssertNil(decodedCleared.focusHUDHotkey)
    }

    func testFocusHUDHotkeyConflictsAndRecoveryState() async throws {
        let conflictingShortcut = KeylooPreferences.defaultFocusHUDHotkey
        let macro = Macro(
            name: "HUD Conflict Macro",
            actions: [MacroAction(kind: .manualWait(seconds: 0.01))],
            keyboardShortcut: conflictingShortcut
        )
        let runner = MacroRunner(executor: FailingHUDTestExecutor(error: .elementNotFound("OK")))
        let (appState, _, _) = try makeAppState(macros: [macro], runner: runner)

        // HotkeyConflictCache detects collision with Focus Active HUD Notice
        let conflicts = appState.hotkeyConflicts(for: macro)
        XCTAssertTrue(conflicts.contains(.reservedGlobalAction(actionName: "Focus Active HUD Notice")))

        // Changing focusHUDHotkey bumps revision and clears conflict
        let beforeRevision = appState.preferencesStore.globalHotkeyRevision
        appState.preferences.focusHUDHotkey = Keystroke(key: .j, modifiers: [.control, .option, .command])
        XCTAssertGreaterThan(appState.preferencesStore.globalHotkeyRevision, beforeRevision)
        let afterConflicts = appState.hotkeyConflicts(for: macro)
        XCTAssertFalse(afterConflicts.contains(.reservedGlobalAction(actionName: "Focus Active HUD Notice")))

        // Focus callback only fires when an actionable notice is present
        var focusCount = 0
        appState.onFocusHUD = { focusCount += 1 }
        XCTAssertFalse(appState.focusHUDIfActionable())
        XCTAssertEqual(focusCount, 0)

        // VoiceOver auto-focus triggers on notice appearance
        appState.isVoiceOverEnabledProvider = { true }
        appState.handleWebsiteScopeBlocked(.automationDenied(bundleID: "com.apple.Safari"))
        XCTAssertEqual(focusCount, 1)
        XCTAssertTrue(appState.canTriggerHUDPrimaryRecovery)
        XCTAssertEqual(appState.hudPrimaryRecoveryTitle, "Open Automation Settings")
        XCTAssertFalse(appState.canInspectActiveHUDFailure)

        appState.dismissActiveActionableHUD()
        XCTAssertFalse(appState.hasActionableHUDNotice)

        // Failure recovery state
        appState.isVoiceOverEnabledProvider = { false }
        appState.runMacro(macro)
        await waitForCondition { appState.runner.lastFailure != nil }
        XCTAssertEqual(focusCount, 1)
        XCTAssertTrue(appState.canTriggerHUDPrimaryRecovery)
        XCTAssertEqual(appState.hudPrimaryRecoveryTitle, "Retry Failed Macro")
        XCTAssertTrue(appState.canInspectActiveHUDFailure)
        XCTAssertTrue(appState.focusHUDIfActionable())
        XCTAssertEqual(focusCount, 2)

        appState.dismissActiveActionableHUD()
        XCTAssertNil(appState.runner.lastFailure)
    }
}
