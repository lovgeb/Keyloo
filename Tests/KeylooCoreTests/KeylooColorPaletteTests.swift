import KeylooCore
import XCTest

final class KeylooColorPaletteTests: XCTestCase {
    private let wcagAANormalTextMinimum = 4.5
    private let wcagAAANormalTextMinimum = 7.0

    func testRelativeLuminanceAndContrastMath() {
        let black = SRGBColor(hex: 0x000000)
        let white = SRGBColor(hex: 0xFFFFFF)

        XCTAssertEqual(black.relativeLuminance, 0.0, accuracy: 0.0001)
        XCTAssertEqual(white.relativeLuminance, 1.0, accuracy: 0.0001)
        XCTAssertEqual(white.contrastRatio(against: black), 21.0, accuracy: 0.01)
        XCTAssertEqual(black.contrastRatio(against: white), 21.0, accuracy: 0.01)
        XCTAssertEqual(white.contrastRatio(against: white), 1.0, accuracy: 0.0001)

        // Alpha compositing 50% black over white yields mid-gray (0.5, 0.5, 0.5)
        let halfBlack = black.withAlpha(0.5).composited(over: white)
        XCTAssertEqual(halfBlack.red, 0.5, accuracy: 0.0001)
        XCTAssertEqual(halfBlack.green, 0.5, accuracy: 0.0001)
        XCTAssertEqual(halfBlack.blue, 0.5, accuracy: 0.0001)
        XCTAssertEqual(halfBlack.alpha, 1.0, accuracy: 0.0001)
    }

