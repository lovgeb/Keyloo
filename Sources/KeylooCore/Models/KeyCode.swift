import Foundation

/// Virtual key codes for macOS ANSI keyboards (Carbon HIToolbox `kVK_*` values).
public enum KeyCode: String, Codable, CaseIterable, Hashable, Sendable {
    // Letters
    case a, b, c, d, e, f, g, h, i, j, k, l, m
    case n, o, p, q, r, s, t, u, v, w, x, y, z

    // Top-row digits
    case zero, one, two, three, four, five, six, seven, eight, nine

    // Punctuation & symbols
    case minus, equal, leftBracket, rightBracket, backslash
    case semicolon, quote, comma, period, slash, grave

    // Control & navigation
    case `return`, tab, space, delete, forwardDelete, escape
    case home, end, pageUp, pageDown
    case leftArrow, rightArrow, upArrow, downArrow
    case help

    // Function keys
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10
    case f11, f12, f13, f14, f15, f16, f17, f18, f19, f20

    // Keypad
    case keypadZero, keypadOne, keypadTwo, keypadThree, keypadFour
    case keypadFive, keypadSix, keypadSeven, keypadEight, keypadNine
    case keypadDecimal, keypadMultiply, keypadPlus, keypadClear
    case keypadDivide, keypadEnter, keypadMinus, keypadEquals

    public var virtualKeyCode: UInt16 {
        switch self {
        case .a: return 0x00
        case .s: return 0x01
        case .d: return 0x02
        case .f: return 0x03
        case .h: return 0x04
        case .g: return 0x05
        case .z: return 0x06
        case .x: return 0x07
        case .c: return 0x08
        case .v: return 0x09
        case .b: return 0x0B
        case .q: return 0x0C
        case .w: return 0x0D
        case .e: return 0x0E
        case .r: return 0x0F
        case .y: return 0x10
        case .t: return 0x11
        case .one: return 0x12
        case .two: return 0x13
        case .three: return 0x14
        case .four: return 0x15
        case .six: return 0x16
        case .five: return 0x17
        case .equal: return 0x18
        case .nine: return 0x19
        case .seven: return 0x1A
        case .minus: return 0x1B
        case .eight: return 0x1C
        case .zero: return 0x1D
        case .rightBracket: return 0x1E
        case .o: return 0x1F
        case .u: return 0x20
        case .leftBracket: return 0x21
        case .i: return 0x22
        case .p: return 0x23
        case .return: return 0x24
        case .l: return 0x25
        case .j: return 0x26
        case .quote: return 0x27
        case .k: return 0x28
        case .semicolon: return 0x29
        case .backslash: return 0x2A
        case .comma: return 0x2B
        case .slash: return 0x2C
        case .n: return 0x2D
        case .m: return 0x2E
        case .period: return 0x2F
        case .tab: return 0x30
        case .space: return 0x31
        case .grave: return 0x32
        case .delete: return 0x33
        case .escape: return 0x35
        case .f17: return 0x40
        case .keypadDecimal: return 0x41
        case .keypadMultiply: return 0x43
        case .keypadPlus: return 0x45
        case .keypadClear: return 0x47
        case .keypadDivide: return 0x4B
        case .keypadEnter: return 0x4C
        case .keypadMinus: return 0x4E
        case .f18: return 0x4F
        case .f19: return 0x50
        case .keypadEquals: return 0x51
        case .keypadZero: return 0x52
        case .keypadOne: return 0x53
        case .keypadTwo: return 0x54
        case .keypadThree: return 0x55
        case .keypadFour: return 0x56
        case .keypadFive: return 0x57
        case .keypadSix: return 0x58
        case .keypadSeven: return 0x59
        case .f20: return 0x5A
        case .keypadEight: return 0x5B
        case .keypadNine: return 0x5C
        case .f5: return 0x60
        case .f6: return 0x61
        case .f7: return 0x62
        case .f3: return 0x63
        case .f8: return 0x64
        case .f9: return 0x65
        case .f11: return 0x67
        case .f13: return 0x69
        case .f16: return 0x6A
        case .f14: return 0x6B
        case .f10: return 0x6D
        case .f12: return 0x6F
        case .f15: return 0x71
        case .help: return 0x72
        case .home: return 0x73
        case .pageUp: return 0x74
        case .forwardDelete: return 0x75
        case .f4: return 0x76
        case .end: return 0x77
        case .f2: return 0x78
        case .pageDown: return 0x79
        case .f1: return 0x7A
        case .leftArrow: return 0x7B
        case .rightArrow: return 0x7C
        case .downArrow: return 0x7D
        case .upArrow: return 0x7E
        }
    }

    private static let keyCodeMap: [UInt16: KeyCode] = {
        var map: [UInt16: KeyCode] = [:]
        for key in KeyCode.allCases {
            map[key.virtualKeyCode] = key
        }
        return map
    }()

    public init?(keyCode: UInt16) {
        guard let matched = Self.keyCodeMap[keyCode] else { return nil }
        self = matched
    }

