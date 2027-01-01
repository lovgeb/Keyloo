import Combine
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
            RepeatSheetPresenter(appState: appState, selectionStore: appState.selectionStore)
            ImportSheetPresenter(appState: appState, libraryStore: appState.libraryStore)
            AlertPresenter(feedbackStore: appState.feedbackStore)
        }
    }
}

@MainActor
private struct PermissionBannerContainer: View {
    @ObservedObject var permissions: PermissionsManager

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

            let bannerActions = HStack(spacing: 8) {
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    bannerMessage
                    Spacer()
                    bannerActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    bannerMessage
                    bannerActions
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

    var body: some View {
        if libraryStore.isPersistenceBlocked {
            let skippedText = libraryStore.storeSkippedEntryCount > 0
                ? " Skipped \(libraryStore.storeSkippedEntryCount) unreadable macro(s)."
                : ""
            let backupText = libraryStore.storeCorruptionBackupURL != nil
                ? " A backup copy was saved."
                : ""

            let blockedMessage = HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(KeylooTypography.bannerIcon)
                    .foregroundColor(KeylooTheme.warningText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Macro library could not be loaded cleanly — automatic saving is paused")
                        .font(KeylooTypography.calloutSemibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Your original macros.json file is protected from being overwritten.\(skippedText)\(backupText)")
                        .font(KeylooTypography.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            let blockedActions = HStack(spacing: 8) {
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    blockedMessage
                    Spacer()
                    blockedActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    blockedMessage
                    blockedActions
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

            let saveErrorActions = HStack(spacing: 8) {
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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    saveErrorMessage
                    Spacer()
                    saveErrorActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    saveErrorMessage
                    saveErrorActions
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
           libraryStore.macros.contains(where: { $0.id == selectedID }) {
            MacroDetailView(appState: appState, macroID: selectedID)
        } else {
            VStack(spacing: 16) {
                Image(systemName: "command.square.fill")
                    .font(KeylooTypography.emptyStateIcon)
                    .foregroundColor(KeylooTheme.accentFill)
                Text("Create or record a macro")
                    .font(KeylooTypography.emptyStateTitle)
                Text("Turn repetitive clicks, keystrokes, text snippets, menus, and scripts into instant global shortcuts.")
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
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(NSColor.windowBackgroundColor))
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
                Text(toast)
                    .font(KeylooTypography.calloutMedium)
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                    .padding(.bottom, 16)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: feedbackStore.statusMessage)
    }
}

@MainActor
private struct RepeatSheetPresenter: View {
    let appState: AppState
    @ObservedObject var selectionStore: MacroSelectionStore

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .sheet(isPresented: $selectionStore.isRepeatSheetVisible) {
                if let id = selectionStore.repeatTargetMacroID,
                   let macro = appState.macros.first(where: { $0.id == id }) {
                    RepeatMacroSheet(appState: appState, macro: macro)
                }
            }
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
                    get: { libraryStore.pendingImportPlan != nil },
                    set: { if !$0 { appState.cancelPendingImport() } }
                )
            ) {
                if let plan = libraryStore.pendingImportPlan {
                    ImportConfirmationSheet(
                        appState: appState,
                        plan: plan,
                        sourceName: libraryStore.pendingImportSourceName ?? "Macro Bundle"
                    )
                }
            }
    }
}

@MainActor
private struct AlertPresenter: View {
    @ObservedObject var feedbackStore: FeedbackStore

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .alert(
                feedbackStore.alertTitle ?? "Notice",
                isPresented: Binding(
                    get: { feedbackStore.alertMessage != nil },
                    set: {
                        if !$0 {
                            feedbackStore.alertMessage = nil
                            feedbackStore.alertTitle = nil
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(feedbackStore.alertMessage ?? "")
            }
    }
}

/// Bridges `PermissionsManager.$isAccessibilityTrusted` directly to SwiftUI updates.
@MainActor
public final class KeylooEnginePermissionsProxy: ObservableObject {
    @Published var isTrusted: Bool

    private var cancellable: AnyCancellable?

    init(appState: AppState) {
        self.isTrusted = appState.permissions.isAccessibilityTrusted
        self.cancellable = appState.permissions.$isAccessibilityTrusted
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self = self, self.isTrusted != value else { return }
                self.isTrusted = value
            }
    }
}

@MainActor
private struct ImportConfirmationSheet: View {
    let appState: AppState
    let plan: MacroImportPlan
    let sourceName: String

    @State private var keepSafeHotkeys: Bool

    init(appState: AppState, plan: MacroImportPlan, sourceName: String) {
        self.appState = appState
        self.plan = plan
        self.sourceName = sourceName
        self._keepSafeHotkeys = State(initialValue: !plan.hasHighRiskActions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: plan.hasHighRiskActions ? "exclamationmark.shield.fill" : "square.and.arrow.down")
                    .font(KeylooTypography.cardIcon)
                    .foregroundColor(plan.hasHighRiskActions ? KeylooTheme.warningText : KeylooTheme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Review Macro Bundle Import")
                        .font(KeylooTypography.sectionHeader)
                    Text("\(sourceName) — \(plan.importedMacros.count) macro(s)")
                        .font(KeylooTypography.caption)
                        .foregroundColor(.secondary)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !plan.securityWarnings.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Actions to Review")
                                .font(KeylooTypography.calloutSemibold)
                                .foregroundColor(KeylooTheme.warningText)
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

                    if !plan.strippedHotkeys.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Disabled Unsafe or Conflicting Hotkeys")
                                .font(KeylooTypography.calloutSemibold)
                            ForEach(plan.strippedHotkeys) { stripped in
                                Text("• \(stripped.macroName) (\(stripped.hotkeyDisplay)): \(stripped.reason)")
                                    .font(KeylooTypography.footnote)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Macros to Import")
                            .font(KeylooTypography.calloutSemibold)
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
                                Text("\(macro.actions.count) step(s)")
                                    .font(KeylooTypography.footnote)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    if !plan.missingAppBundleIDs.isEmpty {
                        Text("Apps not installed: \(plan.missingAppBundleIDs.joined(separator: ", "))")
                            .font(KeylooTypography.footnote)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(
                minHeight: KeylooLayoutBounds.importSheetListMinHeight,
                maxHeight: KeylooLayoutBounds.importSheetListMaxHeight
            )

            Toggle("Keep non-conflicting hotkeys from this bundle", isOn: $keepSafeHotkeys)
                .font(KeylooTypography.callout)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    appState.cancelPendingImport()
                }
                .keyboardShortcut(.cancelAction)

                Button("Import \(plan.importedMacros.count) Macro(s)") {
                    appState.confirmPendingImport(keepSafeHotkeys: keepSafeHotkeys)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(
            minWidth: KeylooLayoutBounds.importSheetMinWidth,
            idealWidth: KeylooLayoutBounds.importSheetIdealWidth,
            maxWidth: KeylooLayoutBounds.importSheetMaxWidth
        )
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
