import KeylooCore
import XCTest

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

    func testFloatingHUDStaysVisibleWhilePickingElement() {
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isPickingElement: true,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: false,
                isMainWindowKey: true
            )
        )
        XCTAssertTrue(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isPickingElement: true,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: false,
                isMainWindowKey: false
            )
        )
        XCTAssertFalse(
            BackgroundModePolicy.shouldShowFloatingHUD(
                isRecording: false,
                isPickingElement: false,
                isRunning: false,
                isWaitingForCyborg: false,
                hasStatusMessage: true,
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
}
