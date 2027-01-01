import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct ScopePickerPopover: View {
    @Binding var scope: ShortcutScope
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var permissions: PermissionsManager
    private let browserHostCache: ActiveBrowserHostCache?
    private let runningAppsStore: RunningAppsStore

    @State private var websiteHost: String = ""
    @State private var websiteErrorMessage: String?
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

    private var selectedAppBundleID: String? {
        if case .app(let bundleID, _) = scope {
            return bundleID
        }
        return nil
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
            .buttonStyle(.accessibleIcon(cornerRadius: 6))

            Divider()

            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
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
                        .onSubmit {
                            submitWebsiteHost()
                        }
                        .onChange(of: websiteHost) { _ in
                            if websiteErrorMessage != nil {
                                websiteErrorMessage = nil
                            }
                        }
                    Button("Set") {
                        submitWebsiteHost()
                    }
                    .controlSize(.small)
                    .disabled(websiteHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let errorMessage = websiteErrorMessage {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(Color.keylooRecordIcon)
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        Text(errorMessage)
                            .font(KeylooTypography.footnote)
                            .foregroundColor(KeylooTheme.recordText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                browserSupportHint
            }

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
                listMinHeight: KeylooLayoutBounds.scopePopoverListMinHeight,
                listMaxHeight: 220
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
            websiteErrorMessage = nil
            if case .website(let host) = scope {
                websiteHost = host
            }
            recentBrowserHost = browserHostCache?.mostRecentBrowserHost
            _ = runningAppsStore.installedApps()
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
                RoundedRectangle(cornerRadius: 6).fill(
                    isSelected ? Color.accentColor.opacity(0.12) : Color.accentColor.opacity(0.06)
                )
            )
        }
        .buttonStyle(.accessibleIcon(cornerRadius: 6))
        .accessibilityLabel("Use active browser tab \(recent.host)")
    }

    private var browserSupportHint: some View {
        HStack(alignment: .top, spacing: 5) {
            if permissions.isAccessibilityTrusted {
                Image(systemName: "info.circle")
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                Text(
                    "Works in Safari, Chrome, Arc, Brave, Edge, Firefox, Zen, Vivaldi, Orion, "
                        + "and installed browsers via Accessibility."
                )
                .font(KeylooTypography.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.caption)
                    .foregroundColor(Color.keylooStatusWarning)
                Text(
                    "Grant Accessibility permission to detect active tabs in Safari, Chrome, Arc, "
                        + "Brave, Edge, Firefox, Zen, Vivaldi, and Orion."
                )
                .font(KeylooTypography.caption)
                .foregroundColor(KeylooTheme.warningText)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func submitWebsiteHost() {
        switch ShortcutScope.validateWebsiteHost(websiteHost) {
        case .success(let normalized):
            websiteErrorMessage = nil
            scope = .website(host: normalized)
            dismiss()
        case .failure(let error):
            websiteErrorMessage = error.message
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
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
    }
}
