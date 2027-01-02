import SwiftUI
import XCTest

@testable import Keyloo

final class KeylooThemeGeometryTests: XCTestCase {
    func testCornerRadiusTokensAreCanonicalAndOrdered() {
        let pill = KeylooTheme.CornerRadius.pill
        let control = KeylooTheme.CornerRadius.control
        let card = KeylooTheme.CornerRadius.card
        let floatingPanel = KeylooTheme.CornerRadius.floatingPanel

        XCTAssertGreaterThan(pill, 0)
        XCTAssertLessThan(pill, control)
        XCTAssertLessThan(control, card)
        XCTAssertLessThan(card, floatingPanel)

        let uniqueRadii = Set([pill, control, card, floatingPanel])
        XCTAssertEqual(uniqueRadii.count, 4)
    }

    func testBorderWidthTokensAreCanonicalAndOrdered() {
        let hairline = KeylooTheme.BorderWidth.hairline
        let active = KeylooTheme.BorderWidth.active

        XCTAssertGreaterThan(hairline, 0)
        XCTAssertLessThan(hairline, active)
    }

    func testKeycapBadgeInactiveSelectionStyleUsesInactiveRowTokens() {
        XCTAssertEqual(
            KeycapBadgeStyle.onInactiveSelection.foregroundColor(for: .compact),
            KeylooTheme.inactiveSelectedRowText
        )
        XCTAssertEqual(
            KeycapBadgeStyle.onInactiveSelection.backgroundColor,
            KeylooTheme.inactiveSelectedRowPillFill
        )
        XCTAssertEqual(
            KeycapBadgeStyle.onAccent.foregroundColor(for: .compact),
            KeylooTheme.onAccentText
        )
        XCTAssertEqual(
            KeycapBadgeStyle.onAccent.backgroundColor,
            KeylooTheme.selectedRowPillFill
        )
    }
}
