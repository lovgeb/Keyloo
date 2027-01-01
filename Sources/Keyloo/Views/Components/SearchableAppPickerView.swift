import AppKit
import KeylooEngine
import SwiftUI
import UniformTypeIdentifiers

/// Filtered and grouped application sections displayed by `SearchableAppPickerView`.
public struct AppPickerSections: Equatable, Sendable {
    public let running: [RunningAppInfo]
    public let installed: [RunningAppInfo]

    public init(running: [RunningAppInfo], installed: [RunningAppInfo]) {
        self.running = running
        self.installed = installed
    }

    public var isEmpty: Bool {
        running.isEmpty && installed.isEmpty
    }
}

/// Pure filtering and section-grouping helper for searchable application pickers.
public enum AppPickerCatalog {
    /// Filters `apps` by `query` (case-insensitive substring match against app name or bundle ID)
    /// and partitions results into `running` and `installed` sections preserving sort order.
    public static func sections(from apps: [RunningAppInfo], query: String) -> AppPickerSections {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [RunningAppInfo]
        if trimmed.isEmpty {
            filtered = apps
        } else {
            filtered = apps.filter { app in
                app.name.localizedCaseInsensitiveContains(trimmed)
                    || app.bundleID.localizedCaseInsensitiveContains(trimmed)
            }
        }

        var running: [RunningAppInfo] = []
        var installed: [RunningAppInfo] = []
        for app in filtered {
            if app.isRunning {
                running.append(app)
            } else {
                installed.append(app)
            }
        }
        return AppPickerSections(running: running, installed: installed)
    }
}

/// Reusable searchable macOS application picker grouped into Running and Installed sections,
/// with a "Choose Application…" file panel fallback for apps outside standard folders.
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
        let grouped = AppPickerCatalog.sections(
            from: runningAppsStore.installedApps(),
            query: searchText
        )

        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            searchField

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if grouped.isEmpty {
                        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Text(isSearching ? "No matching applications." : "No applications found.")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 8)
                    } else {
                        if !grouped.running.isEmpty {
                            sectionHeader("Running")
                            ForEach(grouped.running, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }

                        if !grouped.installed.isEmpty {
                            sectionHeader("Installed")
                                .padding(.top, grouped.running.isEmpty ? 0 : 6)
                            ForEach(grouped.installed, id: \.bundleID) { app in
                                appRow(app)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: listMinHeight, maxHeight: listMaxHeight)

            Divider()

            Button {
                chooseApplicationFromDisk()
            } label: {
                HStack(spacing: metrics.controlSpacing) {
                    Image(systemName: "folder")
                        .font(KeylooTypography.controlIcon)
                        .frame(width: metrics.appIconMedium)
                        .foregroundColor(.secondary)
                        .accessibilityHidden(true)
                    Text("Choose Application…")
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
            TextField("Search apps…", text: $searchText)
                .textFieldStyle(.plain)
                .font(KeylooTypography.callout)
                .accessibilityLabel("Search applications")
            if !searchText.isEmpty {
                AccessibleIconButton(
                    systemImage: "xmark.circle.fill",
                    label: "Clear search",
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
                        .foregroundColor(.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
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

    private func chooseApplicationFromDisk() {
        let panel = NSOpenPanel()
        panel.title = "Choose Application"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        if panel.runModal() == .OK,
            let url = panel.url,
            let appInfo = RunningAppsStore.appInfo(fromBundleURL: url)
        {
            onSelect(appInfo)
        }
    }
}
