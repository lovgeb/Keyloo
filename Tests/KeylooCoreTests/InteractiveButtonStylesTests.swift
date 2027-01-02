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

    func testReducedMotionDisablesPressScalingAndTransitions() {
        XCTAssertEqual(InteractiveMotion.pressedScale(false, reduceMotion: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(InteractiveMotion.pressedScale(true, reduceMotion: false), 0.985, accuracy: 0.0001)
        XCTAssertEqual(InteractiveMotion.pressedScale(true, reduceMotion: true), 1.0, accuracy: 0.0001)
        XCTAssertEqual(InteractiveMotion.pressedScale(false, reduceMotion: true), 1.0, accuracy: 0.0001)

        XCTAssertEqual(InteractiveMotion.transition(reduceMotion: false), .easeOut(duration: 0.12))
        XCTAssertNil(InteractiveMotion.transition(reduceMotion: true))
    }

    @MainActor
    func testPublicButtonStyleAPIsRemainConstructible() {
        let defaultPill = InteractivePillButtonStyle()
        XCTAssertEqual(InteractivePillButtonStyle.defaultMinWidth, 24)
        XCTAssertEqual(InteractivePillButtonStyle.defaultMinHeight, 24)
        XCTAssertEqual(defaultPill.minWidth, 24)
        XCTAssertEqual(defaultPill.minHeight, 24)

        let legacyPill = InteractivePillButtonStyle(
            cornerRadius: 8,
            tone: .accent,
            isHighlighted: true,
            minHeight: 28,
            isFocused: true
        )
        XCTAssertEqual(legacyPill.minWidth, 24)
        XCTAssertEqual(legacyPill.minHeight, 28)

        let customPill = InteractivePillButtonStyle(
            cornerRadius: 6,
            tone: .neutral,
            isHighlighted: false,
            minWidth: 32,
            minHeight: 26,
            isFocused: nil
        )
        XCTAssertEqual(customPill.minWidth, 32)
        XCTAssertEqual(customPill.minHeight, 26)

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

        let defaultRow = InteractiveRowButtonStyle()
        XCTAssertEqual(InteractiveRowButtonStyle.defaultMinHeight, 24)
        XCTAssertEqual(defaultRow.minHeight, 24)

        let legacyRow = InteractiveRowButtonStyle(
            isSelected: true,
            cornerRadius: 6,
            prominence: .filled,
            isFocused: false
        )
        XCTAssertEqual(legacyRow.minHeight, 24)

        let customRow = InteractiveRowButtonStyle(
            isSelected: false,
            cornerRadius: 6,
            prominence: .tinted,
            minHeight: 30,
            isFocused: true
        )
        XCTAssertEqual(customRow.minHeight, 30)
    }
}
