import AppKit
import KeylooEngine
import SwiftUI

/// Renders an application icon backed by `AppIconCache`, showing the fallback symbol
/// immediately on cache misses and swapping in the resolved icon once background loading finishes.
@MainActor
struct AppIconView: View {
    private let iconCache: AppIconCache
    let bundleID: String?
    let size: CGFloat

    @State private var loadedBundleID: String?
    @State private var loadedImage: NSImage?

    init(bundleID: String?, size: CGFloat, iconCache: AppIconCache? = nil) {
        self.bundleID = bundleID
        self.size = size
        self.iconCache = iconCache ?? .shared
    }

    private var displayImage: NSImage {
        if let bundleID, !bundleID.isEmpty {
            if loadedBundleID == bundleID, let loadedImage {
                return loadedImage
            }
            if let cached = iconCache.cachedIcon(forBundleID: bundleID) {
                return cached
            }
        }
        return iconCache.fallbackIcon
    }

    var body: some View {
        Image(nsImage: displayImage)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .task(id: bundleID) {
                guard let bundleID, !bundleID.isEmpty else {
                    loadedBundleID = nil
                    loadedImage = nil
                    return
                }
                if let cached = iconCache.cachedIcon(forBundleID: bundleID) {
                    loadedBundleID = bundleID
                    loadedImage = cached
                    return
                }
                for await image in iconCache.iconUpdates(forBundleID: bundleID) {
                    guard !Task.isCancelled else { break }
                    loadedBundleID = bundleID
                    loadedImage = image
                }
            }
    }
}