    func testLightModePairsMeetWCAG22AA() {
        let white = KeylooColorPalette.lightSurface
        let lightControl = KeylooColorPalette.lightControlSurface
        let onAccent = KeylooColorPalette.onAccentText.resolved(for: .light)

        // Filled buttons & selected rows
        let accentFill = KeylooColorPalette.accentFill.resolved(for: .light)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: accentFill), wcagAANormalTextMinimum)

        let recordFill = KeylooColorPalette.recordFill.resolved(for: .light)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: recordFill), wcagAANormalTextMinimum)

        // Selected row subtitle & shortcut / CURRENT APP pill on accentFill
        let selectedSubtitle = KeylooColorPalette.selectedRowSubtitle.resolved(for: .light)
        XCTAssertGreaterThanOrEqual(selectedSubtitle.contrastRatio(against: accentFill), wcagAANormalTextMinimum)

        let selectedPillBg = KeylooColorPalette.selectedRowPillFill.resolved(for: .light).composited(over: accentFill)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: selectedPillBg), wcagAANormalTextMinimum)

        // Accent text on white and subtle tint
        let accentText = KeylooColorPalette.accentText.resolved(for: .light)
        let accentTintBg = KeylooColorPalette.accentSubtleFill.resolved(for: .light).composited(over: white)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: white), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: accentTintBg), wcagAANormalTextMinimum)

        // Record / destructive text on light control surface and subtle tint
        let recordText = KeylooColorPalette.recordText.resolved(for: .light)
        let destructiveTintBg = KeylooColorPalette.destructiveSubtleFill.resolved(for: .light).composited(over: white)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: lightControl), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: destructiveTintBg), wcagAANormalTextMinimum)

        // Warning text on white and subtle tint
        let warningText = KeylooColorPalette.warningText.resolved(for: .light)
        let warningTintBg = KeylooColorPalette.warningSubtleFill.resolved(for: .light).composited(over: white)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: white), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: warningTintBg), wcagAANormalTextMinimum)

        // Success text on white and subtle tint
        let successText = KeylooColorPalette.successText.resolved(for: .light)
        let successTintBg = KeylooColorPalette.successSubtleFill.resolved(for: .light).composited(over: white)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: white), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: successTintBg), wcagAANormalTextMinimum)
    }

    func testDarkModePairsMeetWCAG22AA() {
        let darkSurface = KeylooColorPalette.darkSurface
        let onAccent = KeylooColorPalette.onAccentText.resolved(for: .dark)

        // Filled buttons & selected rows
        let accentFill = KeylooColorPalette.accentFill.resolved(for: .dark)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: accentFill), wcagAANormalTextMinimum)

        let recordFill = KeylooColorPalette.recordFill.resolved(for: .dark)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: recordFill), wcagAANormalTextMinimum)

        // Selected row subtitle & pill on accentFill
        let selectedSubtitle = KeylooColorPalette.selectedRowSubtitle.resolved(for: .dark)
        XCTAssertGreaterThanOrEqual(selectedSubtitle.contrastRatio(against: accentFill), wcagAANormalTextMinimum)

        let selectedPillBg = KeylooColorPalette.selectedRowPillFill.resolved(for: .dark).composited(over: accentFill)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: selectedPillBg), wcagAANormalTextMinimum)

        // Accent text on dark surface and subtle tint
        let accentText = KeylooColorPalette.accentText.resolved(for: .dark)
        let accentTintBg = KeylooColorPalette.accentSubtleFill.resolved(for: .dark).composited(over: darkSurface)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: darkSurface), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: accentTintBg), wcagAANormalTextMinimum)

        // Record / destructive text on dark surface and subtle tint
        let recordText = KeylooColorPalette.recordText.resolved(for: .dark)
        let destructiveTintBg = KeylooColorPalette.destructiveSubtleFill.resolved(for: .dark).composited(over: darkSurface)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: darkSurface), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: destructiveTintBg), wcagAANormalTextMinimum)

        // Warning text on dark surface and subtle tint
        let warningText = KeylooColorPalette.warningText.resolved(for: .dark)
        let warningTintBg = KeylooColorPalette.warningSubtleFill.resolved(for: .dark).composited(over: darkSurface)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: darkSurface), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: warningTintBg), wcagAANormalTextMinimum)

        // Success text on dark surface and subtle tint
        let successText = KeylooColorPalette.successText.resolved(for: .dark)
        let successTintBg = KeylooColorPalette.successSubtleFill.resolved(for: .dark).composited(over: darkSurface)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: darkSurface), wcagAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: successTintBg), wcagAANormalTextMinimum)
    }

    func testLightHighContrastPairsMeetWCAG22AAA() {
        let white = KeylooColorPalette.lightSurface
        let lightControl = KeylooColorPalette.lightControlSurface
        let onAccent = KeylooColorPalette.onAccentText.resolved(for: .lightHighContrast)

        let accentFill = KeylooColorPalette.accentFill.resolved(for: .lightHighContrast)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: accentFill), wcagAAANormalTextMinimum)

        let recordFill = KeylooColorPalette.recordFill.resolved(for: .lightHighContrast)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: recordFill), wcagAAANormalTextMinimum)

        let selectedSubtitle = KeylooColorPalette.selectedRowSubtitle.resolved(for: .lightHighContrast)
        XCTAssertGreaterThanOrEqual(selectedSubtitle.contrastRatio(against: accentFill), wcagAAANormalTextMinimum)

        let selectedPillBg = KeylooColorPalette.selectedRowPillFill.resolved(for: .lightHighContrast).composited(over: accentFill)
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: selectedPillBg), wcagAAANormalTextMinimum)

        let accentText = KeylooColorPalette.accentText.resolved(for: .lightHighContrast)
        let accentTintBg = KeylooColorPalette.accentSubtleFill.resolved(for: .lightHighContrast).composited(over: white)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: white), wcagAAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(accentText.contrastRatio(against: accentTintBg), wcagAAANormalTextMinimum)

        let recordText = KeylooColorPalette.recordText.resolved(for: .lightHighContrast)
        let destructiveTintBg = KeylooColorPalette.destructiveSubtleFill.resolved(for: .lightHighContrast).composited(over: white)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: lightControl), wcagAAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(recordText.contrastRatio(against: destructiveTintBg), wcagAAANormalTextMinimum)

        let warningText = KeylooColorPalette.warningText.resolved(for: .lightHighContrast)
        let warningTintBg = KeylooColorPalette.warningSubtleFill.resolved(for: .lightHighContrast).composited(over: white)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: white), wcagAAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(warningText.contrastRatio(against: warningTintBg), wcagAAANormalTextMinimum)

        let successText = KeylooColorPalette.successText.resolved(for: .lightHighContrast)
        let successTintBg = KeylooColorPalette.successSubtleFill.resolved(for: .lightHighContrast).composited(over: white)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: white), wcagAAANormalTextMinimum)
        XCTAssertGreaterThanOrEqual(successText.contrastRatio(against: successTintBg), wcagAAANormalTextMinimum)
    }

    func testDarkHighContrastImprovesOverStandardDarkMode() {
        let darkSurface = KeylooColorPalette.darkSurface
        let onAccent = KeylooColorPalette.onAccentText.resolved(for: .darkHighContrast)

        // Filled tokens meet AAA in Dark HC
        let accentFillHC = KeylooColorPalette.accentFill.resolved(for: .darkHighContrast)
        let accentFillStd = KeylooColorPalette.accentFill.resolved(for: .dark)
        XCTAssertGreaterThan(onAccent.contrastRatio(against: accentFillHC), onAccent.contrastRatio(against: accentFillStd))
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: accentFillHC), wcagAAANormalTextMinimum)

        let recordFillHC = KeylooColorPalette.recordFill.resolved(for: .darkHighContrast)
        let recordFillStd = KeylooColorPalette.recordFill.resolved(for: .dark)
        XCTAssertGreaterThan(onAccent.contrastRatio(against: recordFillHC), onAccent.contrastRatio(against: recordFillStd))
        XCTAssertGreaterThanOrEqual(onAccent.contrastRatio(against: recordFillHC), wcagAAANormalTextMinimum)

        // Text tokens on dark surface & tinted capsules strictly improve in Dark HC and meet AA
        let pairs: [(DynamicSRGBColor, DynamicSRGBColor)] = [
            (KeylooColorPalette.accentText, KeylooColorPalette.accentSubtleFill),
            (KeylooColorPalette.recordText, KeylooColorPalette.destructiveSubtleFill),
            (KeylooColorPalette.warningText, KeylooColorPalette.warningSubtleFill),
            (KeylooColorPalette.successText, KeylooColorPalette.successSubtleFill)
        ]

        for (fgToken, bgToken) in pairs {
            let fgStd = fgToken.resolved(for: .dark)
            let fgHC = fgToken.resolved(for: .darkHighContrast)
            let bgStd = bgToken.resolved(for: .dark).composited(over: darkSurface)
            let bgHC = bgToken.resolved(for: .darkHighContrast).composited(over: darkSurface)

            XCTAssertGreaterThan(fgHC.contrastRatio(against: darkSurface), fgStd.contrastRatio(against: darkSurface))
            XCTAssertGreaterThan(fgHC.contrastRatio(against: bgHC), fgStd.contrastRatio(against: bgStd))
            XCTAssertGreaterThanOrEqual(fgHC.contrastRatio(against: bgHC), wcagAANormalTextMinimum)
        }
    }
}
