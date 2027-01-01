import Foundation

public enum OpenURLValidator {
    public static let allowedSchemes: Set<String> = ["http", "https"]

    /// Validates that `rawString` is an `http` or `https` URL with a non-empty host.
    public static func validatedURL(from rawString: String) -> URL? {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            allowedSchemes.contains(scheme),
            let host = url.host,
            !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }
        return url
    }

    public static func isValidWebURL(_ rawString: String) -> Bool {
        validatedURL(from: rawString) != nil
    }

    /// Returns `true` when `bundleID` is nil/empty (default browser) or matches one of
    /// `allowedBrowserBundleIDs` (case-insensitively).
    public static func isAllowedBrowserBundleID(
        _ bundleID: String?,
        allowedBrowserBundleIDs: Set<String>
    ) -> Bool {
        guard let raw = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            return true
        }
        return allowedBrowserBundleIDs.contains { existing in
            existing.caseInsensitiveCompare(raw) == .orderedSame
        }
    }
}
