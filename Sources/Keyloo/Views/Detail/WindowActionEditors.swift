import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
struct OptionalWindowTitleField: View {
    let placeholder: String
    let accessibilityLabel: String
    let windowTitle: String?
    let onChange: @MainActor (String?) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        placeholder: String,
        accessibilityLabel: String,
        windowTitle: String?,
        onChange: @escaping @MainActor (String?) -> Void
    ) {
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.windowTitle = windowTitle
        self.onChange = onChange
    }

    var body: some View {
        LabeledFieldRow(
            "Window title:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            HStack(spacing: metrics.compactSpacing) {
                TextField(
                    placeholder,
                    text: Binding(
                        get: { windowTitle ?? "" },
                        set: { newValue in
                            onChange(MacroActionKind.normalizedOptionalWindowTitle(newValue))
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(KeylooTypography.callout)
                .accessibilityLabel(accessibilityLabel)

                if let title = windowTitle, !title.isEmpty {
                    AccessibleIconButton(
                        systemImage: "xmark.circle.fill",
                        label: "Clear window title filter",
                        help: "Clear window title filter"
                    ) {
                        onChange(nil)
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }
            }
        }
    }
}

@MainActor
struct OptionalTargetAppPickerView: View {
    private let runningAppsStore: RunningAppsStore
    let app: AppReference?
    let onSelectApp: @MainActor (AppReference?) -> Void
    @State private var showAppPicker = false
    private var metrics = KeylooScaledMetrics()

    init(
        app: AppReference?,
        runningAppsStore: RunningAppsStore? = nil,
        onSelectApp: @escaping @MainActor (AppReference?) -> Void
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
                if let app {
                    AppIconView(bundleID: app.bundleID, size: metrics.appIconSmall)
                    Text(app.name)
                        .font(KeylooTypography.calloutMedium)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Image(systemName: "macwindow")
                        .font(KeylooTypography.smallIcon)
                        .foregroundColor(.secondary)
                        .frame(width: metrics.appIconSmall, height: metrics.appIconSmall)
                        .accessibilityHidden(true)
                    Text("Frontmost App")
                        .font(KeylooTypography.calloutMedium)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(KeylooTypography.caption2Semibold)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: metrics.wideControlMaxWidth, alignment: .leading)
            .keylooInputSurface()
        }
        .buttonStyle(.interactivePill(cornerRadius: 7))
        .accessibilityLabel("Target application")
        .accessibilityValue(app?.name ?? "Frontmost App")
        .popover(isPresented: $showAppPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading(
                    "Target Application",
                    font: KeylooTypography.popoverTitle,
                    level: .h1
                )

                Button {
                    onSelectApp(nil)
                    showAppPicker = false
                } label: {
                    HStack(spacing: metrics.compactSpacing) {
                        Image(systemName: "macwindow")
                            .font(KeylooTypography.smallIcon)
                            .foregroundColor(app == nil ? KeylooTheme.accentText : .secondary)
                            .accessibilityHidden(true)
                        Text("Frontmost App (Active)")
                            .font(KeylooTypography.callout)
                            .foregroundColor(app == nil ? KeylooTheme.accentText : .primary)
                        Spacer()
                        if app == nil {
                            Image(systemName: "checkmark")
                                .font(KeylooTypography.captionSemibold)
                                .foregroundColor(KeylooTheme.accentText)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(.interactiveSubtle(cornerRadius: 6, isSelected: app == nil))

                Divider()

                SearchableAppPickerView(
                    selectedBundleID: app?.bundleID,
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

@MainActor
struct ManageWindowEditorView: View {
    let app: AppReference?
    let windowTitle: String?
    let preset: WindowLayoutPreset
    let customBounds: CodableRect?
    let onUpdate: @MainActor (MacroActionKind, String?) -> Void
    private var metrics = KeylooScaledMetrics()

    init(
        app: AppReference?,
        windowTitle: String?,
        preset: WindowLayoutPreset,
        customBounds: CodableRect?,
        onUpdate: @escaping @MainActor (MacroActionKind, String?) -> Void
    ) {
        self.app = app
        self.windowTitle = windowTitle
        self.preset = preset
        self.customBounds = customBounds
        self.onUpdate = onUpdate
    }

    private var resolvedBounds: CodableRect {
        WindowBoundsDefaults.sanitize(customBounds ?? WindowBoundsDefaults.customBounds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.compactSpacing) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.controlSpacing) {
                    presetPicker
                    OptionalTargetAppPickerView(app: app) { newApp in
                        onUpdate(
                            .manageWindow(
                                app: newApp,
                                windowTitle: windowTitle,
                                preset: preset,
                                customBounds: customBounds
                            ),
                            nil
                        )
                    }
                }
                VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                    presetPicker
                    OptionalTargetAppPickerView(app: app) { newApp in
                        onUpdate(
                            .manageWindow(
                                app: newApp,
                                windowTitle: windowTitle,
                                preset: preset,
                                customBounds: customBounds
                            ),
                            nil
                        )
                    }
                }
            }

            OptionalWindowTitleField(
                placeholder: "Front window (optional)",
                accessibilityLabel: "Target window title filter",
                windowTitle: windowTitle
            ) { newTitle in
                onUpdate(
                    .manageWindow(
                        app: app,
                        windowTitle: newTitle,
                        preset: preset,
                        customBounds: customBounds
                    ),
                    "manageWindowTitle"
                )
            }

            if preset == .customBounds {
                customBoundsRow
            }
        }
    }

    private var presetPicker: some View {
        LabeledFieldRow(
            "Layout:",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: metrics.compactSpacing
        ) {
            Picker(
                "Window layout preset",
                selection: Binding<WindowLayoutPreset>(
                    get: { preset },
                    set: { newPreset in
                        let current = MacroActionKind.manageWindow(
                            app: app,
                            windowTitle: windowTitle,
                            preset: preset,
                            customBounds: customBounds
                        )
                        onUpdate(current.updatingManageWindowPreset(newPreset), nil)
                    }
                )
            ) {
                ForEach(WindowLayoutPreset.allCases, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .labelsHidden()
            .font(KeylooTypography.callout)
            .frame(minWidth: metrics.mediumPickerWidth, maxWidth: metrics.mediumPickerWidth * 1.45)
            .accessibilityLabel("Window layout preset")
        }
    }

    private var customBoundsRow: some View {
        let bounds = resolvedBounds
        let xField = boundsNumericField(
            label: "X",
            accessibilityLabel: "Window X coordinate",
            value: Binding<Double>(
                get: { bounds.x },
                set: { newX in
                    guard newX.isFinite else { return }
                    let updated = WindowBoundsDefaults.sanitize(
                        CodableRect(x: newX, y: bounds.y, width: bounds.width, height: bounds.height)
                    )
                    onUpdate(
                        .manageWindow(
                            app: app,
                            windowTitle: windowTitle,
                            preset: preset,
                            customBounds: updated
                        ),
                        "manageWindowX"
                    )
                }
            )
        )
        let yField = boundsNumericField(
            label: "Y",
            accessibilityLabel: "Window Y coordinate",
            value: Binding<Double>(
                get: { bounds.y },
                set: { newY in
                    guard newY.isFinite else { return }
                    let updated = WindowBoundsDefaults.sanitize(
                        CodableRect(x: bounds.x, y: newY, width: bounds.width, height: bounds.height)
                    )
                    onUpdate(
                        .manageWindow(
                            app: app,
                            windowTitle: windowTitle,
                            preset: preset,
                            customBounds: updated
                        ),
                        "manageWindowY"
                    )
                }
            )
        )
        let widthField = boundsNumericField(
            label: "W",
            accessibilityLabel: "Window width",
            value: Binding<Double>(
                get: { bounds.width },
                set: { newWidth in
                    guard newWidth.isFinite, newWidth > 0 else { return }
                    let updated = WindowBoundsDefaults.sanitize(
                        CodableRect(x: bounds.x, y: bounds.y, width: newWidth, height: bounds.height)
                    )
                    onUpdate(
                        .manageWindow(
                            app: app,
                            windowTitle: windowTitle,
                            preset: preset,
                            customBounds: updated
                        ),
                        "manageWindowWidth"
                    )
                }
            )
        )
        let heightField = boundsNumericField(
            label: "H",
            accessibilityLabel: "Window height",
            value: Binding<Double>(
                get: { bounds.height },
                set: { newHeight in
                    guard newHeight.isFinite, newHeight > 0 else { return }
                    let updated = WindowBoundsDefaults.sanitize(
                        CodableRect(x: bounds.x, y: bounds.y, width: bounds.width, height: newHeight)
                    )
                    onUpdate(
                        .manageWindow(
                            app: app,
                            windowTitle: windowTitle,
                            preset: preset,
                            customBounds: updated
                        ),
                        "manageWindowHeight"
                    )
                }
            )
        )

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.controlSpacing) {
                xField
                yField
                widthField
                heightField
            }
            VStack(alignment: .leading, spacing: metrics.compactSpacing) {
                HStack(spacing: metrics.controlSpacing) {
                    xField
                    yField
                }
                HStack(spacing: metrics.controlSpacing) {
                    widthField
                    heightField
                }
            }
        }
    }

    private func boundsNumericField(
        label: String,
        accessibilityLabel: String,
        value: Binding<Double>
    ) -> some View {
        LabeledFieldRow(
            "\(label):",
            labelFont: KeylooTypography.footnote,
            labelColor: .secondary,
            spacing: 4
        ) {
            TextField(
                label,
                value: value,
                format: .number.precision(.fractionLength(0...1))
            )
            .textFieldStyle(.roundedBorder)
            .font(KeylooTypography.callout)
            .frame(
                minWidth: metrics.numericFieldWidth * 0.8,
                idealWidth: metrics.numericFieldWidth,
                maxWidth: metrics.numericFieldWidth * 1.25
            )
            .accessibilityLabel(accessibilityLabel)
        }
    }
}
