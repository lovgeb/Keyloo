import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

final class BackgroundModePolicyTests: XCTestCase {
    func testActivationModeSwitchesBetweenRegularAndAccessory() {
        // Standard window visible -> always regular so Dock icon & menu bar commands work
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(hasVisibleStandardWindow: true, showMenuBarIcon: true),
            .regular
        )
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(hasVisibleStandardWindow: true, showMenuBarIcon: false),
            .regular
        )

        // No standard window visible + menu bar icon enabled -> background accessory mode
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(hasVisibleStandardWindow: false, showMenuBarIcon: true),
            .accessory
        )

        // No standard window visible + menu bar icon disabled -> stay regular so app is never unreachable
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(hasVisibleStandardWindow: false, showMenuBarIcon: false),
            .regular
        )
    }

    func testWindowCloseAndTerminationGuardrails() {
        XCTAssertTrue(
            BackgroundModePolicy.shouldHideMainWindowOnClose(hideMainWindowOnClose: true, showMenuBarIcon: true)
        )
        XCTAssertFalse(
            BackgroundModePolicy.shouldHideMainWindowOnClose(hideMainWindowOnClose: true, showMenuBarIcon: false)
        )
        XCTAssertFalse(
            BackgroundModePolicy.shouldHideMainWindowOnClose(hideMainWindowOnClose: false, showMenuBarIcon: true)
        )

        XCTAssertFalse(BackgroundModePolicy.shouldTerminateAfterLastWindowClosed(showMenuBarIcon: true))
        XCTAssertTrue(BackgroundModePolicy.shouldTerminateAfterLastWindowClosed(showMenuBarIcon: false))

        XCTAssertFalse(BackgroundModePolicy.canDisableMenuBarIcon(hideMainWindowOnClose: true))
        XCTAssertTrue(BackgroundModePolicy.canDisableMenuBarIcon(hideMainWindowOnClose: false))
    }

    func testFloatingHUDVisibilityAvoidsDuplicateToastsWhenMainWindowIsKey() {
        // Recording, running, or Cyborg Wait always show the HUD regardless of main window state
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: true,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: true,
                isWaitingForCyborg: false,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: true,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )

        // Toast with main window hidden/inactive -> show floating HUD toast
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: true,
                isMainWindowKey: false
            )
        )

        // Toast with main window key -> do NOT duplicate in floating HUD
        XCTAssertFalse(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: true,
                isMainWindowKey: true
            )
        )

        // Idle with no toast -> hide floating HUD
        XCTAssertFalse(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: false,
                isMainWindowKey: false
            )
        )

        // Execution failure always shows floating HUD even when main window is key
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasFailure: true,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasFailure: true,
                hasStatusMessage: false,
                isMainWindowKey: false
            )
        )

        // Browser scope notice always shows floating HUD even when main window is key
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasFailure: false,
                hasBrowserScopeNotice: true,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )
    }

    func testLoginItemStateEnabledOrPendingFlag() {
        XCTAssertTrue(LoginItemState.enabled.isEnabledOrPending)
        XCTAssertTrue(LoginItemState.requiresApproval.isEnabledOrPending)
        XCTAssertFalse(LoginItemState.disabled.isEnabledOrPending)
        XCTAssertFalse(LoginItemState.unavailable("Unbundled").isEnabledOrPending)
    }

    func testActivationModeTreatsVisibleOnboardingWindowAsRegular() {
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(
                hasVisibleStandardWindow: false,
                hasVisibleOnboardingWindow: true,
                showMenuBarIcon: true
            ),
            .regular
        )
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(
                hasVisibleStandardWindow: false,
                hasVisibleOnboardingWindow: false,
                showMenuBarIcon: true
            ),
            .accessory
        )
        XCTAssertEqual(
            BackgroundModePolicy.activationMode(
                hasVisibleStandardWindow: false,
                hasVisibleOnboardingWindow: false,
                showMenuBarIcon: false
            ),
            .regular
        )
    }

    func testOnboardingLaunchRoutingCoversFirstLaunchUpgradeAndCompletedStates() {
        // Clean first launch: no saved preferences, Accessibility untrusted, menu bar enabled -> onboarding
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowOnboardingAtLaunch(
                hasCompletedOnboarding: false,
                hasStoredPreferences: false,
                isAccessibilityTrusted: false
            )
        )
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: false,
                hasStoredPreferences: false,
                isAccessibilityTrusted: false,
                showMenuBarIcon: true
            ),
            .onboarding
        )

        // Clean first launch even if Accessibility happens to be pre-granted -> still show welcome guide
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: false,
                hasStoredPreferences: false,
                isAccessibilityTrusted: true,
                showMenuBarIcon: true
            ),
            .onboarding
        )

        // Existing user upgrades with saved preferences + Accessibility already granted -> skip onboarding
        XCTAssertFalse(
            BackgroundModePolicy.shouldShowOnboardingAtLaunch(
                hasCompletedOnboarding: false,
                hasStoredPreferences: true,
                isAccessibilityTrusted: true
            )
        )
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: false,
                hasStoredPreferences: true,
                isAccessibilityTrusted: true,
                showMenuBarIcon: true
            ),
            .menuBarOnly
        )
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: false,
                hasStoredPreferences: true,
                isAccessibilityTrusted: true,
                showMenuBarIcon: false
            ),
            .mainWindow
        )

        // Existing user upgrades with saved preferences but Accessibility NOT granted -> show onboarding
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: false,
                hasStoredPreferences: true,
                isAccessibilityTrusted: false,
                showMenuBarIcon: true
            ),
            .onboarding
        )

        // Returning user after completing onboarding -> never reopen onboarding automatically
        XCTAssertFalse(
            BackgroundModePolicy.shouldShowOnboardingAtLaunch(
                hasCompletedOnboarding: true,
                hasStoredPreferences: true,
                isAccessibilityTrusted: false
            )
        )
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: true,
                hasStoredPreferences: true,
                isAccessibilityTrusted: false,
                showMenuBarIcon: true
            ),
            .menuBarOnly
        )
        XCTAssertEqual(
            BackgroundModePolicy.launchWindowRoute(
                hasCompletedOnboarding: true,
                hasStoredPreferences: true,
                isAccessibilityTrusted: true,
                showMenuBarIcon: false
            ),
            .mainWindow
        )
    }

    func testKeylooPreferencesDecodesLegacyPayloadWithoutOnboardingFlag() throws {
        let legacyJSON = Data(
            """
            {
              "launchAtLogin": false,
              "showMenuBarIcon": true,
              "hideMainWindowOnClose": true,
              "enableMouseWiggleAbort": true
            }
            """.utf8
        )
        let decoded = try JSONDecoder().decode(KeylooPreferences.self, from: legacyJSON)
        XCTAssertFalse(decoded.hasCompletedOnboarding)
        XCTAssertTrue(decoded.showMenuBarIcon)

        var completed = decoded
        completed.hasCompletedOnboarding = true
        let encoded = try JSONEncoder().encode(completed)
        let roundTripped = try JSONDecoder().decode(KeylooPreferences.self, from: encoded)
        XCTAssertTrue(roundTripped.hasCompletedOnboarding)
    }

    @MainActor
    func testAppStatePersistsOnboardingCompletionAndNotifiesStatusIconOnTrustChange() throws {
        let suiteName = "app.keyloo.tests.onboarding.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-onboarding-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        try persistence.save([])

        var isTrusted = false
        let permissions = PermissionsManager(
            trustProvider: { isTrusted },
            notificationCenter: NotificationCenter()
        )
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            permissions: permissions
        )
        let writer = appState.persistenceWriter
        defer { permissions.stopMonitoring() }
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        XCTAssertFalse(appState.hasStoredPreferencesPayload)
        XCTAssertFalse(appState.preferences.hasCompletedOnboarding)

        var statusIconUpdates = 0
        appState.onStatusIconStateChanged = {
            statusIconUpdates += 1
        }

        isTrusted = true
        permissions.refresh()
        XCTAssertGreaterThanOrEqual(statusIconUpdates, 1)

        appState.markOnboardingCompleted()
        XCTAssertTrue(appState.preferences.hasCompletedOnboarding)

        // Reloading AppState from the same UserDefaults detects stored payload + completion
        let reloadedPermissions = PermissionsManager(
            trustProvider: { true },
            notificationCenter: NotificationCenter()
        )
        defer { reloadedPermissions.stopMonitoring() }
        let reloaded = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            permissions: reloadedPermissions
        )
        let reloadedWriter = reloaded.persistenceWriter
        addTeardownBlock {
            reloadedWriter.cancelPendingSave()
        }
        XCTAssertTrue(reloaded.hasStoredPreferencesPayload)
        XCTAssertTrue(reloaded.preferences.hasCompletedOnboarding)
    }
}
