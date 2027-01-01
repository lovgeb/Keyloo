import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct ScopePickerPopover: View {
    @Binding var scope: ShortcutScope
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var runningAppsStore: RunningAppsStore
    @ObservedObject private var permissions: PermissionsManager
    private let browserHostCache: ActiveBrowserHostCache?

    @State private var websiteHost: String = ""
    @State private var websiteHostError: String?
    @State private var appSearchQuery: String = ""
    @State private var recentBrowserHost: RecentBrowserHost?
    private var metrics = KeylooScaledMetrics()

    public init(
        scope: Binding<ShortcutScope>,
        browserHostCache: ActiveBrowserHostCache? = nil,
        permissions: PermissionsManager? = nil,
        runningAppsStore: RunningAppsStore? = nil
    ) {
        self._scope = scope
        self.browserHostCache = browserHostCache
        self._permissions = ObservedObject(wrappedValue: permissions ?? PermissionsManager())
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
    }

    public var body: some View {
        let filteredApps = RunningAppsStore.filterApps(runningAppsStore.installedApps(), query: appSearchQuery)
        let runningApps = filteredApps.filter(\.isRunning)
        let closedApps = filteredApps.filter { !$0.isRunning }

        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(
                "Hotkey Scope",
                font: KeylooTypography.popoverTitle,
                level: .h1
            )

            Button {
                scope = .global
                dismiss()
            } label: {
                scopeRow(icon: "globe", title: "Everywhere", subtitle: "Works in all apps", selected: scope.isGlobal)
            }
            .buttonStyle(.accessibleIcon(cornerRadius: KeylooTheme.CornerRadius.control))

            Divider()

            SectionHeading(
                "Website",
                font: KeylooTypography.footnoteMedium,
                color: .secondary,
                level: .h2
            )

            if let recent = recentBrowserHost {
                activeBrowserTabRow(recent)
            }

            HStack(spacing: metrics.compactSpacing) {
                TextField("e.g. github.com", text: $websiteHost)
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                    .onChange(of: websiteHost) { _ in
                        websiteHostError = nil
                    }
                    .onSubmit {
                        applyManualWebsiteScope()
                    }
                Button("Set") {
                    applyManualWebsiteScope()
                }
                .controlSize(.small)
                .disabled(websiteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let websiteHostError {
                Text(websiteHostError)
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.recordText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            browserSupportHint

            Divider()

            HStack {
                SectionHeading(
                    "Specific App",
                    font: KeylooTypography.footnoteMedium,
                    color: .secondary,
                    level: .h2
                )
                Spacer()
                Button("Choose App…") {
                    chooseAppFromDisk()
                }
                .controlSize(.small)
            }

            appSearchField

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredApps.isEmpty {
                        Text("No matching apps")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 8)
                    } else {
                        if !runningApps.isEmpty {
                            if !closedApps.isEmpty {
                                appGroupHeader("Running")
                            }
                            ForEach(runningApps, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }
                        if !closedApps.isEmpty {
                            appGroupHeader("Installed")
                                .padding(.top, runningApps.isEmpty ? 0 : 6)
                            ForEach(closedApps, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }
                    }
                }
            }
            .frame(
                minHeight: KeylooLayoutBounds.scopePopoverListMinHeight,
                maxHeight: KeylooLayoutBounds.scopePopoverListMaxHeight
            )
        }
        .padding(12)
        .frame(
            minWidth: KeylooLayoutBounds.scopePopoverMinWidth,
            idealWidth: KeylooLayoutBounds.scopePopoverIdealWidth,
            maxWidth: KeylooLayoutBounds.scopePopoverMaxWidth
        )
        .onAppear {
            if case .website(let host) = scope {
                websiteHost = host
            }
            websiteHostError = nil
            recentBrowserHost = browserHostCache?.mostRecentBrowserHost
            _ = runningAppsStore.installedApps()
        }
    }

    private func applyManualWebsiteScope() {
        switch ShortcutScope.validateWebsiteHost(websiteHost) {
        case .success(let normalized):
            websiteHostError = nil
            scope = .website(host: normalized)
            dismiss()
        case .failure(let error):
            websiteHostError = error.message
        }
    }

    private func activeBrowserTabRow(_ recent: RecentBrowserHost) -> some View {
        let isSelected: Bool = {
            if case .website(let current) = scope {
                return ShortcutScope.normalizeHost(current) == recent.host
            }
            return false
        }()

        return Button {
            scope = .website(host: ShortcutScope.normalizeHost(recent.host))
            dismiss()
        } label: {
            HStack(spacing: metrics.controlSpacing) {
                AppIconView(bundleID: recent.bundleID, size: metrics.appIconSmall)
                VStack(alignment: .leading, spacing: 1) {
                    Text(recent.host)
                        .font(KeylooTypography.calloutMedium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Active browser tab")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(KeylooTypography.smallIconSemibold)
                        .foregroundColor(.accentColor)
                } else {
                    Text("Use")
                        .font(KeylooTypography.captionMedium)
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous).fill(
                    isSelected ? Color.accentColor.opacity(0.12) : Color.accentColor.opacity(0.06)
                )
            )
        }
        .buttonStyle(.accessibleIcon(cornerRadius: KeylooTheme.CornerRadius.control))
        .accessibilityLabel("Use active browser tab \(recent.host)")
    }

    private var browserSupportHint: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 5) {
                if permissions.automationStatus == .denied {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(KeylooTypography.caption)
                        .foregroundColor(Color.keylooStatusWarning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            "macOS Automation permission is denied. Enable it in System Settings → "
                                + "Privacy & Security → Automation for Safari, Chrome, Arc, Brave, or Edge."
                        )
                        .font(KeylooTypography.caption)
                        .foregroundColor(KeylooTheme.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                        Button("Open Settings") {
                            permissions.openAutomationSettings()
                        }
                        .controlSize(.mini)
                    }
                } else if permissions.isAccessibilityTrusted {
                    Image(systemName: "info.circle")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                    Text(
                        "Works in Safari, Chrome, Arc, Brave, Edge, Firefox, Zen, Vivaldi, and Orion. "
                            + "macOS Automation permission is required for AppleScript tab detection."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(KeylooTypography.caption)
                        .foregroundColor(Color.keylooStatusWarning)
                    Text(
                        "Grant Accessibility and macOS Automation permissions to detect active tabs "
                            + "in Safari, Chrome, Arc, Brave, Edge, Firefox, Zen, Vivaldi, and Orion."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(KeylooTheme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var appSearchField: some View {
        HStack(spacing: metrics.compactSpacing) {
            Image(systemName: "magnifyingglass")
                .font(KeylooTypography.footnote)
                .foregroundColor(.secondary)
            TextField("Search installed apps…", text: $appSearchQuery)
                .textFieldStyle(.plain)
                .font(KeylooTypography.callout)
            if !appSearchQuery.isEmpty {
                Button {
                    appSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear app search")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .keylooInputSurface()
    }

    private func appGroupHeader(_ title: String) -> some View {
        Text(title)
            .font(KeylooTypography.captionSemibold)
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
    }

    private func appRow(_ app: RunningAppInfo) -> some View {
        let isSelected: Bool = {
            if case .app(let id, _) = scope {
                return id.caseInsensitiveCompare(app.bundleID) == .orderedSame
            }
            return false
        }()

        return Button {
            scope = .app(bundleID: app.bundleID, appName: app.name)
            dismiss()
        } label: {
            HStack(spacing: metrics.controlSpacing) {
                AppIconView(bundleID: app.bundleID, size: metrics.appIconMedium)
                Text(app.name)
                    .font(KeylooTypography.callout)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(KeylooTypography.smallIconSemibold)
                        .foregroundColor(.accentColor)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous).fill(
                    isSelected ? Color.accentColor.opacity(0.12) : Color.clear
                )
            )
        }
        .buttonStyle(.accessibleIcon(cornerRadius: KeylooTheme.CornerRadius.control))
    }

    private func chooseAppFromDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Choose"
        panel.message = "Choose an application to scope this shortcut."
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        if let info = RunningAppsStore.appInfo(fromAppBundleURL: url) {
            scope = .app(bundleID: info.bundleID, appName: info.name)
            dismiss()
        }
    }

    private func scopeRow(icon: String, title: String, subtitle: String, selected: Bool) -> some View {
        HStack(spacing: metrics.controlSpacing) {
            Image(systemName: icon)
                .font(KeylooTypography.controlIcon)
                .frame(width: metrics.appIconMedium)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(KeylooTypography.calloutMedium)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(KeylooTypography.smallIconSemibold)
                    .foregroundColor(.accentColor)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: KeylooTheme.CornerRadius.control, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}
