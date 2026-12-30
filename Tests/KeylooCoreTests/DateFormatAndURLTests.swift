import CoreGraphics
import KeylooCore
import KeylooEngine
import XCTest

final class DateFormatAndURLTests: XCTestCase {
    func testDateFormatSpecPresetsAndCustomTokens() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 14
        comps.minute = 5
        comps.second = 9
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: comps)!
        let utc = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(DateFormatSpec.isoDate.format(date, timeZone: utc), "2026-12-30")
        XCTAssertEqual(DateFormatSpec.usDate.format(date, timeZone: utc), "12/30/2026")
        XCTAssertEqual(DateFormatSpec.longDate.format(date, timeZone: utc), "Dec 30, 2026")
        XCTAssertEqual(DateFormatSpec.timestamp.format(date, timeZone: utc), "2026-12-30 14:05")
    }

    func testMacroURLParserValidAndInvalidURLs() {
        let id = UUID()
        let uuidURL = URL(string: "keyloo://run-macro/\(id.uuidString)?repeat=4")!
        XCTAssertEqual(MacroURLParser.parse(uuidURL), MacroURLCommand(target: .id(id), repeatCount: 4))

        let nameURL = URL(string: "keyloo://run-macro/Insert%20Today%27s%20Date")!
        XCTAssertEqual(MacroURLParser.parse(nameURL), MacroURLCommand(target: .name("Insert Today's Date"), repeatCount: 1))

        XCTAssertNil(MacroURLParser.parse(URL(string: "https://example.com/run-macro/abc")!))
        XCTAssertNil(MacroURLParser.parse(URL(string: "keyloo://other/abc")!))
        XCTAssertNil(MacroURLParser.parse(URL(string: "keyloo://run-macro/")!))

        let macro = Macro(id: id, name: "Test")
        XCTAssertEqual(MacroURLParser.makeRunURL(for: macro, repeatCount: 3).absoluteString, "keyloo://run-macro/\(id.uuidString)?repeat=3")
    }

    func testRelativePointCornerResolution() {
        let frame = CGRect(x: 100, y: 50, width: 800, height: 600)
        for corner in RelativeCorner.allCases {
            let point = CGPoint(x: 780, y: 520)
            let rel = RelativePoint.from(screenPoint: point, windowFrame: frame, baseCorner: corner)
            let restored = rel.resolveScreenPoint(windowFrame: frame)
            XCTAssertEqual(restored.x, point.x, accuracy: 0.001)
            XCTAssertEqual(restored.y, point.y, accuracy: 0.001)
        }
    }

    func testMouseWiggleDetector() {
        let detector = MouseWiggleDetector(windowSeconds: 0.55, minimumSegmentDX: 25, requiredReversals: 4)

        // Steady rightward drag must NOT trigger
        for i in 0..<10 {
            XCTAssertFalse(detector.recordMousePoint(CGPoint(x: CGFloat(i * 40), y: 100), timestamp: Double(i) * 0.04))
        }

        // Rapid left/right reversals MUST trigger
        detector.reset()
        let xs: [CGFloat] = [100, 160, 100, 160, 100, 160, 100]
        var triggered = false
        for (i, x) in xs.enumerated() {
            if detector.recordMousePoint(CGPoint(x: x, y: 100), timestamp: 10.0 + Double(i) * 0.05) {
                triggered = true
                break
            }
        }
        XCTAssertTrue(triggered)
    }
}
