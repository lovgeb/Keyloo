import KeylooCore
import KeylooEngine
import SwiftUI

public struct ScopePickerPopover: View {
    @Binding var scope: ShortcutScope
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var iconCache = AppIconCache.shared

    @State private var websiteHost: String = ""

    public init(scope: Binding<ShortcutScope>) {
        self._scope = scope
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hotkey Scope")
                .font(.system(size: 13, weight: .semibold))

            Button {
                scope = .global
                dismiss()
            } label: {
                scopeRow(icon: "globe", title: "Everywhere", subtitle: "Works in all apps", selected: scope.isGlobal)
            }
            .buttonStyle(.accessibleIcon(cornerRadius: 6))

            Divider()

            Text("Website (in supported browsers)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)

            HStack(spacing: 6) {
                TextField("e.g. github.com", text: $websiteHost)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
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

            Text("Specific App (running apps)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(iconCache.installedApps(), id: \.bundleID) { app in
                        let isSelected: Bool = {
                            if case .app(let id, _) = scope { return id == app.bundleID }
                            return false
                        }()
                        Button {
                            scope = .app(bundleID: app.bundleID, appName: app.name)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                AppIconView(bundleID: app.bundleID, size: 18, iconCache: iconCache)
                                Text(app.name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear))
                        }
                        .buttonStyle(.accessibleIcon(cornerRadius: 6))
                    }
                }
            }
            .frame(maxHeight: 180)
        }
        .padding(12)
        .frame(width: 260)
        .onAppear {
            if case .website(let host) = scope {
                websiteHost = host
            }
        }
    }

    private func scopeRow(icon: String, title: String, subtitle: String, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .frame(width: 18)
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(subtitle).font(.system(size: 10)).foregroundColor(.secondary)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.accentColor)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
    }
}
