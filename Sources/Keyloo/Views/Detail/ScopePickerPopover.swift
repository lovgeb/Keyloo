import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct ScopePickerPopover: View {
    @Binding var scope: ShortcutScope
    @Environment(\.dismiss) private var dismiss
    private let runningAppsStore: RunningAppsStore
    @ObservedObject private var permissions: PermissionsManager
    private let browserHostCache: ActiveBrowserHostCache?

    @State private var websiteHost: String = ""
    @State private var websiteHostError: String?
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
        self.runningAppsStore = runningAppsStore ?? .shared
    }

    public var body: some View {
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
            .buttonStyle(.interactiveRow(isSelected: scope.isGlobal, cornerRadius: 6))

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

            SectionHeading(
                "Specific App",
                font: KeylooTypography.footnoteMedium,
                color: .secondary,
                level: .h2
            )

            SearchableAppPickerView(
                selectedBundleID: selectedAppBundleID,
                runningAppsStore: runningAppsStore,
                chooseAppPanelMessage: "Choose an application to scope this shortcut."
            ) { app in
                scope = .app(bundleID: app.bundleID, appName: app.name)
                dismiss()
            }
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
        }
    }

    private var selectedAppBundleID: String? {
        if case .app(let bundleID, _) = scope {
            return bundleID
        }
        return nil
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
                        .foregroundColor(KeylooTheme.accentText)
                        .accessibilityHidden(true)
                } else {
                    Text("Use")
                        .font(KeylooTypography.captionMedium)
                        .foregroundColor(KeylooTheme.accentText)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
        .buttonStyle(.interactiveRow(isSelected: isSelected, cornerRadius: 6, prominence: .tinted))
        .accessibilityLabel("Use active browser tab \(recent.host)")
    }

    private var browserSupportHint: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 5) {
                if permissions.automationStatus == .denied {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(KeylooTypography.caption)
                        .foregroundColor(KeylooTheme.statusWarning)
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
                        .foregroundColor(KeylooTheme.statusWarning)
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

    private func scopeRow(icon: String, title: String, subtitle: String, selected: Bool) -> some View {
        HStack(spacing: metrics.controlSpacing) {
            Image(systemName: icon)
                .font(KeylooTypography.controlIcon)
                .frame(width: metrics.appIconMedium)
                .foregroundColor(KeylooTheme.accentText)
                .accessibilityHidden(true)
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
                    .foregroundColor(KeylooTheme.accentText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }
}
