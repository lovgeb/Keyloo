import Keyloo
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
}
