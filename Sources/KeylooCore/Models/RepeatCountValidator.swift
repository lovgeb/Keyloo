import Foundation

/// Validation error for user-entered macro repeat counts.
public enum RepeatCountValidationError: Error, Equatable, Sendable {
    case empty
    case notANumber
    case outOfRange(min: Int, max: Int)

    public var message: String {
        switch self {
        case .empty, .notANumber:
            return "Enter a whole number from \(RepeatCountValidator.minCount) to \(RepeatCountValidator.maxCount)."
        case .outOfRange(let min, let max):
            return "Enter a count between \(min) and \(max)."
        }
    }
}

/// Validates and parses user-entered macro repeat counts against the allowed `1...500` range.
public enum RepeatCountValidator {
    public static let minCount = 1
    public static let maxCount = 500
    public static let allowedRange = minCount...maxCount

    public static func validate(_ raw: String) -> Result<Int, RepeatCountValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.empty)
        }
        guard let value = Int(trimmed) else {
            return .failure(.notANumber)
        }
        guard allowedRange.contains(value) else {
            return .failure(.outOfRange(min: minCount, max: maxCount))
        }
        return .success(value)
    }
}
