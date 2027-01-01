import AppKit
import KeylooEngine
import SwiftUI
import UniformTypeIdentifiers

/// Reusable searchable macOS application picker grouped into Running and Installed sections,
/// reusing `RunningAppsStore`'s filtering and disk bundle metadata APIs with a "Choose App…"
/// file panel fallback for apps outside standard folders.
@MainActor
public struct SearchableAppPickerView: View {
    @ObservedObject private var runningAppsStore: RunningAppsStore
    private let selectedBundleID: String?
    private let listMinHeight: CGFloat
    private let listMaxHeight: CGFloat
    private let onSelect: @MainActor (RunningAppInfo) -> Void

    @State private var searchText: String = ""
    private var metrics = KeylooScaledMetrics()

    public init(
        selectedBundleID: String? = nil,
        runningAppsStore: RunningAppsStore? = nil,
        listMinHeight: CGFloat = KeylooLayoutBounds.scopePopoverListMinHeight,
        listMaxHeight: CGFloat = KeylooLayoutBounds.scopePopoverListMaxHeight,
        onSelect: @escaping @MainActor (RunningAppInfo) -> Void
    ) {
        self.selectedBundleID = selectedBundleID
        self._runningAppsStore = ObservedObject(wrappedValue: runningAppsStore ?? .shared)
        self.listMinHeight = listMinHeight
        self.listMaxHeight = listMaxHeight
        self.onSelect = onSelect
    }

    public var body: some View {
        let filteredApps = RunningAppsStore.filterApps(runningAppsStore.installedApps(), query: searchText)
        let runningApps = filteredApps.filter(\.isRunning)
        let closedApps = filteredApps.filter { !$0.isRunning }

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            searchField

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
                                sectionHeader("Running")
                            }
                            ForEach(runningApps, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }

                        if !closedApps.isEmpty {
                            sectionHeader("Installed")
                                .padding(.top, runningApps.isEmpty ? 0 : 6)
                            ForEach(closedApps, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: listMinHeight, maxHeight: listMaxHeight)

            Divider()

            Button {
                chooseAppFromDisk()
            } label: {
                HStack(spacing: metrics.controlSpacing) {
                    Image(systemName: "folder")
                        .font(KeylooTypography.controlIcon)
                        .frame(width: metrics.appIconMedium)
                        .foregroundColor(.secondary)
                        .accessibilityHidden(true)
                    Text("Choose App…")
                        .font(KeylooTypography.callout)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.accessibleIcon(cornerRadius: 6))
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(KeylooTypography.smallIcon)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            TextField("Search installed apps…", text: $searchText)
                .textFieldStyle(.plain)
                .font(KeylooTypography.callout)
                .accessibilityLabel("Search applications")
            if !searchText.isEmpty {
                AccessibleIconButton(
                    systemImage: "xmark.circle.fill",
                    label: "Clear app search",
                    iconFont: KeylooTypography.smallIcon,
                    iconColor: .secondary
                ) {
                    searchText = ""
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .keylooInputBorder(cornerRadius: 6)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(KeylooTypography.captionSemibold)
            .foregroundColor(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .padding(.bottom, 1)
            .accessibilityAddTraits(.isHeader)
    }

    private func appRow(_ app: RunningAppInfo) -> some View {
        let isSelected = isBundleSelected(app.bundleID)
        return Button {
            onSelect(app)
        } label: {
            HStack(spacing: metrics.controlSpacing) {
                AppIconView(bundleID: app.bundleID, size: metrics.appIconMedium)
                Text(app.name)
                    .font(KeylooTypography.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(KeylooTypography.smallIconSemibold)
                        .foregroundColor(KeylooTheme.accentText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? KeylooTheme.accentSubtleFill : Color.clear)
            )
        }
        .buttonStyle(.accessibleIcon(cornerRadius: 6))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func isBundleSelected(_ bundleID: String) -> Bool {
        guard let selectedBundleID, !selectedBundleID.isEmpty else {
            return false
        }
        return selectedBundleID.caseInsensitiveCompare(bundleID) == .orderedSame
    }

    private func chooseAppFromDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Choose"
        panel.message = "Choose an application."

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        if let appInfo = RunningAppsStore.appInfo(fromAppBundleURL: url) {
            onSelect(appInfo)
        }
    }
}
