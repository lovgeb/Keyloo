import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
struct DockItemPickerView: View {
    private static let customModeTag = "__keyloo_custom_dock_item__"

    @ObservedObject private var runningAppsStore: RunningAppsStore
    let itemName: String
    let targetBundleID: String?
    let onChange: @MainActor (String, String?, Bool) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        itemName: String,
        targetBundleID: String?,
        runningAppsStore: RunningAppsStore? = nil,
        onChange: @escaping @MainActor (String, String?, Bool) -> Void
    ) {
        self.itemName = itemName
        self.targetBundleID = targetBundleID
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
        self.onChange = onChange
    }

    var body: some View {
        let apps = runningAppsStore.installedApps()
        let trimmedBundleID = targetBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let matchedApp: RunningAppInfo? =
            trimmedBundleID.isEmpty
            ? nil
            : apps.first(where: { $0.bundleID.caseInsensitiveCompare(trimmedBundleID) == .orderedSame })
        let isCustomMode = trimmedBundleID.isEmpty
        let selectionTag: String =
            isCustomMode
            ? Self.customModeTag
            : (matchedApp?.bundleID ?? trimmedBundleID)

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            LabeledFieldRow(
                "Dock icon:",
                labelFont: KeylooTypography.callout,
                labelColor: .secondary,
                spacing: metrics.compactSpacing
            ) {
                Picker(
                    "Dock item",
                    selection: Binding<String>(
                        get: { selectionTag },
                        set: { newTag in
                            if newTag == Self.customModeTag {
                                onChange(itemName, nil, false)
                            } else if let selectedApp = apps.first(where: { $0.bundleID == newTag }) {
                                onChange(selectedApp.name, selectedApp.bundleID, false)
                            } else {
                                let fallbackName = itemName.isEmpty ? newTag : itemName
                                onChange(fallbackName, newTag, false)
                            }
                        }
                    )
                ) {
                    if !isCustomMode && matchedApp == nil {
                        Text(itemName.isEmpty ? trimmedBundleID : itemName).tag(trimmedBundleID)
                    }
                    ForEach(apps, id: \.bundleID) { app in
                        Text(app.name).tag(app.bundleID)
                    }
                    Divider()
                    Text("Custom Dock Item…").tag(Self.customModeTag)
                }
                .labelsHidden()
                .font(KeylooTypography.callout)
                .frame(maxWidth: metrics.wideControlMaxWidth)
                .accessibilityLabel("Dock item target")
            }

            if isCustomMode {
                LabeledFieldRow(
                    "Item name:",
                    labelFont: KeylooTypography.footnote,
                    labelColor: .secondary,
                    spacing: metrics.compactSpacing
                ) {
                    TextField(
                        "Dock item name (e.g. Downloads)",
                        text: Binding<String>(
                            get: { itemName },
                            set: { onChange($0, nil, true) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                }
            }
        }
    }
}

@MainActor
struct ActivateAppPickerView: View {
    @ObservedObject private var runningAppsStore: RunningAppsStore
    let app: AppReference
    let onSelectApp: @MainActor (AppReference) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        app: AppReference,
        runningAppsStore: RunningAppsStore? = nil,
        onSelectApp: @escaping @MainActor (AppReference) -> Void
    ) {
        self.app = app
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
        self.onSelectApp = onSelectApp
    }

    var body: some View {
        HStack(spacing: metrics.controlSpacing) {
            Picker(
                "App",
                selection: Binding(
                    get: { app.bundleID },
                    set: { newID in
                        let name =
                            runningAppsStore.installedApps().first(where: { $0.bundleID == newID })?.name ?? newID
                        onSelectApp(AppReference(bundleID: newID, name: name))
                    }
                )
            ) {
                Text(app.name).tag(app.bundleID)
                ForEach(runningAppsStore.installedApps().filter { $0.bundleID != app.bundleID }, id: \.bundleID) {
                    item in
                    Text(item.name).tag(item.bundleID)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(maxWidth: metrics.wideControlMaxWidth)
        }
    }
}

@MainActor
struct OpenURLBrowserPickerView: View {
    @ObservedObject private var iconCache: AppIconCache
    let browserBundleID: String?
    let onSelectBrowser: @MainActor (String?) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        browserBundleID: String?,
        iconCache: AppIconCache? = nil,
        onSelectBrowser: @escaping @MainActor (String?) -> Void
    ) {
        self.browserBundleID = browserBundleID
        self._iconCache = ObservedObject(wrappedValue: iconCache ?? .shared)
        self.onSelectBrowser = onSelectBrowser
    }

    var body: some View {
        let browsers = iconCache.installedWebBrowsers()
        let trimmedBrowserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isKnownBrowser =
            trimmedBrowserID.isEmpty
            || browsers.contains(where: { $0.bundleID.caseInsensitiveCompare(trimmedBrowserID) == .orderedSame })

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            LabeledFieldRow(
                "Browser:",
                labelFont: KeylooTypography.footnote,
                labelColor: .secondary,
                spacing: metrics.controlSpacing
            ) {
                Picker(
                    "Browser",
                    selection: Binding(
                        get: { isKnownBrowser ? trimmedBrowserID : "" },
                        set: { newID in
                            onSelectBrowser(newID.isEmpty ? nil : newID)
                        }
                    )
                ) {
                    Text("Default Browser").tag("")
                    ForEach(browsers, id: \.bundleID) { browser in
                        Text(browser.name).tag(browser.bundleID)
                    }
                }
                .labelsHidden()
                .font(KeylooTypography.callout)
                .frame(maxWidth: metrics.browserPickerMaxWidth)
            }

            if iconCache.hasLoadedWebBrowsers && !isKnownBrowser {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.compactSpacing) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(KeylooTheme.recordText)
                        Text("Unverified browser: \(trimmedBrowserID)")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(KeylooTheme.recordText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Reset to Default") {
                            onSelectBrowser(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: 24)
                    }
                    VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                        HStack(alignment: .top, spacing: metrics.compactSpacing) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(KeylooTypography.smallIcon)
                                .foregroundColor(KeylooTheme.recordText)
                            Text("Unverified browser: \(trimmedBrowserID)")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(KeylooTheme.recordText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button("Reset to Default") {
                            onSelectBrowser(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(minHeight: 24)
                    }
                }
            }
        }
    }
}
