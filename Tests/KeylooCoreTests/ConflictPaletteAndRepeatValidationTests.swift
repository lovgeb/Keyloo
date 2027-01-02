import Foundation
import KeylooCore
import XCTest

final class ConflictPaletteAndRepeatValidationTests: XCTestCase {
    func testResolvedCharacterPrefersLayoutCharactersOverPhysicalKeyCode() {
        // AZERTY: physical Q key produces "a"
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: "a",
                keyCode: KeyCode.q.virtualKeyCode
            ),
            "a"
        )
        // QWERTZ: physical Y key produces "z"
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: "z",
                keyCode: KeyCode.y.virtualKeyCode
            ),
            "z"
        )
        // Dvorak: physical S key produces "o"
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: "o",
                keyCode: KeyCode.s.virtualKeyCode
            ),
            "o"
        )
        // Colemak: physical F key produces "t"
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: "t",
                keyCode: KeyCode.f.virtualKeyCode
            ),
            "t"
        )

        // Falls back to physical keycode only when charactersIgnoringModifiers is nil or empty
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: nil,
                keyCode: KeyCode.a.virtualKeyCode
            ),
            "a"
        )
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: "",
                keyCode: KeyCode.five.virtualKeyCode
            ),
            "5"
        )
        XCTAssertEqual(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: nil,
                keyCode: KeyCode.keypadThree.virtualKeyCode
            ),
            "3"
        )
        XCTAssertNil(
            ConflictPaletteAllocator.resolvedCharacter(
                charactersIgnoringModifiers: nil,
                keyCode: 0xFFFF
            )
        )
    }

    func testConflictPaletteKeyActionMatchesNonQWERTYCharactersAndDigitFallbacks() {
        let macros = [
            Macro(name: "Alpha"),
            Macro(name: "Beta"),
            Macro(name: "Gamma")
        ]
        let entries = ConflictPaletteAllocator.assignTriggerKeys(to: macros)

        // AZERTY user presses physical Q key which yields "a" -> matches "Alpha"
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.q.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: "a",
                triggeredKeystroke: nil,
                entries: entries
            ),
            .runEntry(entries[0])
        )

        // Fallback to physical keycode when charactersIgnoringModifiers is nil
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.g.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: nil,
                triggeredKeystroke: nil,
                entries: entries
            ),
            .runEntry(entries[2])
        )

        // Digit positional fallback (1-based)
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.two.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: "2",
                triggeredKeystroke: nil,
                entries: entries
            ),
            .runEntry(entries[1])
        )

        // Shift-modified letter still matches case-insensitively
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.b.virtualKeyCode,
                modifiers: [.shift],
                charactersIgnoringModifiers: "B",
                triggeredKeystroke: nil,
                entries: entries
            ),
            .runEntry(entries[1])
        )
    }

    func testConflictPaletteKeyActionHandlesSpacebarRepressedHotkeyUnmatchedAndNavigation() {
        let triggered = Keystroke(key: .b, modifiers: [.control, .option])
        let macros = [
            Macro(name: "Bold", keyboardShortcut: triggered),
            Macro(name: "Bullet", keyboardShortcut: triggered)
        ]
        let entries = ConflictPaletteAllocator.assignTriggerKeys(to: macros)

        // Spacebar without blocked modifiers runs selected entry
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.space.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: " ",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .runSelected
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.space.virtualKeyCode,
                modifiers: [.shift],
                charactersIgnoringModifiers: " ",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .runSelected
        )
        // Spacebar with Command passes through
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.space.virtualKeyCode,
                modifiers: [.command],
                charactersIgnoringModifiers: " ",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .passThrough
        )

        // Re-pressed triggering hotkey dismisses without beeping (and consumes key repeats)
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.b.virtualKeyCode,
                modifiers: [.control, .option],
                charactersIgnoringModifiers: "b",
                isARepeat: false,
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .dismiss
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.b.virtualKeyCode,
                modifiers: [.control, .option],
                charactersIgnoringModifiers: "b",
                isARepeat: true,
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .consume
        )

        // Unmatched plain keys are consumed silently to avoid system beeps
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.z.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: "z",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .consume
        )

        // Tab / Shift+Tab and standard system shortcuts (e.g. Command+Q) pass through
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: "\t",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .passThrough
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.tab.virtualKeyCode,
                modifiers: [.shift],
                charactersIgnoringModifiers: "\t",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .passThrough
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.q.virtualKeyCode,
                modifiers: [.command],
                charactersIgnoringModifiers: "q",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .passThrough
        )

        // Arrow navigation, Return/Enter, and Escape continue to work
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.downArrow.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: nil,
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .moveSelectionDown
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.upArrow.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: nil,
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .moveSelectionUp
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.return.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: "\r",
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .runSelected
        )
        XCTAssertEqual(
            ConflictPaletteKeyAction.evaluate(
                keyCode: KeyCode.escape.virtualKeyCode,
                modifiers: [],
                charactersIgnoringModifiers: nil,
                triggeredKeystroke: triggered,
                entries: entries
            ),
            .dismiss
        )
    }

    func testRepeatCountValidatorBoundariesAndInvalidInputs() {
        // Valid boundaries and whitespace trimming
        XCTAssertEqual(RepeatCountValidator.validate("1"), .success(1))
        XCTAssertEqual(RepeatCountValidator.validate("500"), .success(500))
        XCTAssertEqual(RepeatCountValidator.validate(" 42 "), .success(42))
        XCTAssertEqual(RepeatCountValidator.validate("\t1\n"), .success(1))
        XCTAssertEqual(RepeatCountValidator.validate("  500  "), .success(500))

        // Out-of-range boundaries
        XCTAssertEqual(RepeatCountValidator.validate("0"), .failure(.outOfRange(min: 1, max: 500)))
        XCTAssertEqual(RepeatCountValidator.validate("501"), .failure(.outOfRange(min: 1, max: 500)))
        XCTAssertEqual(RepeatCountValidator.validate("-5"), .failure(.outOfRange(min: 1, max: 500)))

        // Empty and whitespace-only inputs
        XCTAssertEqual(RepeatCountValidator.validate(""), .failure(.empty))
        XCTAssertEqual(RepeatCountValidator.validate("   "), .failure(.empty))

        // Non-numeric inputs
        XCTAssertEqual(RepeatCountValidator.validate("abc"), .failure(.notANumber))
        XCTAssertEqual(RepeatCountValidator.validate("3.5"), .failure(.notANumber))
        XCTAssertEqual(RepeatCountValidator.validate("12x"), .failure(.notANumber))

        // Error messages are descriptive and non-empty
        XCTAssertFalse(RepeatCountValidationError.empty.message.isEmpty)
        XCTAssertFalse(RepeatCountValidationError.notANumber.message.isEmpty)
        XCTAssertTrue(RepeatCountValidationError.outOfRange(min: 1, max: 500).message.contains("1"))
        XCTAssertTrue(RepeatCountValidationError.outOfRange(min: 1, max: 500).message.contains("500"))
    }
}
