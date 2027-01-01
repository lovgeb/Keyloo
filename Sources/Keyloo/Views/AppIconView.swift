import KeylooEngine
import SwiftUI

/// Renders an application icon backed by `AppIconCache`, showing the fallback symbol
/// immediately on cache misses and swapping in the resolved icon once background loading finishes.
@MainActor
struct AppIconView: View {
    @ObservedObject private var iconCache: AppIconCache
    let bundleID: String?
    let size: CGFloat

    init(bundleID: String?, size: CGFloat, iconCache: AppIconCache? = nil) {
        self.bundleID = bundleID
        self.size = size
        self._iconCache = ObservedObject(wrappedValue: iconCache ?? .shared)
    }

    var body: some View {
        Image(nsImage: iconCache.icon(forBundleID: bundleID))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
