import SwiftUI
import XCTest

@testable import Keyloo

final class AccessibleSearchFieldTests: XCTestCase {
    @MainActor
    func testSearchFieldDefaultsAndLabelPropagation() {
        let field = AccessibleSearchField(
            "Search installed apps…",
            text: .constant(""),
            accessibilityLabel: "Search applications",
            clearButtonLabel: "Clear app search"
        )

        XCTAssertEqual(AccessibleSearchField.defaultMinHeight, 24)
        XCTAssertEqual(field.minHeight, 24)
        XCTAssertEqual(field.placeholder, "Search installed apps…")
        XCTAssertEqual(field.accessibilityLabel, "Search applications")
        XCTAssertEqual(field.clearButtonLabel, "Clear app search")
        XCTAssertFalse(field.shouldShowClearButton)
    }

    @MainActor
    func testSearchFieldClearButtonStateAndClearAction() {
        var query = "Safari"
        let binding = Binding(
            get: { query },
            set: { query = $0 }
        )

        let field = AccessibleSearchField(
            "Search name or hotkey",
            text: binding,
            accessibilityLabel: "Search macros",
            minHeight: 28
        )

        XCTAssertEqual(field.minHeight, 28)
        XCTAssertEqual(field.clearButtonLabel, "Clear search")
        XCTAssertTrue(field.shouldShowClearButton)

        field.clear()
        XCTAssertEqual(query, "")
        XCTAssertFalse(field.shouldShowClearButton)
    }
}
