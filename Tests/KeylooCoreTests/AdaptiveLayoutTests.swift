import AppKit
import CoreGraphics
import Keyloo
import XCTest

final class AdaptiveLayoutTests: XCTestCase {
    func testWrappingHStackFitsAllBannerButtonsOnOneRowWhenWide() {
        // Four corruption recovery buttons: Reveal Backup, Retry Load, Resume Saving, Reset Defaults
        let buttonSizes = [
            CGSize(width: 98, height: 22),
            CGSize(width: 82, height: 22),
            CGSize(width: 104, height: 22),
            CGSize(width: 96, height: 22)
        ]

        let layout = WrappingHStack.computeLayout(
            sizes: buttonSizes,
            maxWidth: 570,
            horizontalSpacing: 8,
            verticalSpacing: 6
        )

        XCTAssertEqual(layout.rows.count, 1)
        XCTAssertEqual(layout.rows[0].count, 4)
        XCTAssertEqual(layout.size.width, 98 + 8 + 82 + 8 + 104 + 8 + 96, accuracy: 0.5)
        XCTAssertEqual(layout.size.height, 22, accuracy: 0.5)
    }

    func testWrappingHStackWrapsBannerButtonsWhenNarrow() {
        let buttonSizes = [
            CGSize(width: 98, height: 22),
            CGSize(width: 82, height: 22),
            CGSize(width: 104, height: 22),
            CGSize(width: 96, height: 22)
        ]

        let layout = WrappingHStack.computeLayout(
            sizes: buttonSizes,
            maxWidth: 240,
            horizontalSpacing: 8,
            verticalSpacing: 6
        )

        XCTAssertEqual(layout.rows.count, 2)
        XCTAssertEqual(layout.rows[0].map(\.index), [0, 1])
        XCTAssertEqual(layout.rows[1].map(\.index), [2, 3])
        XCTAssertLessThanOrEqual(layout.size.width, 240)
        XCTAssertEqual(layout.size.height, 22 + 6 + 22, accuracy: 0.5)
        XCTAssertEqual(layout.rows[1][0].origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(layout.rows[1][0].origin.y, 28, accuracy: 0.5)
    }

    func testWrappingHStackHandlesEmptyAndOversizedItems() {
        let empty = WrappingHStack.computeLayout(sizes: [], maxWidth: 300)
        XCTAssertEqual(empty.size, .zero)
        XCTAssertTrue(empty.rows.isEmpty)

        let oversized = WrappingHStack.computeLayout(
            sizes: [CGSize(width: 420, height: 24), CGSize(width: 90, height: 24)],
            maxWidth: 200,
            horizontalSpacing: 8,
            verticalSpacing: 6
        )
        XCTAssertEqual(oversized.rows.count, 2)
        XCTAssertEqual(oversized.rows[0][0].size.width, 200, accuracy: 0.5)
        XCTAssertEqual(oversized.size.width, 200, accuracy: 0.5)
        XCTAssertEqual(oversized.size.height, 54, accuracy: 0.5)
    }

    func testHUDMaxHeightClampsToSafeScreenFraction() {
        XCTAssertEqual(KeylooLayoutBounds.hudMaxHeight(for: 900), 405, accuracy: 0.5)
        XCTAssertEqual(KeylooLayoutBounds.hudMaxHeight(for: 1080), 486, accuracy: 0.5)
        XCTAssertEqual(KeylooLayoutBounds.hudMaxHeight(for: 120), KeylooLayoutBounds.hudMinHeight, accuracy: 0.5)
        XCTAssertEqual(KeylooLayoutBounds.hudMaxHeight(for: 60), 60, accuracy: 0.5)
        XCTAssertEqual(KeylooLayoutBounds.hudMaxHeight(for: 0), KeylooLayoutBounds.hudFallbackMaxHeight, accuracy: 0.5)
    }

    func testFloatingHUDPanelClampsExtremePromptHeight() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let initial = NSRect(x: 540, y: 788, width: 360, height: 84)
        let maxExpectedHeight = KeylooLayoutBounds.hudMaxHeight(for: visible.height)

        let clampedSize = FloatingHUDPanel.clampedContentSize(
            NSSize(width: 640, height: 1200),
            within: visible
        )
        XCTAssertEqual(clampedSize.width, KeylooLayoutBounds.hudMaxWidth, accuracy: 0.5)
        XCTAssertEqual(clampedSize.height, maxExpectedHeight, accuracy: 0.5)

        let narrowSize = FloatingHUDPanel.clampedContentSize(
            NSSize(width: 200, height: 90),
            within: visible
        )
        XCTAssertEqual(narrowSize.width, KeylooLayoutBounds.hudMinWidth, accuracy: 0.5)
        XCTAssertEqual(narrowSize.height, 90, accuracy: 0.5)

        let clampedFrame = FloatingHUDPanel.topAnchoredFrame(
            from: initial,
            to: NSSize(width: 360, height: 1200),
            within: visible
        )
        XCTAssertEqual(clampedFrame.height, maxExpectedHeight, accuracy: 0.5)
        XCTAssertEqual(clampedFrame.maxY, initial.maxY, accuracy: 0.5)
        XCTAssertEqual(clampedFrame.midX, initial.midX, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(clampedFrame.minY, visible.minY)
    }

    func testPreferencesMinimumSizeAndAutosaveBounds() {
        XCTAssertEqual(KeylooLayoutBounds.preferencesMinSize.width, 560, accuracy: 0.5)
        XCTAssertEqual(KeylooLayoutBounds.preferencesMinSize.height, 420, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(
            KeylooLayoutBounds.preferencesIdealSize.width,
            KeylooLayoutBounds.preferencesMinSize.width
        )
        XCTAssertGreaterThanOrEqual(
            KeylooLayoutBounds.preferencesIdealSize.height,
            KeylooLayoutBounds.preferencesMinSize.height
        )
        XCTAssertFalse(KeylooLayoutBounds.preferencesAutosaveName.isEmpty)
    }

    func testToastBottomPaddingClearsSingleAndWrappedFooters() {
        XCTAssertGreaterThan(KeylooLayoutBounds.toastMaxWidth, 0)
        XCTAssertEqual(
            KeylooLayoutBounds.toastBottomPadding(footerHeight: 0),
            KeylooLayoutBounds.toastDefaultBottomMargin,
            accuracy: 0.5
        )
        XCTAssertEqual(
            KeylooLayoutBounds.toastBottomPadding(footerHeight: -4),
            KeylooLayoutBounds.toastDefaultBottomMargin,
            accuracy: 0.5
        )
        XCTAssertEqual(
            KeylooLayoutBounds.toastBottomPadding(footerHeight: 44),
            44 + KeylooLayoutBounds.toastFooterGap,
            accuracy: 0.5
        )
        XCTAssertEqual(
            KeylooLayoutBounds.toastBottomPadding(footerHeight: 74),
            74 + KeylooLayoutBounds.toastFooterGap,
            accuracy: 0.5
        )
    }

    func testWrappingHStackWrapsEmptyStateActionsWhenNarrow() {
        let actionSizes = [
            CGSize(width: 112, height: 24),
            CGSize(width: 126, height: 24),
            CGSize(width: 128, height: 24)
        ]

        let layout = WrappingHStack.computeLayout(
            sizes: actionSizes,
            maxWidth: 260,
            horizontalSpacing: 12,
            verticalSpacing: 8
        )

        XCTAssertEqual(layout.rows.count, 2)
        XCTAssertEqual(layout.rows[0].map(\.index), [0, 1])
        XCTAssertEqual(layout.rows[1].map(\.index), [2])
        XCTAssertLessThanOrEqual(layout.size.width, 260)
        XCTAssertEqual(layout.size.height, 24 + 8 + 24, accuracy: 0.5)
    }
}
