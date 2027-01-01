import KeylooCore
import KeylooEngine
import SwiftUI

public struct ScopePickerPopover: View {
    @Binding var scope: ShortcutScope
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var runningAppsStore = RunningAppsStore.shared

    @State private var websiteHost: String = ""
    private var metrics = KeylooScaledMetrics()

    public init(scope: Binding<ShortcutScope>) {
        self._scope = scope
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

            SectionHeading(
                "Website (in supported browsers)",
                font: KeylooTypography.footnoteMedium,
                color: .secondary,
                level: .h2
            )

            HStack(spacing: metrics.compactSpacing) {
                TextField("e.g. github.com", text: $websiteHost)
                    .textFieldStyle(.roundedBorder)
                    .font(KeylooTypography.callout)
                Button("Set") {
                    let normalized = ShortcutScope.normalizeHost(websiteHost)
                    if !normalized.isEmpty {
                        scope = .website(host: normalized)
                        dismiss()
                    }
                }
                .controlSize(.small)
                .disabled(websiteHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Divider()

            SectionHeading(
                "Specific App (running apps)",
                font: KeylooTypography.footnoteMedium,
                color: .secondary,
                level: .h2
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(runningAppsStore.installedApps(), id: \.bundleID) { app in
                        let isSelected: Bool = {
                            if case .app(let id, _) = scope { return id == app.bundleID }
                            return false
                        }()
                        Button {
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
                                RoundedRectangle(cornerRadius: 6).fill(
                                    isSelected ? Color.accentColor.opacity(0.12) : Color.clear))
                        }
                        .buttonStyle(.accessibleIcon(cornerRadius: 6))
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