    /// Returns true if pressing this key normally inserts printable text (e.g. letters, digits, punctuation, space).
    public var isPrintable: Bool {
        character(withShift: false) != nil
    }

    public func character(withShift shifted: Bool) -> String? {
        switch self {
        case .a: return shifted ? "A" : "a"
        case .b: return shifted ? "B" : "b"
        case .c: return shifted ? "C" : "c"
        case .d: return shifted ? "D" : "d"
        case .e: return shifted ? "E" : "e"
        case .f: return shifted ? "F" : "f"
        case .g: return shifted ? "G" : "g"
        case .h: return shifted ? "H" : "h"
        case .i: return shifted ? "I" : "i"
        case .j: return shifted ? "J" : "j"
        case .k: return shifted ? "K" : "k"
        case .l: return shifted ? "L" : "l"
        case .m: return shifted ? "M" : "m"
        case .n: return shifted ? "N" : "n"
        case .o: return shifted ? "O" : "o"
        case .p: return shifted ? "P" : "p"
        case .q: return shifted ? "Q" : "q"
        case .r: return shifted ? "R" : "r"
        case .s: return shifted ? "S" : "s"
        case .t: return shifted ? "T" : "t"
        case .u: return shifted ? "U" : "u"
        case .v: return shifted ? "V" : "v"
        case .w: return shifted ? "W" : "w"
        case .x: return shifted ? "X" : "x"
        case .y: return shifted ? "Y" : "y"
        case .z: return shifted ? "Z" : "z"
        case .zero: return shifted ? ")" : "0"
        case .one: return shifted ? "!" : "1"
        case .two: return shifted ? "@" : "2"
        case .three: return shifted ? "#" : "3"
        case .four: return shifted ? "$" : "4"
        case .five: return shifted ? "%" : "5"
        case .six: return shifted ? "^" : "6"
        case .seven: return shifted ? "&" : "7"
        case .eight: return shifted ? "*" : "8"
        case .nine: return shifted ? "(" : "9"
        case .minus: return shifted ? "_" : "-"
        case .equal: return shifted ? "+" : "="
        case .leftBracket: return shifted ? "{" : "["
        case .rightBracket: return shifted ? "}" : "]"
        case .backslash: return shifted ? "|" : "\\"
        case .semicolon: return shifted ? ":" : ";"
        case .quote: return shifted ? "\"" : "'"
        case .comma: return shifted ? "<" : ","
        case .period: return shifted ? ">" : "."
        case .slash: return shifted ? "?" : "/"
        case .grave: return shifted ? "~" : "`"
        case .space: return " "
        case .keypadZero: return "0"
        case .keypadOne: return "1"
        case .keypadTwo: return "2"
        case .keypadThree: return "3"
        case .keypadFour: return "4"
        case .keypadFive: return "5"
        case .keypadSix: return "6"
        case .keypadSeven: return "7"
        case .keypadEight: return "8"
        case .keypadNine: return "9"
        case .keypadDecimal: return "."
        case .keypadMultiply: return "*"
        case .keypadPlus: return "+"
        case .keypadDivide: return "/"
        case .keypadMinus: return "-"
        case .keypadEquals: return "="
        default: return nil
        }
    }

    public var displaySymbol: String {
        switch self {
        case .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
             .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z:
            return rawValue.uppercased()
        case .zero: return "0"
        case .one: return "1"
        case .two: return "2"
        case .three: return "3"
        case .four: return "4"
        case .five: return "5"
        case .six: return "6"
        case .seven: return "7"
        case .eight: return "8"
        case .nine: return "9"
        case .minus: return "-"
        case .equal: return "="
        case .leftBracket: return "["
        case .rightBracket: return "]"
        case .backslash: return "\\"
        case .semicolon: return ";"
        case .quote: return "'"
        case .comma: return ","
        case .period: return "."
        case .slash: return "/"
        case .grave: return "`"
        case .return: return "↩"
        case .tab: return "⇥"
        case .space: return "Space"
        case .delete: return "⌫"
        case .forwardDelete: return "⌦"
        case .escape: return "⎋"
        case .home: return "↖"
        case .end: return "↘"
        case .pageUp: return "⇞"
        case .pageDown: return "⇟"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .help: return "Help"
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10,
             .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20:
            return rawValue.uppercased()
        case .keypadZero: return "Num0"
        case .keypadOne: return "Num1"
        case .keypadTwo: return "Num2"
        case .keypadThree: return "Num3"
        case .keypadFour: return "Num4"
        case .keypadFive: return "Num5"
        case .keypadSix: return "Num6"
        case .keypadSeven: return "Num7"
        case .keypadEight: return "Num8"
        case .keypadNine: return "Num9"
        case .keypadDecimal: return "Num."
        case .keypadMultiply: return "Num*"
        case .keypadPlus: return "Num+"
        case .keypadClear: return "⌧"
        case .keypadDivide: return "Num/"
        case .keypadEnter: return "⌤"
        case .keypadMinus: return "Num-"
        case .keypadEquals: return "Num="
        }
    }
}
