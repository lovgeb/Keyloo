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
            return displayLabel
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
        DateFormatterCache.shared.format(date, pattern: patternString, locale: locale, timeZone: timeZone)
    }

    static let maxCachedFormatters = DateFormatterCache.maxEntries

    static var cachedFormatterCount: Int {
        DateFormatterCache.shared.count
    }

    static func clearFormatterCache() {
        DateFormatterCache.shared.removeAll()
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

private final class DateFormatterCache: @unchecked Sendable {
    private struct Key: Hashable {
        let pattern: String
        let locale: Locale
        let timeZone: TimeZone
    }

    static let shared = DateFormatterCache()
    static let maxEntries = 64

    private let lock = NSLock()
    private var formatters: [Key: DateFormatter] = [:]
    private var insertionOrder: [Key] = []

    func format(_ date: Date, pattern: String, locale: Locale, timeZone: TimeZone) -> String {
        let key = Key(pattern: pattern, locale: locale, timeZone: timeZone)
        return lock.withLock {
            let formatter: DateFormatter
            if let cached = formatters[key] {
                formatter = cached
            } else {
                while formatters.count >= Self.maxEntries, !insertionOrder.isEmpty {
                    let evictedKey = insertionOrder.removeFirst()
                    formatters.removeValue(forKey: evictedKey)
                }
                let created = DateFormatter()
                created.locale = locale
                created.timeZone = timeZone
                created.dateFormat = pattern
                formatters[key] = created
                insertionOrder.append(key)
                formatter = created
            }
            return formatter.string(from: date)
        }
    }

    var count: Int {
        lock.withLock {
            formatters.count
        }
    }

    func removeAll() {
        lock.withLock {
            formatters.removeAll()
            insertionOrder.removeAll()
        }
    }
}
