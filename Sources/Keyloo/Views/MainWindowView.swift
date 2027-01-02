import AppKit
import KeylooCore
import KeylooEngine
import SwiftUI

@MainActor
public struct MainWindowView: View {
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView {
                MacroListSidebar(appState: appState)
                    .navigationSplitViewColumnWidth(min: 258, ideal: 296, max: 360)
            } detail: {
                VStack(spacing: 0) {
                    PermissionBannerContainer(permissions: appState.permissions)
                    StoreStatusBannersContainer(appState: appState, libraryStore: appState.libraryStore)
                    DetailContentContainer(
                        appState: appState,
                        selectionStore: appState.selectionStore,
                        libraryStore: appState.libraryStore
                    )
                }
            }

            ToastOverlayView(feedbackStore: appState.feedbackStore)
        }
        .background {
            ImportSheetPresenter(appState: appState, libraryStore: appState.libraryStore)
        }
    }
}

@MainActor
private struct PermissionBannerContainer: View {
    @ObservedObject var permissions: PermissionsManager

    @ViewBuilder
    private var actionButtons: some View {
        Button("Grant Access") {
            permissions.requestAccessibilityPrompt()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        Button("Open Settings") {
            permissions.openAccessibilitySettings()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    var body: some View {
        if !permissions.isAccessibilityTrusted {
            let bannerMessage = HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(KeylooTheme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility permission is needed for recording & global hotkeys")
                        .font(KeylooTypography.calloutSemibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("You can still create, edit, import, export, and run AppleScript/URL macros.")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    bannerMessage
                    Spacer()
                    HStack(spacing: 8) {
                        actionButtons
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    bannerMessage
                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                        actionButtons
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(KeylooTheme.accentSubtleFill)
            .overlay(Divider(), alignment: .bottom)
        }
    }
}

@MainActor
private struct StoreStatusBannersContainer: View {
    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore

    @ViewBuilder
    private var blockedActionButtons: some View {
        if libraryStore.storeCorruptionBackupURL != nil {
            Button("Reveal Backup") {
                appState.revealCorruptedBackupInFinder()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        Button("Retry Load") {
            appState.retryLoadMacros()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button("Resume Saving") {
            appState.acceptRecoveryAndResumeSaving()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        Button("Reset Defaults") {
            appState.resetStoreToStarterDefaults()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    @ViewBuilder
    private var saveErrorActionButtons: some View {
        Button("Retry Save") {
            appState.persistMacrosImmediately()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        Button("Dismiss") {
            libraryStore.persistenceErrorMessage = nil
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    var body: some View {
        if libraryStore.isPersistenceBlocked {
            let skippedText =
                libraryStore.storeSkippedEntryCount > 0
                ? " Skipped \(libraryStore.storeSkippedEntryCount) unreadable macro(s)."
                : ""
            let backupText =
                libraryStore.storeCorruptionBackupURL != nil
                ? " A backup copy was saved."
                : ""

            let blockedMessage = HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(KeylooTheme.statusWarning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Macro library could not be loaded cleanly — automatic saving is paused")
                        .font(KeylooTypography.calloutSemibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        "Your original macros.json file is protected from being overwritten.\(skippedText)\(backupText)"
                    )
                    .font(KeylooTypography.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    blockedMessage
                    Spacer()
                    HStack(spacing: 8) {
                        blockedActionButtons
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    blockedMessage
                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                        blockedActionButtons
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(KeylooTheme.warningSubtleFill)
            .overlay(Divider(), alignment: .bottom)
        }

        if let saveError = libraryStore.persistenceErrorMessage {
            let saveErrorMessage = HStack(alignment: .top, spacing: 12) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(KeylooTheme.recordText)
                Text(saveError)
                    .font(KeylooTypography.calloutMedium)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    saveErrorMessage
                    Spacer()
                    HStack(spacing: 8) {
                        saveErrorActionButtons
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    saveErrorMessage
                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                        saveErrorActionButtons
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(KeylooTheme.destructiveSubtleFill)
            .overlay(Divider(), alignment: .bottom)
        }
    }
}

@MainActor
private struct DetailContentContainer: View {
    let appState: AppState
    @ObservedObject var selectionStore: MacroSelectionStore
    @ObservedObject var libraryStore: MacroLibraryStore

    var body: some View {
        if let selectedID = selectionStore.selectedMacroID,
            libraryStore.macros.contains(where: { $0.id == selectedID })
        {
            MacroDetailView(appState: appState, macroID: selectedID)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "command.square.fill")
                    .font(KeylooTypography.emptyStateIcon)
                    .foregroundColor(KeylooTheme.accentFill)
                SectionHeading(
                    "Create or record a macro",
                    font: KeylooTypography.emptyStateTitle,
                    level: .h1
                )
                Text(
                    "Turn repetitive clicks, keystrokes, text snippets, menus, "
                        + "and scripts into instant global shortcuts."
                )
                .font(KeylooTypography.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                HStack(spacing: 12) {
                    Button {
                        appState.createMacro()
                    } label: {
                        Label("New Macro", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        appState.toggleQuickRecord()
                    } label: {
                        Label("Record Macro", systemImage: "record.circle")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        appState.promptImportBundle()
                    } label: {
                        Label("Import Macros", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: NSColor.windowBackgroundColor))
        }
    }
}

@MainActor
private struct ToastOverlayView: View {
    @ObservedObject var feedbackStore: FeedbackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let toast = feedbackStore.statusMessage {
                HStack(spacing: 14) {
                    Text(toast)
                        .font(KeylooTypography.calloutMedium)
                        .foregroundColor(KeylooTheme.toastText)
                        .lineLimit(2)

                    if let actionTitle = feedbackStore.statusActionTitle,
                        let action = feedbackStore.statusAction
                    {
                        Button(actionTitle) {
                            action()
                        }
                        .buttonStyle(.interactiveSubtle(cornerRadius: 5, focusRingColor: KeylooTheme.onAccentText))
                        .font(KeylooTypography.calloutSemibold)
                        .foregroundColor(KeylooTheme.toastActionText)
                        .accessibilityLabel(actionTitle)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Capsule().fill(KeylooTheme.toastBackground))
                .shadow(color: KeylooTheme.toastShadow, radius: 10, y: 4)
                .padding(.bottom, 56)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: feedbackStore.statusMessage)
    }
}

@MainActor
private struct ImportSheetPresenter: View {
    let appState: AppState
    @ObservedObject var libraryStore: MacroLibraryStore

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .sheet(
                isPresented: Binding(
                    get: { libraryStore.isPreparingImport || libraryStore.pendingImportPlan != nil },
                    set: { isPresented in
                        if !isPresented, libraryStore.isPreparingImport || libraryStore.pendingImportPlan != nil {
                            appState.cancelPendingImport()
                        }
                    }
                )
            ) {
                if let plan = libraryStore.pendingImportPlan {
                    ImportConfirmationSheet(
                        appState: appState,
                        plan: plan,
                        sourceName: libraryStore.pendingImportSourceName ?? "Macro Bundle"
                    )
                } else if libraryStore.isPreparingImport {
                    ImportPreparingSheet(
                        appState: appState,
                        sourceName: libraryStore.preparingImportSourceName ?? "Macro Bundle"
                    )
                }
            }
    }
}

@MainActor
private struct ImportPreparingSheet: View {
    let appState: AppState
    let sourceName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                VStack(alignment: .leading, spacing: 2) {
                    SectionHeading(
                        "Preparing Macro Import",
                        font: KeylooTypography.sectionHeader,
                        level: .h1
                    )
                    Text("Reading \(sourceName) and checking installed apps…")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    appState.cancelPendingImport()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(minWidth: 360, idealWidth: 400, maxWidth: 440)
    }
}

@MainActor
private struct ImportConfirmationSheet: View {
    let appState: AppState
    let plan: MacroImportPlan
    let sourceName: String

    @State private var keepSafeHotkeys: Bool
    @State private var userResolutions: [Int: MacroDuplicateResolution] = [:]

    init(appState: AppState, plan: MacroImportPlan, sourceName: String) {
        self.appState = appState
        self.plan = plan
        self.sourceName = sourceName
        self._keepSafeHotkeys = State(initialValue: !plan.hasHighRiskActions)
    }

    private var importModeBinding: Binding<MacroImportMode> {
        Binding(
            get: { plan.mode },
            set: { newMode in
                // Clear per-item overrides when switching mode so restoreBackup defaults duplicates
                // to Replace Existing.
                userResolutions.removeAll()
                let restoreURL = (newMode == .restoreBackup) ? plan.restoreURLTriggerFlags : false
                appState.updatePendingImportOptions(
                    mode: newMode,
                    duplicateResolutions: [:],
                    restoreURLTriggerFlags: restoreURL
                )
            }
        )
    }

    private var restoreURLTriggerBinding: Binding<Bool> {
        Binding(
            get: { plan.restoreURLTriggerFlags },
            set: { newValue in
                appState.updatePendingImportOptions(
                    mode: plan.mode,
                    duplicateResolutions: userResolutions,
                    restoreURLTriggerFlags: newValue
                )
            }
        )
    }

    private func resolutionBinding(for item: MacroImportItem) -> Binding<MacroDuplicateResolution> {
        Binding(
            get: { item.resolution },
            set: { newResolution in
                userResolutions[item.index] = newResolution
                appState.updatePendingImportOptions(
                    mode: plan.mode,
                    duplicateResolutions: userResolutions,
                    restoreURLTriggerFlags: plan.restoreURLTriggerFlags
                )
            }
        )
    }

    private func applyBulkDuplicateResolution(_ resolution: MacroDuplicateResolution) {
        for item in plan.items where item.duplicateMatch != nil {
            userResolutions[item.index] = resolution
        }
        appState.updatePendingImportOptions(
            mode: plan.mode,
            duplicateResolutions: userResolutions,
            restoreURLTriggerFlags: plan.restoreURLTriggerFlags
        )
    }

    private var uniformDuplicateResolution: MacroDuplicateResolution? {
        let duplicateItems = plan.items.filter { $0.duplicateMatch != nil }
        guard let first = duplicateItems.first?.resolution else { return nil }
        return duplicateItems.allSatisfy { $0.resolution == first } ? first : nil
    }

    private func pluralized(_ count: Int, singular: String, plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    private var primaryButtonTitle: String {
        let active = plan.activeImportCount
        if active == 0 {
            return "Nothing to Import"
        }
        let macroCountText = pluralized(active, singular: "Macro", plural: "Macros")
        if plan.mode == .restoreBackup && plan.replaceCount > 0 {
            return "Restore \(macroCountText)"
        }
        return "Import \(macroCountText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: plan.hasHighRiskActions ? "exclamationmark.shield.fill" : "square.and.arrow.down")
                    .font(KeylooTypography.cardIcon)
                    .foregroundColor(plan.hasHighRiskActions ? KeylooTheme.statusWarning : KeylooTheme.selectedAccent)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        SectionHeading(
                            "Review Macro Bundle Import",
                            font: KeylooTypography.sectionHeader,
                            level: .h1
                        )
                        if plan.sourceFormat == .keysmith {
                            StatusBadge("Keysmith Library", tone: .accent)
                        }
                    }
                    let totalMacros = plan.items.isEmpty ? plan.importedMacros.count : plan.items.count
                    Text("\(sourceName) — \(pluralized(totalMacros, singular: "macro", plural: "macros"))")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                }
            }

            if plan.sourceFormat == .keyloo {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Import Mode", selection: importModeBinding) {
                        ForEach(MacroImportMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(
                        plan.mode == .restoreBackup
                            ? "Updates matching macros in place so existing keyloo://run-macro/ links "
                                + "and nested macro references continue working."
                            : "Adds imported macros as new copies without overwriting your existing macros."
                    )
                    .font(KeylooTypography.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !plan.securityWarnings.isEmpty {
                        sectionCard {
                            VStack(alignment: .leading, spacing: 6) {
                                SectionHeading(
                                    "Actions to Review",
                                    font: KeylooTypography.calloutSemibold,
                                    color: KeylooTheme.warningText,
                                    level: .h2
                                )
                                ForEach(plan.securityWarnings) { warning in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(warning.macroName) · \(warningTitle(warning.kind))")
                                            .font(KeylooTypography.footnoteSemibold)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(warning.detail)
                                            .font(KeylooTypography.footnoteMonospaced)
                                            .foregroundColor(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(KeylooTheme.warningSubtleFill))
                                }
                            }
                        }
                    }

                    if !plan.unsupportedActionWarnings.isEmpty {
                        sectionCard {
                            VStack(alignment: .leading, spacing: 6) {
                                SectionHeading(
                                    "Unsupported Keysmith Actions (\(plan.unsupportedActionWarnings.count))",
                                    font: KeylooTypography.calloutSemibold,
                                    color: KeylooTheme.warningText,
                                    level: .h2
                                )
                                ForEach(plan.unsupportedActionWarnings) { warning in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(warning.macroName) · \(warning.actionType)")
                                            .font(KeylooTypography.footnoteSemibold)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(warning.detail)
                                            .font(KeylooTypography.footnote)
                                            .foregroundColor(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(KeylooTheme.warningSubtleFill))
                                }
                            }
                        }
                    }

                    if !plan.strippedHotkeys.isEmpty {
                        sectionCard {
                            VStack(alignment: .leading, spacing: 4) {
                                SectionHeading(
                                    "Disabled Unsafe or Conflicting Hotkeys",
                                    font: KeylooTypography.calloutSemibold,
                                    level: .h2
                                )
                                ForEach(plan.strippedHotkeys) { stripped in
                                    Text("• \(stripped.macroName) (\(stripped.hotkeyDisplay)): \(stripped.reason)")
                                        .font(KeylooTypography.footnote)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    sectionCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                SectionHeading(
                                    "Macros to Import",
                                    font: KeylooTypography.calloutSemibold,
                                    level: .h2
                                )
                                if plan.duplicateCount > 0 {
                                    StatusBadge(
                                        pluralized(
                                            plan.duplicateCount,
                                            singular: "duplicate",
                                            plural: "duplicates"
                                        ),
                                        tone: .warning
                                    )
                                }
                            }

                            if plan.duplicateCount > 0 {
                                HStack(spacing: 6) {
                                    Text("For all duplicates:")
                                        .font(KeylooTypography.caption)
                                        .foregroundColor(.secondary)
                                    Spacer(minLength: 4)
                                    bulkDuplicateButton("Skip All", resolution: .skip)
                                    bulkDuplicateButton("Replace All", resolution: .replaceExisting)
                                    bulkDuplicateButton("Keep Both", resolution: .keepBoth)
                                }
                                .padding(.vertical, 2)
                            }

                            if !plan.items.isEmpty {
                                ForEach(plan.items) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(item.macro.name)
                                                .font(KeylooTypography.calloutMedium)
                                                .foregroundColor(item.resolution == .skip ? .secondary : .primary)
                                                .strikethrough(item.resolution == .skip)
                                                .fixedSize(horizontal: false, vertical: true)

                                            if let match = item.duplicateMatch {
                                                StatusBadge(match.reason.displayName, tone: .warning)
                                            }

                                            Spacer()

                                            if item.resolution != .skip,
                                                let shortcut = item.macro.keyboardShortcut,
                                                keepSafeHotkeys
                                            {
                                                Text(shortcut.displayString)
                                                    .font(KeylooTypography.footnoteMonospaced)
                                                    .foregroundColor(.secondary)
                                            }
                                            Text(
                                                pluralized(item.macro.actions.count, singular: "step", plural: "steps")
                                            )
                                            .font(KeylooTypography.footnote)
                                            .foregroundColor(.secondary)
                                        }

                                        if let match = item.duplicateMatch {
                                            HStack(spacing: 8) {
                                                Text("Matches existing \"\(match.existingMacroName)\"")
                                                    .font(KeylooTypography.caption)
                                                    .foregroundColor(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                Spacer()
                                                Picker(
                                                    "Duplicate Resolution",
                                                    selection: resolutionBinding(for: item)
                                                ) {
                                                    ForEach(MacroDuplicateResolution.allCases, id: \.self) { option in
                                                        Text(option.displayName).tag(option)
                                                    }
                                                }
                                                .labelsHidden()
                                                .pickerStyle(.menu)
                                                .controlSize(.small)
                                                .frame(maxWidth: 150)
                                            }
                                        }
                                    }
                                    .padding(.vertical, 3)
                                }
                            } else {
                                ForEach(plan.importedMacros) { macro in
                                    HStack {
                                        Text(macro.name)
                                            .font(KeylooTypography.calloutMedium)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        if let shortcut = macro.keyboardShortcut, keepSafeHotkeys {
                                            Text(shortcut.displayString)
                                                .font(KeylooTypography.footnoteMonospaced)
                                                .foregroundColor(.secondary)
                                        }
                                        Text(pluralized(macro.actions.count, singular: "step", plural: "steps"))
                                            .font(KeylooTypography.footnote)
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }

                    if !plan.missingAppDisplayNames.isEmpty {
                        sectionCard {
                            Text("Apps not installed: \(plan.missingAppDisplayNames.joined(separator: ", "))")
                                .font(KeylooTypography.footnote)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(
                minHeight: KeylooLayoutBounds.importSheetListMinHeight,
                maxHeight: KeylooLayoutBounds.importSheetListMaxHeight
            )

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Keep non-conflicting hotkeys from this bundle", isOn: $keepSafeHotkeys)
                    .font(KeylooTypography.callout)

                if plan.mode == .restoreBackup && plan.sourceFormat == .keyloo && plan.restorableURLTriggerCount > 0 {
                    let urlTriggerMacros = pluralized(
                        plan.restorableURLTriggerCount,
                        singular: "macro",
                        plural: "macros"
                    )
                    Toggle(
                        "Restore saved URL trigger permissions (\(urlTriggerMacros))",
                        isOn: restoreURLTriggerBinding
                    )
                    .font(KeylooTypography.callout)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    appState.cancelPendingImport()
                }
                .keyboardShortcut(.cancelAction)

                importPrimaryButton
            }
        }
        .padding(20)
        .frame(
            minWidth: KeylooLayoutBounds.importSheetMinWidth,
            idealWidth: KeylooLayoutBounds.importSheetIdealWidth,
            maxWidth: KeylooLayoutBounds.importSheetMaxWidth
        )
    }

    private func sectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: NSColor.controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: NSColor.separatorColor), lineWidth: 0.6))
    }

    @ViewBuilder
    private var importPrimaryButton: some View {
        if plan.hasHighRiskActions {
            Button(primaryButtonTitle) {
                appState.confirmPendingImport(keepSafeHotkeys: keepSafeHotkeys)
            }
            .buttonStyle(.borderedProminent)
            .disabled(plan.activeImportCount == 0)
        } else {
            Button(primaryButtonTitle) {
                appState.confirmPendingImport(keepSafeHotkeys: keepSafeHotkeys)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(plan.activeImportCount == 0)
        }
    }

    @ViewBuilder
    private func bulkDuplicateButton(_ title: String, resolution: MacroDuplicateResolution) -> some View {
        if uniformDuplicateResolution == resolution {
            Button(title) {
                applyBulkDuplicateResolution(resolution)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button(title) {
                applyBulkDuplicateResolution(resolution)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func warningTitle(_ kind: MacroImportSecurityWarning.Kind) -> String {
        switch kind {
        case .appleScript: return "AppleScript"
        case .appleShortcut: return "Apple Shortcut"
        case .openURL: return "Open URL"
        case .invalidURL: return "Blocked Invalid URL"
        case .unverifiedBrowser: return "Stripped Unverified Browser"
        }
    }
}
