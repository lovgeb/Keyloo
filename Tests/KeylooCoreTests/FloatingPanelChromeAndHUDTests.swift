import Foundation
import Keyloo
import KeylooCore
import XCTest

final class FloatingPanelChromeAndHUDTests: XCTestCase {
    func testFloatingPanelSurfaceModifierUsesCanonicalThemeTokens() {
        XCTAssertEqual(
            KeylooFloatingPanelSurfaceModifier.cornerRadius,
            KeylooTheme.CornerRadius.floatingPanel
        )
        XCTAssertEqual(
            KeylooFloatingPanelSurfaceModifier.borderWidth(isEmphasized: false),
            KeylooTheme.BorderWidth.hairline
        )
        XCTAssertEqual(
            KeylooFloatingPanelSurfaceModifier.borderWidth(isEmphasized: true),
            KeylooTheme.BorderWidth.active
        )
    }

    func testFloatingPanelChromeUsesCanonicalRowRadiusAndPadding() {
        XCTAssertEqual(FloatingPanelChrome.rowCornerRadius, KeylooTheme.CornerRadius.control)
        XCTAssertEqual(FloatingPanelChrome.headerHorizontalPadding, 16)
        XCTAssertEqual(FloatingPanelChrome.headerVerticalPadding, 12)
        XCTAssertEqual(FloatingPanelChrome.footerHorizontalPadding, 16)
        XCTAssertEqual(FloatingPanelChrome.footerVerticalPadding, 8)
    }

    func testStepCountLabelAndRowSubtitlePluralization() {
        XCTAssertEqual(FloatingPanelChrome.stepCountLabel(0), "0 steps")
        XCTAssertEqual(FloatingPanelChrome.stepCountLabel(1), "1 step")
        XCTAssertEqual(FloatingPanelChrome.stepCountLabel(4), "4 steps")

        XCTAssertEqual(
            FloatingPanelChrome.rowSubtitle(stepCount: 1, scopeDisplayName: "Global"),
            "1 step · Global"
        )
        XCTAssertEqual(
            FloatingPanelChrome.rowSubtitle(stepCount: 3, scopeDisplayName: "Safari"),
            "3 steps · Safari"
        )
    }

    func testActiveContextLabelFormatsAppAndOptionalWebsiteHost() {
        XCTAssertEqual(
            FloatingPanelChrome.activeContextLabel(appName: "Safari"),
            "Active: Safari"
        )
        XCTAssertEqual(
            FloatingPanelChrome.activeContextLabel(appName: "Safari", websiteHost: ""),
            "Active: Safari"
        )
        XCTAssertEqual(
            FloatingPanelChrome.activeContextLabel(appName: "Safari", websiteHost: "   "),
            "Active: Safari"
        )
        XCTAssertEqual(
            FloatingPanelChrome.activeContextLabel(appName: "Safari", websiteHost: "github.com"),
            "Active: Safari · github.com"
        )
    }

    func testKeyboardHintsTextJoinsWithMiddotAndIgnoresBlankEntries() {
        XCTAssertEqual(
            FloatingPanelChrome.keyboardHintsText(["↑↓", "↩ Run", "⇧↩ Repeat", "⌘E Edit", "⌘⇧C URL", "⎋"]),
            "↑↓ · ↩ Run · ⇧↩ Repeat · ⌘E Edit · ⌘⇧C URL · ⎋"
        )
        XCTAssertEqual(
            FloatingPanelChrome.keyboardHintsText(["Key", " ", "↑↓", "↩ Run", "", "⎋ Cancel"]),
            "Key · ↑↓ · ↩ Run · ⎋ Cancel"
        )
    }

    func testHUDOrderedActionsPlacesSecondaryButtonsLeftOfPrimary() {
        let reversed = [
            HUDActionDescriptor(title: "Primary", role: .primary, accessibilityLabel: "Primary"),
            HUDActionDescriptor(title: "Dismiss", role: .secondary, accessibilityLabel: "Dismiss"),
            HUDActionDescriptor(title: "Inspect", role: .secondary, accessibilityLabel: "Inspect")
        ]

        let ordered = FloatingHUDLayout.orderedActions(reversed)
        XCTAssertEqual(ordered.map(\.title), ["Dismiss", "Inspect", "Primary"])
        XCTAssertEqual(ordered.map(\.role), [.secondary, .secondary, .primary])
    }

    func testHUDBrowserScopeNoticePlacesDismissLeftOfOpenSettings() {
        let warningActions = FloatingHUDLayout.browserScopeNoticeActions(showsOpenSettingsButton: true)
        XCTAssertEqual(warningActions.map(\.title), ["Dismiss", "Open Settings"])
        XCTAssertEqual(warningActions.map(\.role), [.secondary, .primary])

        let infoActions = FloatingHUDLayout.browserScopeNoticeActions(showsOpenSettingsButton: false)
        XCTAssertEqual(infoActions.map(\.title), ["Dismiss"])
        XCTAssertEqual(infoActions.map(\.role), [.secondary])
    }

    func testHUDErrorAndCyborgActionsKeepPrimaryActionTrailing() {
        let permissionFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Deploy",
            errorKind: .accessibilityPermissionMissing,
            message: "Accessibility permission required"
        )
        let permissionActions = FloatingHUDLayout.errorActions(for: permissionFailure)
        XCTAssertEqual(permissionActions.map(\.title), ["Dismiss", "Open Settings"])
        XCTAssertEqual(permissionActions.map(\.role), [.secondary, .primary])

        let genericFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Deploy",
            errorKind: .elementNotFound,
            message: "Button not found"
        )
        let genericActions = FloatingHUDLayout.errorActions(for: genericFailure)
        XCTAssertEqual(genericActions.map(\.title), ["Dismiss", "Open Macro", "Retry"])
        XCTAssertEqual(genericActions.map(\.role), [.secondary, .secondary, .primary])

        let cyborgActions = FloatingHUDLayout.cyborgWaitActions(continueShortcut: "⌥Space")
        XCTAssertEqual(cyborgActions.map(\.title), ["Abort", "Continue"])
        XCTAssertEqual(cyborgActions.map(\.role), [.secondary, .primary])

        XCTAssertEqual(FloatingHUDLayout.iconTypographyRole, .bannerIcon)
    }
}
