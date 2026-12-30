import AppKit
import Foundation

@MainActor
public final class AppIconCache: ObservableObject {
    public static let shared = AppIconCache()

    private var cache: [String: NSImage] = [:]
    private let fallbackIcon: NSImage

    private init() {
        let icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: "App") ?? NSImage()
        icon.isTemplate = true
        self.fallbackIcon = icon
    }

    public func icon(forBundleID bundleID: String?) -> NSImage {
        guard let bundleID = bundleID, !bundleID.isEmpty else {
            return fallbackIcon
        }
        if let cached = cache[bundleID] {
            return cached
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return fallbackIcon
        }
        let img = NSWorkspace.shared.icon(forFile: appURL.path)
        img.size = NSSize(width: 32, height: 32)
        cache[bundleID] = img
        return img
    }

    public func installedApps() -> [(bundleID: String, name: String)] {
        let running = NSWorkspace.shared.runningApplications
            .compactMap { app -> (bundleID: String, name: String)? in
                guard let id = app.bundleIdentifier,
                      let name = app.localizedName,
                      app.activationPolicy == .regular else { return nil }
                return (id, name)
            }
        var seen = Set<String>()
        var unique: [(bundleID: String, name: String)] = []
        for item in running where !seen.contains(item.bundleID) {
            seen.insert(item.bundleID)
            unique.append(item)
        }
        return unique.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
