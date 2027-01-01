import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
struct ActivateAppPickerView: View {
    private let runningAppsStore: RunningAppsStore
    let app: AppReference
    let onSelectApp: @MainActor (AppReference) -> Void
    @State private var showAppPicker = false
    private var metrics = KeylooScaledMetrics()

    init(
        app: AppReference,
        runningAppsStore: RunningAppsStore? = nil,
        onSelectApp: @escaping @MainActor (AppReference) -> Void
    ) {
        self.app = app
        self.runningAppsStore = runningAppsStore ?? .shared
        self.onSelectApp = onSelectApp
    }

    var body: some View {
        Button {
            showAppPicker.toggle()
        } label: {
            HStack(spacing: metrics.compactSpacing) {
                AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                Text(app.name)
                    .font(KeylooTypography.calloutMedium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(KeylooTypography.caption2Semibold)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: metrics.wideControlMaxWidth, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(NSColor.controlBackgroundColor)))
            .keylooInputBorder(cornerRadius: 7)
        }
        .buttonStyle(.accessibleIcon(cornerRadius: 7))
        .accessibilityLabel("Application to activate")
        .accessibilityValue(app.name)
        .popover(isPresented: $showAppPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading(
                    "Activate Application",
                    font: KeylooTypography.popoverTitle,
                    level: .h1
                )

                SearchableAppPickerView(
                    selectedBundleID: app.bundleID,
                    runningAppsStore: runningAppsStore
                ) { selected in
                    onSelectApp(AppReference(bundleID: selected.bundleID, name: selected.name))
                    showAppPicker = false
                }
            }
            .padding(12)
            .frame(
                minWidth: KeylooLayoutBounds.scopePopoverMinWidth,
                idealWidth: KeylooLayoutBounds.scopePopoverIdealWidth,
                maxWidth: KeylooLayoutBounds.scopePopoverMaxWidth
            )
        }
    }
}
