import Foundation

/// Canonical user-facing labels shared across Keyloo menus, Settings, step editors, and error alerts.
public enum KeylooTerminology {
    public static let pauseForUser = "Pause for User"
    public static let resumePausedMacro = "Resume Paused Macro"
    public static let menuBarItem = "Menu Bar Item"
    public static let menuBarItemFieldLabel = "Menu bar item:"
    public static let deletedMacro = "Deleted Macro"
    public static let unavailableBrowser = "Unavailable browser"
    public static let websiteTabDetectionHelp =
        "Works in Safari, Chrome, Arc, Brave, Edge, Firefox, Zen, Vivaldi, and Orion. "
        + "macOS Automation permission is required to detect the active browser tab."
}

/// Pure-Foundation resolver mapping browser bundle identifiers to friendly display names.
public enum BrowserDisplayNameResolver {
    /// Resolves a browser bundle identifier using a caller-supplied lookup closure,
    /// returning `nil` when the identifier is empty or unresolved.
    public static func resolve(
        bundleID: String?,
        lookup: (String) -> String?
    ) -> String? {
        guard let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else {
            return nil
        }
        guard let name = lookup(trimmed)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.isEmpty
        else {
            return nil
        }
        return name
    }

    /// Resolves a browser bundle identifier case-insensitively against a known browser list,
    /// returning `nil` when no matching entry exists.
    public static func resolve(
        bundleID: String?,
        in browsers: [(bundleID: String, name: String)]
    ) -> String? {
        resolve(bundleID: bundleID) { trimmed in
            browsers.first(where: { $0.bundleID.caseInsensitiveCompare(trimmed) == .orderedSame })?.name
        }
    }

    /// Resolves a browser bundle identifier using a lookup closure, falling back to
    /// `KeylooTerminology.unavailableBrowser` when unresolved.
    public static func displayName(
        for bundleID: String?,
        lookup: (String) -> String?
    ) -> String {
        resolve(bundleID: bundleID, lookup: lookup) ?? KeylooTerminology.unavailableBrowser
    }

    /// Resolves a browser bundle identifier against a known browser list, falling back to
    /// `KeylooTerminology.unavailableBrowser` when unresolved.
    public static func displayName(
        for bundleID: String?,
        in browsers: [(bundleID: String, name: String)]
    ) -> String {
        resolve(bundleID: bundleID, in: browsers) ?? KeylooTerminology.unavailableBrowser
    }
}
