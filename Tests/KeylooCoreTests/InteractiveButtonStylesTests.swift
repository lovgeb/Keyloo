import AppKit
import SwiftUI
import XCTest

@testable import Keyloo

final class InteractiveButtonStylesTests: XCTestCase {
    func testStandardBackgroundFillColorsAcrossSelectionHoverAndPressStates() {
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: false,
                isHovered: false,
                isPressed: false
            ),
            .clear
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: false,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.interactiveHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: false,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.interactivePressedFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: false,
                isHovered: true,
                isPressed: true
            ),
            KeylooTheme.interactivePressedFill
        )

        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: true,
                isHovered: false,
                isPressed: false
            ),
            KeylooTheme.accentSubtleFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: true,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.accentHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: true,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.accentPressedFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.standardBackgroundFill(
                isSelected: true,
                isHovered: true,
                isPressed: true
            ),
            KeylooTheme.accentPressedFill
        )
    }

    func testRowBackgroundFillOverlayAndFocusRingAcrossProminences() {
        // .standard mirrors standardBackgroundFill for all states
        for isSelected in [false, true] {
            for isHovered in [false, true] {
                for isPressed in [false, true] {
                    XCTAssertEqual(
                        InteractiveButtonVisuals.rowBackgroundFill(
                            prominence: .standard,
                            isSelected: isSelected,
                            isHovered: isHovered,
                            isPressed: isPressed
                        ),
                        InteractiveButtonVisuals.standardBackgroundFill(
                            isSelected: isSelected,
                            isHovered: isHovered,
                            isPressed: isPressed
                        )
                    )
                    XCTAssertEqual(
                        InteractiveButtonVisuals.rowSelectedFilledOverlay(
                            prominence: .standard,
                            isSelected: isSelected,
                            isHovered: isHovered,
                            isPressed: isPressed
                        ),
                        .clear
                    )
                }
            }
        }

        // .tinted prominence
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .tinted,
                isSelected: false,
                isHovered: false,
                isPressed: false
            ),
            KeylooTheme.accentSubtleFill.opacity(0.6)
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .tinted,
                isSelected: false,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.accentHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .tinted,
                isSelected: true,
                isHovered: false,
                isPressed: false
            ),
            KeylooTheme.accentSubtleFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .tinted,
                isSelected: true,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.accentHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .tinted,
                isSelected: false,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.accentPressedFill
        )

        // .filled prominence
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .filled,
                isSelected: false,
                isHovered: false,
                isPressed: false
            ),
            .clear
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .filled,
                isSelected: false,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.interactiveHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .filled,
                isSelected: false,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.interactivePressedFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .filled,
                isSelected: true,
                isHovered: false,
                isPressed: false
            ),
            KeylooTheme.accentFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowBackgroundFill(
                prominence: .filled,
                isSelected: true,
                isHovered: true,
                isPressed: true
            ),
            KeylooTheme.accentFill
        )

        // .filled selected overlays
        XCTAssertEqual(
            InteractiveButtonVisuals.rowSelectedFilledOverlay(
                prominence: .filled,
                isSelected: true,
                isHovered: false,
                isPressed: false
            ),
            .clear
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowSelectedFilledOverlay(
                prominence: .filled,
                isSelected: true,
                isHovered: true,
                isPressed: false
            ),
            Color.white.opacity(0.08)
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowSelectedFilledOverlay(
                prominence: .filled,
                isSelected: true,
                isHovered: true,
                isPressed: true
            ),
            Color.black.opacity(0.16)
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowSelectedFilledOverlay(
                prominence: .filled,
                isSelected: false,
                isHovered: true,
                isPressed: true
            ),
            .clear
        )

        // Focus ring uses onAccentText only on selected .filled rows
        XCTAssertEqual(
            InteractiveButtonVisuals.rowFocusRingColor(prominence: .filled, isSelected: true),
            KeylooTheme.onAccentText
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowFocusRingColor(prominence: .filled, isSelected: false),
            KeylooTheme.focusRing
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowFocusRingColor(prominence: .standard, isSelected: true),
            KeylooTheme.focusRing
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.rowFocusRingColor(prominence: .tinted, isSelected: true),
            KeylooTheme.focusRing
        )
    }

    func testBorderedOverlayFillAndBorderOpacitiesForPillAndChip() {
        // Neutral unhighlighted pill & chip overlay fills
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .neutral,
                isHighlighted: false,
                isHovered: false,
                isPressed: false
            ),
            .clear
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .neutral,
                isHighlighted: false,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.interactiveHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .neutral,
                isHighlighted: false,
                isHovered: true,
                isPressed: true
            ),
            KeylooTheme.interactivePressedFill
        )

        // Neutral highlighted & accent pill overlay fills
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .neutral,
                isHighlighted: true,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.accentHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .neutral,
                isHighlighted: true,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.accentPressedFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .accent,
                isHighlighted: false,
                isHovered: true,
                isPressed: false
            ),
            KeylooTheme.accentHoverFill
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.borderedOverlayFill(
                tone: .accent,
                isHighlighted: false,
                isHovered: false,
                isPressed: true
            ),
            KeylooTheme.accentPressedFill
        )

        // Pill border opacities (0.55 pressed, 0.35 hovered)
        XCTAssertEqual(InteractiveButtonVisuals.pillPressedBorderOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(InteractiveButtonVisuals.pillHoverBorderOpacity, 0.35, accuracy: 0.0001)
        XCTAssertEqual(
            InteractiveButtonVisuals.hoverBorderColor(
                isHovered: false,
                isPressed: false,
                pressedOpacity: InteractiveButtonVisuals.pillPressedBorderOpacity,
                hoverOpacity: InteractiveButtonVisuals.pillHoverBorderOpacity
            ),
            .clear
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.hoverBorderColor(
                isHovered: true,
                isPressed: false,
                pressedOpacity: InteractiveButtonVisuals.pillPressedBorderOpacity,
                hoverOpacity: InteractiveButtonVisuals.pillHoverBorderOpacity
            ),
            KeylooTheme.selectedAccent.opacity(0.35)
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.hoverBorderColor(
                isHovered: true,
                isPressed: true,
                pressedOpacity: InteractiveButtonVisuals.pillPressedBorderOpacity,
                hoverOpacity: InteractiveButtonVisuals.pillHoverBorderOpacity
            ),
            KeylooTheme.selectedAccent.opacity(0.55)
        )

        // Chip border opacities (0.6 pressed, 0.4 hovered)
        XCTAssertEqual(InteractiveButtonVisuals.chipPressedBorderOpacity, 0.6, accuracy: 0.0001)
        XCTAssertEqual(InteractiveButtonVisuals.chipHoverBorderOpacity, 0.4, accuracy: 0.0001)
        XCTAssertEqual(
            InteractiveButtonVisuals.hoverBorderColor(
                isHovered: true,
                isPressed: false,
                pressedOpacity: InteractiveButtonVisuals.chipPressedBorderOpacity,
                hoverOpacity: InteractiveButtonVisuals.chipHoverBorderOpacity
            ),
            KeylooTheme.selectedAccent.opacity(0.4)
        )
        XCTAssertEqual(
            InteractiveButtonVisuals.hoverBorderColor(
                isHovered: false,
                isPressed: true,
                pressedOpacity: InteractiveButtonVisuals.chipPressedBorderOpacity,
                hoverOpacity: InteractiveButtonVisuals.chipHoverBorderOpacity
            ),
            KeylooTheme.selectedAccent.opacity(0.6)
        )
    }

    func testInteractionStateGatesHoverAndPressWhenDisabledAndCombinesFocus() {
        let disabledState = InteractiveButtonInteractionState(
            isEnabled: false,
            isHovered: true,
            isPressed: true,
            isFocusedOverride: nil,
            environmentIsFocused: false,
            reduceMotion: false
        )
        XCTAssertFalse(disabledState.activeHover)
        XCTAssertFalse(disabledState.activePress)
        XCTAssertFalse(disabledState.isFocused)

        let enabledState = InteractiveButtonInteractionState(
            isEnabled: true,
            isHovered: true,
            isPressed: true,
            isFocusedOverride: false,
            environmentIsFocused: true,
            reduceMotion: true
        )
        XCTAssertTrue(enabledState.activeHover)
        XCTAssertTrue(enabledState.activePress)
        XCTAssertTrue(enabledState.isFocused)
        XCTAssertTrue(enabledState.reduceMotion)

        let overrideFocusedState = InteractiveButtonInteractionState(
            isEnabled: true,
            isHovered: false,
            isPressed: false,
            isFocusedOverride: true,
            environmentIsFocused: false,
            reduceMotion: false
        )
        XCTAssertTrue(overrideFocusedState.isFocused)
        XCTAssertFalse(overrideFocusedState.activeHover)
        XCTAssertFalse(overrideFocusedState.activePress)
    }

    @MainActor
    func testKeylooMotionGatesAnimationsByReduceMotion() {
        XCTAssertEqual(
            KeylooMotion.interaction(reduceMotion: false),
            .easeOut(duration: KeylooMotion.interactionDuration)
        )
        XCTAssertNil(KeylooMotion.interaction(reduceMotion: true))

        XCTAssertEqual(
            KeylooMotion.focusRing(reduceMotion: false),
            .easeOut(duration: KeylooMotion.focusRingDuration)
        )
        XCTAssertNil(KeylooMotion.focusRing(reduceMotion: true))

        XCTAssertEqual(
            KeylooMotion.scroll(reduceMotion: false),
            .easeInOut(duration: KeylooMotion.scrollDuration)
        )
        XCTAssertNil(KeylooMotion.scroll(reduceMotion: true))

        var executedCount = 0
        let unreducedResult = KeylooMotion.withScrollAnimation(reduceMotion: false) {
            executedCount += 1
            return "animated"
        }
        let reducedResult = KeylooMotion.withScrollAnimation(reduceMotion: true) {
            executedCount += 1
            return "immediate"
        }
        XCTAssertEqual(executedCount, 2)
        XCTAssertEqual(unreducedResult, "animated")
        XCTAssertEqual(reducedResult, "immediate")
    }

    @MainActor
    func testFocusRingAndFocusedInputSurfaceModifiers() {
        XCTAssertEqual(
            AccessibleFocusRingModifier.effectiveLineWidth(baseLineWidth: 2, contrast: .standard),
            2,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AccessibleFocusRingModifier.effectiveLineWidth(baseLineWidth: 2, contrast: .increased),
            2.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AccessibleFocusRingModifier.effectiveLineWidth(baseLineWidth: 3, contrast: .increased),
            3,
            accuracy: 0.0001
        )

        _ = AccessibleFocusRingModifier(isFocused: true)
        _ = AccessibleFocusRingModifier(
            isFocused: false,
            cornerRadius: 6,
            lineWidth: 2,
            padding: 1,
            color: KeylooTheme.onAccentText
        )
        _ = KeylooFocusedInputSurfaceModifier(isFocused: true)
        _ = KeylooFocusedInputSurfaceModifier(
            isFocused: false,
            cornerRadius: 6,
            fill: Color(nsColor: NSColor.textBackgroundColor)
        )
    }

    @MainActor
    func testPublicButtonStyleAPIsRemainConstructible() {
        _ = InteractivePillButtonStyle()
        _ = InteractivePillButtonStyle(
            cornerRadius: 8,
            tone: .accent,
            isHighlighted: true,
            minHeight: 28,
            isFocused: true
        )
        _ = InteractiveSubtleButtonStyle()
        _ = InteractiveSubtleButtonStyle(
            cornerRadius: 6,
            isSelected: true,
            minWidth: 40,
            minHeight: 24,
            isFocused: false,
            focusRingColor: KeylooTheme.onAccentText
        )
        _ = InteractiveIconButtonStyle()
        _ = InteractiveIconButtonStyle(cornerRadius: 6, minWidth: 24, minHeight: 24, ringPadding: 2, isFocused: nil)
        _ = InteractiveChipButtonStyle()
        _ = InteractiveChipButtonStyle(cornerRadius: 5, minHeight: 24, isFocused: true)
        _ = InteractiveRowButtonStyle()
        _ = InteractiveRowButtonStyle(isSelected: true, cornerRadius: 6, prominence: .filled, isFocused: false)
    }
}
