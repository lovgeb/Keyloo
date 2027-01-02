import Foundation

public enum DateFormatPart: Codable, Hashable, Sendable {
    case weekdayShort
    case weekdayFull
    case monthNumeric
    case monthPadded
    case monthShort
    case monthFull
    case dayNumeric
    case dayPadded
    case yearTwoDigit
    case yearFull
    case hour24
    case hour12
    case minute
    case second
    case amPm
    case literal(String)

    public var dateFormatPattern: String {
        switch self {
        case .weekdayShort: return "EEE"
        case .weekdayFull: return "EEEE"
        case .monthNumeric: return "M"
        case .monthPadded: return "MM"
        case .monthShort: return "MMM"
        case .monthFull: return "MMMM"
        case .dayNumeric: return "d"
        case .dayPadded: return "dd"
        case .yearTwoDigit: return "yy"
        case .yearFull: return "yyyy"
        case .hour24: return "HH"
        case .hour12: return "h"
        case .minute: return "mm"
        case .second: return "ss"
        case .amPm: return "a"
        case .literal(let text):
            let escaped = text.replacingOccurrences(of: "'", with: "''")
            return escaped.isEmpty ? "" : "'\(escaped)'"
        }
    }

    public var displayLabel: String {
        switch self {
        case .weekdayShort: return "Mon"
        case .weekdayFull: return "Monday"
        case .monthNumeric: return "M"
        case .monthPadded: return "MM"
        case .monthShort: return "Dec"
        case .monthFull: return "December"
        case .dayNumeric: return "D"
        case .dayPadded: return "DD"
        case .yearTwoDigit: return "YY"
        case .yearFull: return "YYYY"
        case .hour24: return "HH"
        case .hour12: return "h"
        case .minute: return "mm"
        case .second: return "ss"
        case .amPm: return "AM/PM"
        case .literal(let text): return text
        }
    }

    public var tokenLabel: String {
        switch self {
        case .weekdayShort: return "Weekday (Short)"
        case .weekdayFull: return "Weekday (Full)"
        case .monthNumeric: return "Month (1-12)"
        case .monthPadded: return "Month (01-12)"
        case .monthShort: return "Month (Short)"
        case .monthFull: return "Month (Full)"
        case .dayNumeric: return "Day (1-31)"
        case .dayPadded: return "Day (01-31)"
        case .yearTwoDigit: return "Year (2-digit)"
        case .yearFull: return "Year (4-digit)"
        case .hour24: return "Hour (24h)"
        case .hour12: return "Hour (12h)"
        case .minute: return "Minute"
        case .second: return "Second"
        case .amPm: return "AM/PM"
        case .literal(let text): return text
        }
    }

    public var tokenTooltip: String {
        switch self {
        case .weekdayShort: return "Abbreviated weekday name (e.g. Mon)"
        case .weekdayFull: return "Full weekday name (e.g. Monday)"
        case .monthNumeric: return "Month number without leading zero (1-12)"
        case .monthPadded: return "Two-digit month with leading zero (01-12)"
        case .monthShort: return "Abbreviated month name (e.g. Dec)"
        case .monthFull: return "Full month name (e.g. December)"
        case .dayNumeric: return "Day of month without leading zero (1-31)"
        case .dayPadded: return "Two-digit day of month with leading zero (01-31)"
        case .yearTwoDigit: return "Two-digit year (e.g. 26)"
        case .yearFull: return "Four-digit year (e.g. 2026)"
        case .hour24: return "24-hour clock with leading zero (00-23)"
        case .hour12: return "12-hour clock without leading zero (1-12)"
        case .minute: return "Two-digit minute with leading zero (00-59)"
        case .second: return "Two-digit second with leading zero (00-59)"
        case .amPm: return "AM or PM period indicator for 12-hour time"
        case .literal(let text): return text.isEmpty ? "Empty literal text" : "Literal text \"\(text)\""
        }
    }

    public func liveExample(
        for date: Date = Date(),
        locale: Locale = Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone = .current
    ) -> String {
        if case .literal(let text) = self {
            return text
        }
        return DateFormatSpec(parts: [self]).format(date, locale: locale, timeZone: timeZone)
    }

    public var accessibleTokenName: String {
        switch self {
        case .literal(let text):
            switch text {
            case "", " ":
                return "space"
            case ", ":
                return "comma space"
            case "-":
                return "hyphen"
            case "/":
                return "slash"
            case ":":
                return "colon"
            case ",":
                return "comma"
            case ".":
                return "period"
            case "_":
                return "underscore"
            case "\t":
                return "tab"
            default:
                if text.allSatisfy({ $0 == " " }) {
                    return "\(text.count) spaces"
                }
                return text
            }
        default:
            return tokenLabel
        }
    }
}

public struct DateFormatSpec: Codable, Hashable, Sendable {
    public var parts: [DateFormatPart]

    public init(parts: [DateFormatPart]) {
        self.parts = parts
    }

    public var patternString: String {
        parts.map(\.dateFormatPattern).joined()
    }

    public func format(_ date: Date, locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = .current)
        -> String
    {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = patternString
        return formatter.string(from: date)
    }

    public static let isoDate = DateFormatSpec(parts: [
        .yearFull, .literal("-"), .monthPadded, .literal("-"), .dayPadded
    ])

    public static let usDate = DateFormatSpec(parts: [
        .monthPadded, .literal("/"), .dayPadded, .literal("/"), .yearFull
    ])

    public static let longDate = DateFormatSpec(parts: [
        .monthShort, .literal(" "), .dayNumeric, .literal(", "), .yearFull
    ])

    public static let timestamp = DateFormatSpec(parts: [
        .yearFull, .literal("-"), .monthPadded, .literal("-"), .dayPadded,
        .literal(" "), .hour24, .literal(":"), .minute
    ])

    public static let presets: [(name: String, spec: DateFormatSpec)] = [
        ("ISO 8601 (YYYY-MM-DD)", .isoDate),
        ("US (MM/DD/YYYY)", .usDate),
        ("Long (Dec 30, 2026)", .longDate),
        ("Timestamp (YYYY-MM-DD HH:mm)", .timestamp)
    ]
}
