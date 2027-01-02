import Keyloo
import SwiftUI
import XCTest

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

    func testTypedCornerRadiusTokensMatchCanonicalScaleAndBuildPaths() {
        XCTAssertEqual(KeylooTheme.CornerRadiusToken.allCases.count, 5)
        XCTAssertEqual(KeylooTheme.CornerRadiusToken.pill.points, KeylooTheme.CornerRadius.pill)
        XCTAssertEqual(KeylooTheme.CornerRadiusToken.control.points, KeylooTheme.CornerRadius.control)
        XCTAssertEqual(KeylooTheme.CornerRadiusToken.card.points, KeylooTheme.CornerRadius.card)
        XCTAssertEqual(KeylooTheme.CornerRadiusToken.floatingPanel.points, KeylooTheme.CornerRadius.floatingPanel)
        XCTAssertNil(KeylooTheme.CornerRadiusToken.capsule.points)

        let rect = CGRect(x: 0, y: 0, width: 100, height: 24)
        for token in KeylooTheme.CornerRadiusToken.allCases {
            let shape = token.shape
            XCTAssertFalse(shape.path(in: rect).isEmpty)
            XCTAssertFalse(shape.inset(by: 1).path(in: rect).isEmpty)
            XCTAssertTrue(shape.path(in: .zero).isEmpty)
        }
    }

    func testTypedBorderAndFocusRingWidthTokensMatchCanonicalScale() {
        XCTAssertEqual(KeylooTheme.BorderWidthToken.allCases.count, 2)
        XCTAssertEqual(KeylooTheme.BorderWidthToken.hairline.points, KeylooTheme.BorderWidth.hairline)
        XCTAssertEqual(KeylooTheme.BorderWidthToken.active.points, KeylooTheme.BorderWidth.active)
        XCTAssertLessThan(KeylooTheme.BorderWidthToken.hairline.points, KeylooTheme.BorderWidthToken.active.points)

        XCTAssertEqual(KeylooTheme.FocusRingWidthToken.allCases.count, 2)
        XCTAssertEqual(KeylooTheme.FocusRingWidthToken.standard.points, KeylooTheme.FocusRingWidth.standard)
        XCTAssertEqual(
            KeylooTheme.FocusRingWidthToken.prominent.points,
            KeylooTheme.FocusRingWidth.increasedContrast
        )
        XCTAssertLessThan(
            KeylooTheme.FocusRingWidthToken.standard.points,
            KeylooTheme.FocusRingWidthToken.prominent.points
        )
    }
}
