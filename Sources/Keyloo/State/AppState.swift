import AppKit
import Combine
import Foundation
import KeylooCore
import KeylooEngine
import ServiceManagement
import UniformTypeIdentifiers

public struct KeylooPreferences: Codable, Equatable {
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true
    public var hideMainWindowOnClose: Bool = true
    public var enableMouseWiggleAbort: Bool = true
    public var insertWaitThresholdEnabled: Bool = false
    public var insertWaitThresholdSeconds: Double = 2.0

    public var enableURLTriggers: Bool = false
    public var confirmURLTriggers: Bool = true

    public var quickLauncherHotkey: Keystroke = Keystroke(key: .space, modifiers: [.option, .command])
    public var quickRecordHotkey: Keystroke = Keystroke(key: .r, modifiers: [.control, .option, .command])
    public var runLastRecordedHotkey: Keystroke = Keystroke(key: .l, modifiers: [.control, .option, .command])
    public var repeatLastRecordedHotkey: Keystroke = Keystroke(key: .p, modifiers: [.control, .option, .command])
    public var cyborgContinueHotkey: Keystroke = Keystroke(key: .return, modifiers: [.control, .option])

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case showMenuBarIcon
        case hideMainWindowOnClose
        case enableMouseWiggleAbort
        case insertWaitThresholdEnabled
        case insertWaitThresholdSeconds
        case enableURLTriggers
        case confirmURLTriggers
        case quickLauncherHotkey
        case quickRecordHotkey
        case runLastRecordedHotkey
        case repeatLastRecordedHotkey
        case cyborgContinueHotkey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        self.hideMainWindowOnClose = try container.decodeIfPresent(Bool.self, forKey: .hideMainWindowOnClose) ?? true
        self.enableMouseWiggleAbort = try container.decodeIfPresent(Bool.self, forKey: .enableMouseWiggleAbort) ?? true
        self.insertWaitThresholdEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .insertWaitThresholdEnabled) ?? false
        self.insertWaitThresholdSeconds =
            try container.decodeIfPresent(Double.self, forKey: .insertWaitThresholdSeconds) ?? 2.0
        self.enableURLTriggers = try container.decodeIfPresent(Bool.self, forKey: .enableURLTriggers) ?? false
        self.confirmURLTriggers = try container.decodeIfPresent(Bool.self, forKey: .confirmURLTriggers) ?? true
        self.quickLauncherHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .quickLauncherHotkey)
            ?? Keystroke(key: .space, modifiers: [.option, .command])
        self.quickRecordHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .quickRecordHotkey)
            ?? Keystroke(key: .r, modifiers: [.control, .option, .command])
        self.runLastRecordedHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .runLastRecordedHotkey)
            ?? Keystroke(key: .l, modifiers: [.control, .option, .command])
        self.repeatLastRecordedHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .repeatLastRecordedHotkey)
            ?? Keystroke(key: .p, modifiers: [.control, .option, .command])
        self.cyborgContinueHotkey =
            try container.decodeIfPresent(Keystroke.self, forKey: .cyborgContinueHotkey)
            ?? Keystroke(key: .return, modifiers: [.control, .option])
    }

    public func hasDifferentGlobalHotkeys(from other: KeylooPreferences) -> Bool {
        quickLauncherHotkey != other.quickLauncherHotkey
            || quickRecordHotkey != other.quickRecordHotkey
            || runLastRecordedHotkey != other.runLastRecordedHotkey
            || repeatLastRecordedHotkey != other.repeatLastRecordedHotkey
            || cyborgContinueHotkey != other.cyborgContinueHotkey
    }
}

@MainActor
public final class AppState {
    public let libraryStore = MacroLibraryStore()
    public let selectionStore = MacroSelectionStore()
    public let searchStore = MacroSearchStore()
    public let preferencesStore = PreferencesStore()
    public let feedbackStore = FeedbackStore()
    public let launcherStore = LauncherStore()
    public let conflictPaletteStore = ConflictPaletteStore()
    public let recordingStore = RecordingStore()
    public let hotkeyConflictCache = HotkeyConflictCache()

    public var activeRecordingTarget: RecordingTarget? {
        recordingStore.activeTarget
    }

    public var macros: [Macro] {
        get { libraryStore.macros }
        set { libraryStore.macros = newValue }
    }

    public var selectedMacroID: UUID? {
        get { selectionStore.selectedMacroID }
        set {
            if selectionStore.selectedMacroID != newValue {
                selectionStore.focusedActionID = nil
                selectionStore.clearHighlightedAction()
            }
            selectionStore.selectedMacroID = newValue
        }
    }

    public var focusedActionID: UUID? {
        get { selectionStore.focusedActionID }
        set { selectionStore.focusedActionID = newValue }
    }

    public var lastRecordedMacroID: UUID? {
        get { libraryStore.lastRecordedMacroID }
        set { libraryStore.lastRecordedMacroID = newValue }
    }

    public var preferences: KeylooPreferences {
        get { preferencesStore.preferences }
        set { preferencesStore.preferences = newValue }
    }

    public var isQuickLauncherVisible: Bool {
        get { launcherStore.isQuickLauncherVisible }
        set { launcherStore.isQuickLauncherVisible = newValue }
    }

    public var isConflictPaletteVisible: Bool {
        get { conflictPaletteStore.isVisible }
        set {
            conflictPaletteStore.isVisible = newValue
            syncMacroTriggerSuppression()
        }
    }

    public var isRepeatSheetVisible: Bool {
        get { selectionStore.isRepeatSheetVisible }
        set { selectionStore.isRepeatSheetVisible = newValue }
    }

    public var repeatTargetMacroID: UUID? {
        get { selectionStore.repeatTargetMacroID }
        set { selectionStore.repeatTargetMacroID = newValue }
    }

    public var isRecordingHotkey: Bool = false {
        didSet {
            syncMacroTriggerSuppression()
        }
    }

    private func syncMacroTriggerSuppression() {
        shortcutRecognizer.suppressMacroTriggers = isRecordingHotkey || isConflictPaletteVisible
    }

    public var availableShortcuts: [String] {
        get { libraryStore.availableShortcuts }
        set { libraryStore.availableShortcuts = newValue }
    }

    public var statusMessage: String? {
        get { feedbackStore.statusMessage }
        set { feedbackStore.statusMessage = newValue }
    }

    public var alertTitle: String? {
        get { feedbackStore.alertTitle }
        set { feedbackStore.alertTitle = newValue }
    }

    public var alertMessage: String? {
        get { feedbackStore.alertMessage }
        set { feedbackStore.alertMessage = newValue }
    }

    public var pendingImportPlan: MacroImportPlan? {
        get { libraryStore.pendingImportPlan }
        set { libraryStore.pendingImportPlan = newValue }
    }

    public var pendingImportSourceName: String? {
        get { libraryStore.pendingImportSourceName }
        set { libraryStore.pendingImportSourceName = newValue }
    }

    public var storeCorruptionBackupURL: URL? {
        get { libraryStore.storeCorruptionBackupURL }
        set { libraryStore.storeCorruptionBackupURL = newValue }
    }

    public var storeSkippedEntryCount: Int {
        get { libraryStore.storeSkippedEntryCount }
        set { libraryStore.storeSkippedEntryCount = newValue }
    }

    public var persistenceErrorMessage: String? {
        get { libraryStore.persistenceErrorMessage }
        set { libraryStore.persistenceErrorMessage = newValue }
    }

    public var isPersistenceBlocked: Bool {
        libraryStore.isPersistenceBlocked
    }

    public var activeAppWhenLauncherOpened: AppReference? {
        get { launcherStore.activeAppWhenLauncherOpened }
        set { launcherStore.activeAppWhenLauncherOpened = newValue }
    }

    public var activeWebsiteWhenLauncherOpened: String? {
        get { launcherStore.activeWebsiteWhenLauncherOpened }
        set { launcherStore.activeWebsiteWhenLauncherOpened = newValue }
    }

    public let permissions: PermissionsManager
    public let enhancedAX = EnhancedAXModeManager()
    public let browserHostCache: ActiveBrowserHostCache
    public let eventMonitor = SystemEventMonitor()
    public let shortcutRecognizer: GlobalShortcutRecognizer
    public let wiggleDetector = MouseWiggleDetector()
    public let recorder = MacroRecorder()
    public let runner: MacroRunner
    public let persistence: MacroStorePersistence
    public let persistenceWriter: DebouncedMacroPersistence
    public let undoRedo = UndoRedoManager<[Macro]>(maxHistory: 50)

    public var onShowMainWindow: (() -> Void)?
    public var onShowPreferences: (() -> Void)?
    public var onShowQuickLauncher: (() -> Void)?
    public var onHideQuickLauncher: (() -> Void)?
    public var onShowConflictPalette: (() -> Void)?
    public var onHideConflictPalette: (() -> Void)?
    public var onShowRepeatPanel: ((Macro) -> Void)?
    public var onHideRepeatPanel: (() -> Void)?
    public var onShowHUD: (() -> Void)?
    public var onHideHUD: (() -> Void)?
    public var onPresentAlert: ((String, String) -> Void)?
    public var onStatusIconStateChanged: (() -> Void)?
    public var isMainWindowKey: (() -> Bool)?

    public private(set) var activeAppWhenRepeatOpened: AppReference?

    public static let concealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let transientPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    public static let errorHUDAutoDismissSeconds: TimeInterval = 8.0

    private struct LegacyURLTriggerSecretPayload: Decodable {
        let urlTriggerSecret: String?
    }

    private struct PendingImportContext: Sendable {
        let loadedBundle: LoadedMacroBundle
        let installedBundleIDs: Set<String>
        let allowedBrowserBundleIDs: Set<String>
        let sourceName: String
    }

    private var pendingImportContext: PendingImportContext?
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var errorHUDDismissTask: Task<Void, Never>?
    private var isHoveringErrorHUD: Bool = false
    private var importTask: Task<Void, Never>?
    private var wasRecording: Bool = false
    private var wasRunning: Bool = false
    private var wasWaitingForCyborg: Bool = false
    private var lastSyncedGlobalHotkeyRevision: UInt64 = 0
    private let preferencesKey = "app.keyloo.preferences.v1"
    private let userDefaults: UserDefaults
    private let urlTriggerSecretStore: any URLTriggerSecretStore
    private let pasteboard: NSPasteboard

    public init(
        persistence: MacroStorePersistence = MacroStorePersistence(),
        persistenceDebounceInterval: TimeInterval = 0.3,
        browserHostCache: ActiveBrowserHostCache = ActiveBrowserHostCache(),
        userDefaults: UserDefaults = .standard,
        urlTriggerSecretStore: any URLTriggerSecretStore = KeychainURLTriggerSecretStore(),
        pasteboard: NSPasteboard = .general,
        runner: MacroRunner? = nil,
        permissions: PermissionsManager? = nil
    ) {
        self.permissions = permissions ?? PermissionsManager()
        self.persistence = persistence
        self.persistenceWriter = DebouncedMacroPersistence(
            persistence: persistence,
            debounceInterval: persistenceDebounceInterval
        )
        self.browserHostCache = browserHostCache
        self.shortcutRecognizer = GlobalShortcutRecognizer(browserHostCache: browserHostCache)
        self.userDefaults = userDefaults
        self.urlTriggerSecretStore = urlTriggerSecretStore
        self.pasteboard = pasteboard
        self.runner = runner ?? MacroRunner()
        loadPreferences()
        loadMacros()
        setupPersistenceCallbacks()
        setupEngine()
        refreshShortcutsList()
    }

    public var globalActionDefinitions: [(name: String, keystroke: Keystroke)] {
        preferencesStore.globalActionDefinitions
    }

    public func hotkeyConflicts(for macro: Macro) -> [HotkeyConflict] {
        hotkeyConflictCache.conflicts(
            for: macro,
            in: libraryStore.macros,
            globalActions: preferencesStore.globalActionDefinitions,
            libraryRevision: libraryStore.shortcutRevision,
            globalHotkeyRevision: preferencesStore.globalHotkeyRevision
        )
    }

    public var canUndo: Bool { undoRedo.canUndo }
    public var canRedo: Bool { undoRedo.canRedo }

    // MARK: - Engine Setup

    private func setupEngine() {
        recorder.attach(to: eventMonitor)
        recorder.insertWaitThresholdSeconds =
            preferences.insertWaitThresholdEnabled
            ? preferences.insertWaitThresholdSeconds
            : nil

        enhancedAX.start()
        browserHostCache.start()
        permissions.startMonitoring()

        eventMonitor.keyConsumer = { [weak self] keystroke, _ in
            guard let self = self else { return false }
            return self.shortcutRecognizer.handleKeystroke(keystroke)
        }

        eventMonitor.mouseMoveObserver = { [weak self] location, timestamp in
            guard let self = self,
                self.preferences.enableMouseWiggleAbort,
                self.runner.isRunning
            else { return }
            if self.wiggleDetector.recordMousePoint(location, timestamp: timestamp) {
                Task { @MainActor [weak self] in
                    self?.runner.abort()
                    self?.showToast("Macro aborted (mouse wiggle)")
                }
            }
        }

        shortcutRecognizer.onMacroTriggered = { [weak self] macro in
            Task { @MainActor [weak self] in
                guard let self = self,
                    let currentMacro = self.macros.first(where: { $0.id == macro.id })
                else {
                    return
                }
                self.runMacro(currentMacro)
            }
        }

        shortcutRecognizer.onMacroConflictTriggered = { [weak self] matchedMacros in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let currentMacros = matchedMacros.compactMap { matched in
                    self.macros.first(where: { $0.id == matched.id })
                }
                guard !currentMacros.isEmpty else { return }
                if currentMacros.count == 1 {
                    self.runMacro(currentMacros[0])
                    return
                }
                let keystroke = currentMacros.first?.keyboardShortcut ?? matchedMacros.first?.keyboardShortcut
                self.showConflictPalette(for: currentMacros, keystroke: keystroke)
            }
        }

        shortcutRecognizer.onDoubleEscapeAbort = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.runner.isRunning {
                    self.runner.abort()
                    self.showToast("Macro aborted (Esc × 2)")
                } else if self.recorder.isRecording {
                    self.stopRecording()
                } else if self.recorder.isPickingElement {
                    self.recorder.stopElementPicking()
                    self.showToast("Element picking cancelled")
                }
            }
        }

        shortcutRecognizer.onCyborgEnterPressed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.runner.resumeCyborgWait()
            }
        }

        runner.onRunLogAppended = { [weak self] macroID, log in
            guard let self = self else { return }
            if let idx = self.macros.firstIndex(where: { $0.id == macroID }) {
                self.macros[idx].appendRunLog(log)
                self.persistMacros(syncMacroHotkeys: false)
            }
        }

        // Forward dynamically discovered browsers from LaunchServices to ActiveBrowserHostCache
        AppIconCache.shared.$webBrowsers
            .sink { [weak self] browsers in
                self?.browserHostCache.updateDiscoveredBrowserBundleIDs(browsers.map(\.bundleID))
            }
            .store(in: &cancellables)
        _ = AppIconCache.shared.installedWebBrowsers()

        // React to permission changes to start event tap automatically
        permissions.$isAccessibilityTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                guard let self = self else { return }
                if trusted {
                    if !self.eventMonitor.start() {
                        self.permissions.refresh()
                    }
                    self.browserHostCache.refreshAXObserverIfNeeded()
                } else {
                    self.eventMonitor.stop()
                }
            }
            .store(in: &cancellables)

        // React to recording/running state for HUD, menu bar icon, and VoiceOver announcements
        Publishers.CombineLatest4(
            recorder.$isRecording,
            runner.$isRunning,
            runner.$isWaitingForCyborg,
            runner.$cyborgContinueOnEnter
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] isRec, isRun, isWait, continueOnEnter in
            guard let self = self else { return }
            let prevRec = self.wasRecording
            let prevRun = self.wasRunning
            let prevWait = self.wasWaitingForCyborg
            self.wasRecording = isRec
            self.wasRunning = isRun
            self.wasWaitingForCyborg = isWait

            self.eventMonitor.trackMouseMoves = isRun && self.preferences.enableMouseWiggleAbort
            self.shortcutRecognizer.isWaitingForCyborg = isWait
            self.shortcutRecognizer.isWaitingForCyborgEnter = isWait && continueOnEnter
            self.updateHUDVisibility()
            self.onStatusIconStateChanged?()

            if !prevRec && isRec {
                AccessibilityAnnouncer.shared.announce("Recording started", priority: .medium)
            } else if prevRec && !isRec {
                AccessibilityAnnouncer.shared.announce("Recording stopped", priority: .medium)
            }

            if !prevRun && isRun {
                let name = self.runner.runningMacroName.isEmpty ? "Macro" : self.runner.runningMacroName
                AccessibilityAnnouncer.shared.announce("Running \(name)", priority: .medium)
            } else if prevRun && !isRun && self.runner.lastRunWasAborted {
                AccessibilityAnnouncer.shared.announce("Macro aborted", priority: .high)
            }

            if !prevWait && isWait {
                let prompt =
                    self.runner.cyborgPrompt.isEmpty
                    ? "Paused for your input"
                    : self.runner.cyborgPrompt
                let continueShortcut = self.preferences.cyborgContinueHotkey.displayString
                let resumeInstruction =
                    continueOnEnter
                    ? "Press Return or \(continueShortcut) to continue"
                    : "Press \(continueShortcut) to continue"
                AccessibilityAnnouncer.shared.announce(
                    "\(prompt). \(resumeInstruction).",
                    priority: .high
                )
            }
        }
        .store(in: &cancellables)

        // React to execution failures for persistent error HUD, VoiceOver announcements, and auto-dismiss
        runner.$lastFailure
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] failure in
                guard let self = self else { return }
                if let failure {
                    self.updateHUDVisibility()
                    let stepLabel = failure.failedStepIndex.map { " at step \($0)" } ?? ""
                    AccessibilityAnnouncer.shared.announce(
                        "Macro \(failure.macroName) failed\(stepLabel): \(failure.message)",
                        priority: .high
                    )
                    self.scheduleErrorHUDAutoDismiss(for: failure.id)
                } else {
                    self.errorHUDDismissTask?.cancel()
                    self.errorHUDDismissTask = nil
                    self.isHoveringErrorHUD = false
                    self.updateHUDVisibility()
                }
            }
            .store(in: &cancellables)

        preferencesStore.$preferences
            .dropFirst()
            .sink { [weak self] prefs in
                guard let self = self else { return }
                if !prefs.showMenuBarIcon && prefs.hideMainWindowOnClose {
                    self.preferences.hideMainWindowOnClose = false
                    return
                }
                if prefs.enableURLTriggers {
                    _ = self.ensureURLTriggerSecret()
                }
                self.savePreferences(prefs)
                self.recorder.insertWaitThresholdSeconds =
                    prefs.insertWaitThresholdEnabled
                    ? prefs.insertWaitThresholdSeconds
                    : nil
                self.eventMonitor.trackMouseMoves = self.runner.isRunning && prefs.enableMouseWiggleAbort
                if self.preferencesStore.globalHotkeyRevision != self.lastSyncedGlobalHotkeyRevision {
                    self.syncGlobalActionHotkeys(using: prefs)
                }
                self.onStatusIconStateChanged?()
            }
            .store(in: &cancellables)

        syncHotkeys()
        if permissions.isAccessibilityTrusted {
            if !eventMonitor.start() {
                permissions.refresh()
            }
        }
    }

    public func syncHotkeys() {
        syncMacroHotkeys()
        syncGlobalActionHotkeys()
    }

    public func syncMacroHotkeys() {
        shortcutRecognizer.macros = macros
    }

    public func syncGlobalActionHotkeys(using prefs: KeylooPreferences? = nil) {
        let currentPreferences = prefs ?? preferences
        lastSyncedGlobalHotkeyRevision = preferencesStore.globalHotkeyRevision
        shortcutRecognizer.cyborgContinueHotkey = currentPreferences.cyborgContinueHotkey
        shortcutRecognizer.globalActions = [
            RegisteredGlobalAction(
                id: "quick-launcher",
                name: "Quick Launcher",
                keystroke: currentPreferences.quickLauncherHotkey
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.toggleQuickLauncher()
                }
            },
            RegisteredGlobalAction(
                id: "quick-record",
                name: "Quick Record",
                keystroke: currentPreferences.quickRecordHotkey
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.toggleQuickRecord()
                }
            },
            RegisteredGlobalAction(
                id: "run-last",
                name: "Run Last Recorded",
                keystroke: currentPreferences.runLastRecordedHotkey
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.runLastRecordedMacro()
                }
            },
            RegisteredGlobalAction(
                id: "repeat-last",
                name: "Repeat Last Recorded",
                keystroke: currentPreferences.repeatLastRecordedHotkey
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.promptRepeatLastRecordedMacro()
                }
            }
        ]
    }

    // MARK: - Persistence

    private func setupPersistenceCallbacks() {
        persistenceWriter.setOnSaveResult { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handlePersistenceResult(result)
                }
            }
        }
    }

    private func handlePersistenceResult(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            persistenceErrorMessage = nil
        case .failure(let error):
            let message = "Failed to save macros: \(error.localizedDescription)"
            persistenceErrorMessage = message
            showToast(message)
        }
    }

    private func loadMacros() {
        let result = persistence.loadWithRecovery()
        macros = result.macros
        libraryStore.incrementShortcutRevision()
        selectedMacroID = macros.first?.id
        if result.hadCorruption {
            persistenceWriter.cancelPendingSave()
            libraryStore.isPersistenceBlocked = true
            storeCorruptionBackupURL = result.quarantineBackupURL
            storeSkippedEntryCount = result.skippedEntryCount
        } else {
            clearStoreCorruptionState()
        }
    }

    public func persistMacros(syncMacroHotkeys: Bool = false) {
        if syncMacroHotkeys {
            self.syncMacroHotkeys()
        }
        onStatusIconStateChanged?()
        guard !isPersistenceBlocked else {
            return
        }
        persistenceWriter.scheduleSave(macros)
    }

    public func persistMacrosImmediately(syncMacroHotkeys: Bool = false) {
        if syncMacroHotkeys {
            self.syncMacroHotkeys()
        }
        onStatusIconStateChanged?()
        guard !isPersistenceBlocked else {
            return
        }
        persistenceWriter.saveImmediately(macros)
    }

    public func flushPendingPersistence() {
        guard !isPersistenceBlocked else {
            persistenceWriter.cancelPendingSave()
            return
        }
        persistenceWriter.flush()
    }

    public func revealCorruptedBackupInFinder() {
        let targetURL = storeCorruptionBackupURL ?? persistence.fileURL
        NSWorkspace.shared.activateFileViewerSelecting([targetURL])
    }

    public func retryLoadMacros() {
        loadMacros()
        syncMacroHotkeys()
        onStatusIconStateChanged?()
        if !isPersistenceBlocked {
            showToast("Reloaded macro library successfully")
        }
    }

    private func clearStoreCorruptionState() {
        libraryStore.isPersistenceBlocked = false
        storeCorruptionBackupURL = nil
        storeSkippedEntryCount = 0
    }

    public func acceptRecoveryAndResumeSaving() {
        clearStoreCorruptionState()
        persistMacrosImmediately(syncMacroHotkeys: false)
        showToast("Resumed saving macro library")
    }

    public func resetStoreToStarterDefaults() {
        macros = StarterMacros.defaults()
        libraryStore.incrementShortcutRevision()
        selectedMacroID = macros.first?.id
        undoRedo.clear()
        clearStoreCorruptionState()
        persistMacrosImmediately(syncMacroHotkeys: true)
        showToast("Reset macro library to starter defaults")
    }

    private func mutateMacro(id macroID: UUID, _ block: (inout Macro) -> Void) {
        guard let idx = macros.firstIndex(where: { $0.id == macroID }) else { return }
        let previousMacro = macros[idx]
        var updatedMacro = previousMacro
        block(&updatedMacro)
        guard updatedMacro != previousMacro else { return }

        let shortcutChanged = previousMacro.keyboardShortcut != updatedMacro.keyboardShortcut
        let scopeChanged = previousMacro.keyboardShortcutScope != updatedMacro.keyboardShortcutScope
        let hadOrHasShortcut = previousMacro.keyboardShortcut != nil || updatedMacro.keyboardShortcut != nil
        let shortcutBearingNameChanged = hadOrHasShortcut && previousMacro.name != updatedMacro.name
        let needsMacroHotkeySync = shortcutChanged || scopeChanged
        let needsConflictRevisionBump = shortcutChanged || scopeChanged || shortcutBearingNameChanged

        let previousList = macros
        var nextList = previousList
        nextList[idx] = updatedMacro
        undoRedo.recordUnchecked(previousState: previousList)
        macros = nextList
        if needsConflictRevisionBump {
            libraryStore.incrementShortcutRevision()
        }
        persistMacros(syncMacroHotkeys: needsMacroHotkeySync)
    }

    func mutateSingleAction(
        id actionID: UUID,
        in macroID: UUID,
        _ block: (inout MacroAction) -> Void
    ) {
        guard let macroIndex = macros.firstIndex(where: { $0.id == macroID }),
            let actionIndex = macros[macroIndex].actions.firstIndex(where: { $0.id == actionID })
        else {
            return
        }
        let previousAction = macros[macroIndex].actions[actionIndex]
        var updatedAction = previousAction
        block(&updatedAction)
        guard updatedAction != previousAction else { return }

        let previousList = macros
        var nextList = previousList
        nextList[macroIndex].actions[actionIndex] = updatedAction
        undoRedo.recordUnchecked(previousState: previousList)
        macros = nextList
        persistMacros(syncMacroHotkeys: false)
    }

    func mutateActions(
        in macroID: UUID,
        _ block: (inout [MacroAction]) -> Void
    ) {
        guard let macroIndex = macros.firstIndex(where: { $0.id == macroID }) else { return }
        let previousActions = macros[macroIndex].actions
        var updatedActions = previousActions
        block(&updatedActions)
        guard updatedActions != previousActions else { return }

        let previousList = macros
        var nextList = previousList
        nextList[macroIndex].actions = updatedActions
        undoRedo.recordUnchecked(previousState: previousList)
        macros = nextList
        persistMacros(syncMacroHotkeys: false)
    }

    public func undo() {
        guard let restored = undoRedo.undo(currentState: macros) else { return }
        macros = restored
        libraryStore.incrementShortcutRevision()
        if selectedMacroID != nil && !macros.contains(where: { $0.id == selectedMacroID }) {
            selectedMacroID = macros.first?.id
        }
        persistMacros(syncMacroHotkeys: true)
        showToast("Undid last change")
    }

    public func redo() {
        guard let restored = undoRedo.redo(currentState: macros) else { return }
        macros = restored
        libraryStore.incrementShortcutRevision()
        if selectedMacroID == nil { selectedMacroID = macros.first?.id }
        persistMacros(syncMacroHotkeys: true)
        showToast("Redid change")
    }

    private func loadPreferences() {
        guard let data = userDefaults.data(forKey: preferencesKey),
            let decoded = try? JSONDecoder().decode(KeylooPreferences.self, from: data)
        else {
            return
        }
        preferences = decoded

        if let legacy = try? JSONDecoder().decode(LegacyURLTriggerSecretPayload.self, from: data),
            let legacySecret = legacy.urlTriggerSecret
        {
            let trimmed = legacySecret.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                do {
                    let existingSecret = try urlTriggerSecretStore.loadSecret()
                    if existingSecret?.isEmpty ?? true {
                        try urlTriggerSecretStore.saveSecret(trimmed)
                    }
                    savePreferences(decoded)
                } catch {
                    showToast("Failed to migrate URL trigger secret to Keychain: \(error.localizedDescription)")
                }
            } else {
                savePreferences(decoded)
            }
        }
    }

    private func savePreferences(_ prefs: KeylooPreferences) {
        if let data = try? JSONEncoder().encode(prefs) {
            userDefaults.set(data, forKey: preferencesKey)
        }
    }

    // MARK: - Launch at Login (SMAppService)

    private var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public func refreshLoginItemStatus() {
        guard isRunningFromAppBundle else {
            preferencesStore.loginItemState = .unavailable(
                "Launch at Login requires running the packaged Keyloo.app bundle."
            )
            if preferences.launchAtLogin {
                preferences.launchAtLogin = false
            }
            return
        }

        let state: LoginItemState
        switch SMAppService.mainApp.status {
        case .enabled:
            state = .enabled
        case .requiresApproval:
            state = .requiresApproval
        case .notRegistered:
            state = .disabled
        case .notFound:
            state = .unavailable("Keyloo could not be registered as a login item.")
        @unknown default:
            state = .disabled
        }

        preferencesStore.loginItemState = state
        let syncedFlag = state.isEnabledOrPending
        if preferences.launchAtLogin != syncedFlag {
            preferences.launchAtLogin = syncedFlag
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard isRunningFromAppBundle else {
            preferencesStore.loginItemState = .unavailable(
                "Launch at Login requires running the packaged Keyloo.app bundle."
            )
            preferences.launchAtLogin = false
            showToast("Launch at Login requires running the packaged Keyloo.app bundle")
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLoginItemStatus()
            if enabled && preferencesStore.loginItemState == .requiresApproval {
                showToast("Approve Keyloo in System Settings → Login Items to enable Launch at Login")
            }
        } catch {
            preferencesStore.loginItemState = .unavailable(error.localizedDescription)
            if preferences.launchAtLogin != false {
                preferences.launchAtLogin = false
            }
            showToast("Could not update Launch at Login: \(error.localizedDescription)")
        }
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: - Macro CRUD

    @discardableResult
    public func createMacro(name: String = "New Macro", actions: [MacroAction] = []) -> Macro {
        let macro = Macro(name: name, actions: actions)
        let previous = macros
        var next = previous
        next.insert(macro, at: 0)
        undoRedo.recordUnchecked(previousState: previous)
        macros = next
        persistMacros(syncMacroHotkeys: false)
        selectedMacroID = macro.id
        return macro
    }

    public func duplicateMacro(_ macro: Macro) {
        var copy = macro
        copy.id = UUID()
        copy.name = "\(macro.name) Copy"
        copy.keyboardShortcut = nil
        copy.runLogs = []
        copy.actions = macro.actions.map { action in
            var a = action
            a.id = UUID()
            return a
        }
        let previous = macros
        var next = previous
        if let idx = next.firstIndex(where: { $0.id == macro.id }) {
            next.insert(copy, at: idx + 1)
        } else {
            next.append(copy)
        }
        undoRedo.recordUnchecked(previousState: previous)
        macros = next
        persistMacros(syncMacroHotkeys: false)
        selectedMacroID = copy.id
    }

    public func deleteMacro(_ macro: Macro) {
        let removedHadShortcut = macros.contains { $0.id == macro.id && $0.keyboardShortcut != nil }
        let previous = macros
        var next = previous
        next.removeAll { $0.id == macro.id }
        if next.count != previous.count {
            undoRedo.recordUnchecked(previousState: previous)
            macros = next
            if removedHadShortcut {
                libraryStore.incrementShortcutRevision()
            }
            persistMacros(syncMacroHotkeys: removedHadShortcut)
        }
        if selectedMacroID == macro.id {
            selectedMacroID = macros.first?.id
        }
        if runner.lastFailure?.macroID == macro.id {
            dismissRunFailure()
        }
    }

    public func moveMacros(from source: IndexSet, to destination: Int) {
        let previous = macros
        var next = previous
        next.move(fromOffsets: source, toOffset: destination)
        let orderChanged = zip(previous, next).contains { $0.id != $1.id }
        guard orderChanged else { return }

        let movedShortcutBearingMacro = source.contains { idx in
            idx < previous.count && previous[idx].keyboardShortcut != nil
        }
        undoRedo.recordUnchecked(previousState: previous)
        macros = next
        if movedShortcutBearingMacro {
            libraryStore.incrementShortcutRevision()
        }
        persistMacros(syncMacroHotkeys: movedShortcutBearingMacro)
    }

    public func canMoveMacro(id macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            searchStore.searchQuery.isEmpty,
            let currentIndex = macros.firstIndex(where: { $0.id == macroID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        return targetIndex >= 0 && targetIndex < macros.count
    }

    @discardableResult
    public func moveMacro(id macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let currentIndex = macros.firstIndex(where: { $0.id == macroID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        guard targetIndex >= 0 && targetIndex < macros.count else {
            return false
        }
        let destination = offset > 0 ? targetIndex + 1 : targetIndex
        moveMacros(from: IndexSet(integer: currentIndex), to: destination)
        return true
    }

    public func updateMacro(_ macro: Macro) {
        mutateMacro(id: macro.id) { current in
            current = macro
        }
    }

    // MARK: - Action Editing

    public func addAction(_ kind: MacroActionKind, to macroID: UUID) {
        mutateActions(in: macroID) { actions in
            actions.append(MacroAction(kind: kind))
        }
    }

    public func updateAction(_ action: MacroAction, in macroID: UUID) {
        mutateSingleAction(id: action.id, in: macroID) { current in
            current = action
        }
    }

    public func deleteAction(id actionID: UUID, from macroID: UUID) {
        mutateActions(in: macroID) { actions in
            actions.removeAll { $0.id == actionID }
        }
        if focusedActionID == actionID {
            focusedActionID = nil
        }
    }

    public func moveActions(in macroID: UUID, from source: IndexSet, to destination: Int) {
        mutateActions(in: macroID) { actions in
            actions.move(fromOffsets: source, toOffset: destination)
        }
    }

    public func canMoveAction(id actionID: UUID, in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let macroIndex = macros.firstIndex(where: { $0.id == macroID }),
            let currentIndex = macros[macroIndex].actions.firstIndex(where: { $0.id == actionID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        return targetIndex >= 0 && targetIndex < macros[macroIndex].actions.count
    }

    @discardableResult
    public func moveAction(id actionID: UUID, in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let macroIndex = macros.firstIndex(where: { $0.id == macroID }),
            let currentIndex = macros[macroIndex].actions.firstIndex(where: { $0.id == actionID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        guard targetIndex >= 0 && targetIndex < macros[macroIndex].actions.count else {
            return false
        }
        let destination = offset > 0 ? targetIndex + 1 : targetIndex
        moveActions(in: macroID, from: IndexSet(integer: currentIndex), to: destination)
        return true
    }

    public func canMoveSelectedItem(offset: Int) -> Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else {
            return false
        }
        if let actionID = focusedActionID,
            let macro = macros.first(where: { $0.id == macroID }),
            macro.actions.contains(where: { $0.id == actionID })
        {
            return canMoveAction(id: actionID, in: macroID, offset: offset)
        }
        return canMoveMacro(id: macroID, offset: offset)
    }

    @discardableResult
    public func moveSelectedItem(offset: Int) -> Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else {
            return false
        }
        if let actionID = focusedActionID,
            let macro = macros.first(where: { $0.id == macroID }),
            macro.actions.contains(where: { $0.id == actionID })
        {
            let moved = moveAction(id: actionID, in: macroID, offset: offset)
            if moved {
                let direction = offset < 0 ? "up" : "down"
                AccessibilityAnnouncer.shared.announce("Moved step \(direction)", priority: .medium)
            }
            return moved
        }
        guard searchStore.searchQuery.isEmpty else {
            return false
        }
        let macroName = macros.first(where: { $0.id == macroID })?.name ?? "Macro"
        let moved = moveMacro(id: macroID, offset: offset)
        if moved {
            let direction = offset < 0 ? "up" : "down"
            AccessibilityAnnouncer.shared.announce("Moved \(macroName) \(direction)", priority: .medium)
        }
        return moved
    }

    public func convertTypedTextToPaste(actionID: UUID, in macroID: UUID) {
        mutateSingleAction(id: actionID, in: macroID) { action in
            guard let converted = action.convertedTypedTextToPaste() else { return }
            action = converted
        }
    }

    public func convertTypedTextToKeystrokes(actionID: UUID, in macroID: UUID) {
        mutateActions(in: macroID) { actions in
            guard let idx = actions.firstIndex(where: { $0.id == actionID }),
                let expanded = actions[idx].convertedTypedTextToKeystrokes()
            else {
                return
            }
            actions.remove(at: idx)
            actions.insert(contentsOf: expanded, at: idx)
        }
    }

    public func convertClickToCoordinate(actionID: UUID, in macroID: UUID) {
        mutateSingleAction(id: actionID, in: macroID) { action in
            guard let converted = action.convertedClickToCoordinate() else { return }
            action = converted
        }
    }

    public func repickClickElement(actionID: UUID, in macroID: UUID) {
        guard permissions.isAccessibilityTrusted else {
            permissions.requestAccessibilityPrompt()
            showToast("Grant Accessibility permission first")
            return
        }
        if !eventMonitor.start() {
            permissions.refresh()
        }
        showToast("Click the new target UI element (Esc × 2 to cancel)")
        recorder.startElementPicking { [weak self] newKind in
            guard let self = self, let newKind = newKind else { return }
            self.mutateSingleAction(id: actionID, in: macroID) { action in
                action.kind = newKind
            }
            self.showToast("Updated click target")
        }
    }

    // MARK: - Recording & Execution

    public func startRecording(into macroID: UUID? = nil) {
        guard !recorder.isRecording else { return }
        guard permissions.isAccessibilityTrusted else {
            permissions.requestAccessibilityPrompt()
            showAlert(
                title: "Accessibility Permission Required",
                message:
                    "Enable Keyloo in System Settings → Privacy & Security → Accessibility "
                    + "to record keyboard and mouse actions."
            )
            return
        }
        if !eventMonitor.start() {
            permissions.refresh()
        }
        recordingStore.activeTarget = macroID.map { .appendToMacro($0) } ?? .newMacro
        recorder.startRecording()
        showToast("Recording started — press Esc × 2 or click Stop when done")
    }

    public func stopRecording() {
        guard recorder.isRecording else { return }
        let target = recordingStore.activeTarget
        recordingStore.activeTarget = nil
        let result = recorder.stopRecording()

        if case .appendToMacro(let targetID) = target,
            macros.contains(where: { $0.id == targetID })
        {
            mutateMacro(id: targetID) { macro in
                macro.actions.append(contentsOf: result.actions)
                macro.startedRecordingAt = result.startedAt
                macro.stoppedRecordingAt = result.stoppedAt
            }
            selectedMacroID = targetID
            lastRecordedMacroID = targetID
            showToast("Added \(result.actions.count) recorded step(s)")
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            let name = "Recorded Macro \(formatter.string(from: Date()))"
            let macro = Macro(
                name: name,
                actions: result.actions,
                startingAppBundleID: result.actions.first?.appScope?.bundleID,
                startedRecordingAt: result.startedAt,
                stoppedRecordingAt: result.stoppedAt
            )
            if macro.actions.isEmpty {
                showToast("No actions recorded")
                return
            }
            let previous = macros
            var next = previous
            next.insert(macro, at: 0)
            undoRedo.recordUnchecked(previousState: previous)
            macros = next
            persistMacros(syncMacroHotkeys: false)
            selectedMacroID = macro.id
            lastRecordedMacroID = macro.id
            showToast("Saved \"\(macro.name)\" (\(macro.actions.count) step(s))")
            onShowMainWindow?()
        }
    }

    public func toggleQuickRecord() {
        if recorder.isRecording {
            stopRecording()
        } else {
            startRecording(into: nil)
        }
    }

    public func runMacro(_ macro: Macro, repeatCount: Int? = nil) {
        if isQuickLauncherVisible {
            hideQuickLauncher()
        }
        if isConflictPaletteVisible {
            hideConflictPalette()
        }
        wiggleDetector.reset()
        runner.launchInBackground(macro: macro, repeatCount: repeatCount, allMacros: macros)
    }

    private func resolveLastRecordedMacro() -> Macro? {
        guard let id = lastRecordedMacroID,
            let macro = macros.first(where: { $0.id == id })
        else {
            showToast("No recorded macro yet")
            return nil
        }
        return macro
    }

    public func runLastRecordedMacro() {
        guard let macro = resolveLastRecordedMacro() else { return }
        runMacro(macro)
    }

    public func promptRepeatMacro(_ macro: Macro, targetApp: AppReference? = nil) {
        if let targetApp = targetApp {
            activeAppWhenRepeatOpened = targetApp
        } else {
            let frontRef = NSWorkspace.shared.frontmostApplication.map { AXElementInspector.appReference(from: $0) }
            let resolved = QuickLauncherContext.resolve(
                frontmostApp: frontRef,
                selfBundleID: Bundle.main.bundleIdentifier,
                cachedWebsiteHost: nil
            )
            activeAppWhenRepeatOpened = resolved.activeApp
        }
        repeatTargetMacroID = macro.id
        isRepeatSheetVisible = true
        onShowRepeatPanel?(macro)
    }

    public func hideRepeatPanel(restorePreviousApp: Bool = false) {
        let previousApp = activeAppWhenRepeatOpened
        isRepeatSheetVisible = false
        repeatTargetMacroID = nil
        activeAppWhenRepeatOpened = nil
        onHideRepeatPanel?()
        if restorePreviousApp {
            reactivateApp(previousApp)
        }
    }

    public func runRepeatedMacroFromPanel(_ macro: Macro, count: Int) {
        let targetCount = max(1, min(count, 500))
        let previousApp = activeAppWhenRepeatOpened
        hideRepeatPanel(restorePreviousApp: false)
        if reactivateApp(previousApp) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                self.runMacro(macro, repeatCount: targetCount)
            }
        } else {
            runMacro(macro, repeatCount: targetCount)
        }
    }

    public func promptRepeatLastRecordedMacro() {
        guard let macro = resolveLastRecordedMacro() else { return }
        promptRepeatMacro(macro)
    }

    // MARK: - Quick Launcher

    public func toggleQuickLauncher() {
        if isQuickLauncherVisible {
            hideQuickLauncher(restorePreviousApp: true)
        } else {
            showQuickLauncher()
        }
    }

    public func showQuickLauncher() {
        let front = NSWorkspace.shared.frontmostApplication
        let frontRef = front.map { AXElementInspector.appReference(from: $0) }
        let cachedHost = front.flatMap { browserHostCache.cachedHost(for: $0.bundleIdentifier) }
        let context = QuickLauncherContext.resolve(
            frontmostApp: frontRef,
            selfBundleID: Bundle.main.bundleIdentifier,
            cachedWebsiteHost: cachedHost
        )
        activeAppWhenLauncherOpened = context.activeApp
        activeWebsiteWhenLauncherOpened = context.activeWebsiteHost

        var refreshBundleID: String?
        if let activeBundleID = context.activeApp?.bundleID,
            browserHostCache.isSupportedBrowser(bundleID: activeBundleID)
        {
            refreshBundleID = activeBundleID
        }

        isQuickLauncherVisible = true
        onShowQuickLauncher?()

        if let targetBundleID = refreshBundleID {
            let normalizedTarget = targetBundleID.lowercased()
            browserHostCache.requestRefresh(for: targetBundleID) { [weak self] refreshedHost in
                Task { @MainActor [weak self] in
                    guard let self = self,
                        self.isQuickLauncherVisible,
                        self.activeAppWhenLauncherOpened?.bundleID.lowercased() == normalizedTarget
                    else {
                        return
                    }
                    if self.activeWebsiteWhenLauncherOpened != refreshedHost {
                        self.activeWebsiteWhenLauncherOpened = refreshedHost
                    }
                }
            }
        }
    }

    public func hideQuickLauncher(restorePreviousApp: Bool = false) {
        let previousApp = activeAppWhenLauncherOpened
        isQuickLauncherVisible = false
        activeAppWhenLauncherOpened = nil
        activeWebsiteWhenLauncherOpened = nil
        onHideQuickLauncher?()
        if restorePreviousApp {
            reactivateApp(previousApp)
        }
    }

    public func runMacroFromLauncher(_ macro: Macro) {
        let previousApp = activeAppWhenLauncherOpened
        hideQuickLauncher(restorePreviousApp: false)
        if reactivateApp(previousApp) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                self.runMacro(macro)
            }
        } else {
            runMacro(macro)
        }
    }

    public func repeatMacroFromLauncher(_ macro: Macro) {
        let previousApp = activeAppWhenLauncherOpened
        hideQuickLauncher(restorePreviousApp: false)
        promptRepeatMacro(macro, targetApp: previousApp)
    }

    public func editMacroFromLauncher(_ macro: Macro) {
        hideQuickLauncher(restorePreviousApp: false)
        selectedMacroID = macro.id
        onShowMainWindow?()
    }

    @discardableResult
    public func copyRunURLFromLauncher(_ macro: Macro) -> (success: Bool, message: String) {
        guard preferences.enableURLTriggers else {
            let message = "Enable URL triggers in Settings → General first"
            AccessibilityAnnouncer.shared.announce(message, priority: .medium)
            return (false, message)
        }
        guard copyRunURL(for: macro) else {
            return (false, statusMessage ?? "Failed to copy run URL")
        }
        return (true, "Copied run URL for \"\(macro.name)\"")
    }

    // MARK: - Conflict Palette

    public func showConflictPalette(for tiedMacros: [Macro], keystroke: Keystroke? = nil) {
        guard tiedMacros.count >= 2 else {
            if let single = tiedMacros.first {
                runMacro(single)
            }
            return
        }
        if isQuickLauncherVisible {
            hideQuickLauncher(restorePreviousApp: false)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let frontRef = front.map { AXElementInspector.appReference(from: $0) }
        let context = QuickLauncherContext.resolve(
            frontmostApp: frontRef,
            selfBundleID: Bundle.main.bundleIdentifier,
            cachedWebsiteHost: nil
        )
        conflictPaletteStore.activeAppWhenOpened = context.activeApp
        conflictPaletteStore.triggeredKeystroke = keystroke ?? tiedMacros.first?.keyboardShortcut
        conflictPaletteStore.entries = ConflictPaletteAllocator.assignTriggerKeys(to: tiedMacros)
        isConflictPaletteVisible = true
        onShowConflictPalette?()
    }

    public func hideConflictPalette(restorePreviousApp: Bool = false) {
        let previousApp = conflictPaletteStore.activeAppWhenOpened
        isConflictPaletteVisible = false
        conflictPaletteStore.entries = []
        conflictPaletteStore.triggeredKeystroke = nil
        conflictPaletteStore.activeAppWhenOpened = nil
        onHideConflictPalette?()
        if restorePreviousApp {
            reactivateApp(previousApp)
        }
    }

    public func runMacroFromConflictPalette(_ macro: Macro) {
        let previousApp = conflictPaletteStore.activeAppWhenOpened
        hideConflictPalette(restorePreviousApp: false)
        if reactivateApp(previousApp) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                self.runMacro(macro)
            }
        } else {
            runMacro(macro)
        }
    }

    @discardableResult
    private func reactivateApp(_ appRef: AppReference?) -> Bool {
        guard let bundleID = appRef?.bundleID,
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated })
        else {
            return false
        }
        return running.activate(options: [.activateIgnoringOtherApps])
    }

    // MARK: - URL Scheme & Import/Export

    @discardableResult
    public func regenerateURLTriggerSecret() -> Bool {
        let newSecret = MacroURLParser.generateSecretToken()
        do {
            try urlTriggerSecretStore.saveSecret(newSecret)
            showToast("Regenerated URL trigger secret; existing links must be re-copied")
            return true
        } catch {
            showToast("Failed to save URL trigger secret to Keychain: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    private func ensureURLTriggerSecret() -> String? {
        do {
            if let existing = try urlTriggerSecretStore.loadSecret(),
                !existing.isEmpty
            {
                return existing
            }
            let generated = MacroURLParser.generateSecretToken()
            try urlTriggerSecretStore.saveSecret(generated)
            return generated
        } catch {
            showToast("Failed to access URL trigger secret in Keychain: \(error.localizedDescription)")
            return nil
        }
    }

    public func handleIncomingURL(_ url: URL) {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "keyloo" || ext == "keysmith" || ext == "json" {
                importBundle(from: url)
                return
            }
        }

        guard preferences.enableURLTriggers else {
            showToast("Blocked keyloo:// URL — enable URL triggers in Settings first")
            return
        }

        guard let command = MacroURLParser.parse(url) else {
            showToast("Rejected invalid or unauthorized keyloo:// URL")
            return
        }

        let storedSecret: String?
        do {
            storedSecret = try urlTriggerSecretStore.loadSecret()
        } catch {
            showToast("Failed to read URL trigger secret from Keychain: \(error.localizedDescription)")
            return
        }

        guard let storedSecret,
            !storedSecret.isEmpty,
            MacroURLParser.constantTimeEquals(command.token, storedSecret)
        else {
            showToast("Rejected keyloo:// URL with invalid token")
            return
        }

        guard let macro = macros.first(where: { $0.id == command.macroID }) else {
            showToast("Macro not found for URL")
            return
        }

        guard macro.allowURLTrigger else {
            showToast("URL triggers are disabled for \"\(macro.name)\"")
            return
        }

        if preferences.confirmURLTriggers {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Run \"\(macro.name)\" from external URL?"
            let previewSteps = macro.actions.prefix(4).map { "• \($0.summary)" }.joined(separator: "\n")
            let extraCount = max(0, macro.actions.count - 4)
            let suffix = extraCount > 0 ? "\n…and \(extraCount) more step(s)" : ""
            alert.informativeText =
                "Repeat count: \(command.repeatCount)\nSteps (\(macro.actions.count)):\n\(previewSteps)\(suffix)"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Run Macro")
            let response = alert.runModal()
            guard response == .alertSecondButtonReturn else {
                showToast("Cancelled URL trigger for \"\(macro.name)\"")
                return
            }
        }

        runMacro(macro, repeatCount: command.repeatCount)
    }

    @discardableResult
    public func copyRunURL(for macro: Macro) -> Bool {
        guard preferences.enableURLTriggers else {
            showToast("Enable URL triggers in Settings → General before copying a run URL")
            return false
        }
        guard let secret = ensureURLTriggerSecret() else {
            return false
        }
        if !macro.allowURLTrigger {
            mutateMacro(id: macro.id) { current in
                current.allowURLTrigger = true
            }
        }
        let url = MacroURLParser.makeRunURL(for: macro, token: secret)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .string)
        item.setData(Data(), forType: Self.concealedPasteboardType)
        item.setData(Data(), forType: Self.transientPasteboardType)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            showToast("Failed to copy run URL to clipboard")
            return false
        }
        showToast("Copied authorized run URL for \"\(macro.name)\"")
        return true
    }

    public func exportMacros(_ list: [Macro], suggestedName: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(suggestedName).keyloo"
        if let utType = UTType(filenameExtension: "keyloo") {
            panel.allowedContentTypes = [utType]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        flushPendingPersistence()
        do {
            try persistence.exportBundle(MacroExportBundle(macros: list), to: url)
            showToast("Exported \(list.count) macro(s)")
        } catch {
            showAlert(title: "Export Failed", message: error.localizedDescription)
        }
    }

    public func promptImportBundle() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var allowedTypes: [UTType] = []
        if let keylooType = UTType(filenameExtension: "keyloo") {
            allowedTypes.append(keylooType)
        }
        if let keysmithType = UTType(filenameExtension: "keysmith") {
            allowedTypes.append(keysmithType)
        }
        allowedTypes.append(.json)
        panel.allowedContentTypes = allowedTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importBundle(from: url)
    }

    public func importBundle(from url: URL) {
        importTask?.cancel()
        let persistence = self.persistence
        let existingMacros = self.macros
        let globalActions = self.globalActionDefinitions
        let sourceName = url.lastPathComponent

        importTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                () -> Result<(MacroImportPlan, PendingImportContext), Error>? in
                do {
                    let loaded = try persistence.loadImportBundle(from: url)
                    guard !Task.isCancelled else { return nil }

                    let runningIDs = Set(
                        NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                    )
                    var referencedIDs = Set<String>()
                    for macro in loaded.bundle.macros {
                        referencedIDs.formUnion(macro.referencedAppBundleIDs)
                    }

                    var installedIDs = runningIDs
                    for bundleID in referencedIDs.subtracting(runningIDs) {
                        guard !Task.isCancelled else { return nil }
                        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
                            installedIDs.insert(bundleID)
                        }
                    }
                    guard !Task.isCancelled else { return nil }

                    let allowedBrowsers = LiveMacroActionExecutor.registeredWebBrowserBundleIDs()
                    guard !Task.isCancelled else { return nil }

                    let plan = MacroImporter.prepareImport(
                        bundle: loaded.bundle,
                        existingMacros: existingMacros,
                        installedBundleIDs: installedIDs,
                        globalActions: globalActions,
                        allowedBrowserBundleIDs: allowedBrowsers,
                        mode: .importAsCopies,
                        sourceFormat: loaded.sourceFormat,
                        duplicateResolutions: [:],
                        restoreURLTriggerFlags: false,
                        unsupportedActionWarnings: loaded.unsupportedActionWarnings
                    )
                    guard !Task.isCancelled else { return nil }
                    let context = PendingImportContext(
                        loadedBundle: loaded,
                        installedBundleIDs: installedIDs,
                        allowedBrowserBundleIDs: allowedBrowsers,
                        sourceName: sourceName
                    )
                    return .success((plan, context))
                } catch {
                    guard !Task.isCancelled else { return nil }
                    return .failure(error)
                }
            }

            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self, !Task.isCancelled, let outcome else { return }
            switch outcome {
            case .success(let (plan, context)):
                self.pendingImportContext = context
                self.pendingImportPlan = plan
                self.pendingImportSourceName = sourceName
                self.onShowMainWindow?()
            case .failure(let error):
                self.showAlert(title: "Import Failed", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Alerts, Toasts & HUD

    public func updateHUDVisibility() {
        let shouldShow = BackgroundModePolicy.shouldShowFloatingHUD(
            isRecording: recorder.isRecording,
            isRunning: runner.isRunning,
            isWaitingForCyborg: runner.isWaitingForCyborg,
            hasFailure: runner.lastFailure != nil,
            hasStatusMessage: feedbackStore.statusMessage != nil,
            isMainWindowKey: isMainWindowKey?() ?? false
        )
        if shouldShow {
            onShowHUD?()
        } else {
            onHideHUD?()
        }
    }

    public func showToast(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        toastTask?.cancel()
        statusMessage = message
        updateHUDVisibility()
        AccessibilityAnnouncer.shared.announce(message, priority: priority)
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self.statusMessage = nil
                self.updateHUDVisibility()
            }
        }
    }

    public func showAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        AccessibilityAnnouncer.shared.announce("\(title). \(message)", priority: .high)
        onPresentAlert?(title, message)
    }
}

@MainActor
extension AppState {
    public func dismissRunFailure() {
        errorHUDDismissTask?.cancel()
        errorHUDDismissTask = nil
        isHoveringErrorHUD = false
        runner.clearLastFailure()
        updateHUDVisibility()
    }

    public func setErrorHUDHovering(_ hovering: Bool) {
        isHoveringErrorHUD = hovering
        if hovering {
            errorHUDDismissTask?.cancel()
            errorHUDDismissTask = nil
        } else if let failureID = runner.lastFailure?.id {
            scheduleErrorHUDAutoDismiss(for: failureID)
        }
    }

    private func scheduleErrorHUDAutoDismiss(for failureID: UUID) {
        errorHUDDismissTask?.cancel()
        guard runner.lastFailure?.id == failureID, !isHoveringErrorHUD else { return }
        let delayNanoseconds = UInt64(Self.errorHUDAutoDismissSeconds * 1_000_000_000)
        errorHUDDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self,
                !Task.isCancelled,
                !self.isHoveringErrorHUD,
                self.runner.lastFailure?.id == failureID
            else {
                return
            }
            self.dismissRunFailure()
        }
    }

    public func canRepickFailedAction(for failure: MacroRunFailure) -> Bool {
        guard failure.errorKind == .elementNotFound,
            let actionID = failure.failedActionID,
            let macro = macros.first(where: { $0.id == failure.macroID }),
            let action = macro.actions.first(where: { $0.id == actionID })
        else {
            return false
        }
        if case .systemClick = action.kind {
            return true
        }
        return false
    }

    public func inspectFailure(_ failure: MacroRunFailure) {
        selectedMacroID = failure.macroID
        if let actionID = failure.failedActionID {
            selectionStore.highlightAction(actionID)
        }
        onShowMainWindow?()
    }

    public func highlightAction(id actionID: UUID, in macroID: UUID) {
        if selectedMacroID != macroID {
            selectedMacroID = macroID
        }
        selectionStore.highlightAction(actionID)
    }

    public func retryFailedMacro(_ failure: MacroRunFailure) {
        guard let macro = macros.first(where: { $0.id == failure.macroID }) else {
            dismissRunFailure()
            showToast("That macro no longer exists")
            return
        }
        errorHUDDismissTask?.cancel()
        errorHUDDismissTask = nil
        runMacro(macro)
    }

    public func repickFailedElement(_ failure: MacroRunFailure) {
        guard let actionID = failure.failedActionID,
            canRepickFailedAction(for: failure)
        else {
            inspectFailure(failure)
            return
        }
        dismissRunFailure()
        selectedMacroID = failure.macroID
        selectionStore.highlightAction(actionID)
        repickClickElement(actionID: actionID, in: failure.macroID)
    }
}

@MainActor
extension AppState {
    public func updatePendingImportOptions(
        mode: MacroImportMode,
        duplicateResolutions: [Int: MacroDuplicateResolution],
        restoreURLTriggerFlags: Bool
    ) {
        guard let context = pendingImportContext else { return }
        let effectiveMode: MacroImportMode = (context.loadedBundle.sourceFormat == .keyloo) ? mode : .importAsCopies
        let effectiveRestoreURL =
            (effectiveMode == .restoreBackup && context.loadedBundle.sourceFormat == .keyloo)
            ? restoreURLTriggerFlags
            : false
        let updatedPlan = MacroImporter.prepareImport(
            bundle: context.loadedBundle.bundle,
            existingMacros: macros,
            installedBundleIDs: context.installedBundleIDs,
            globalActions: globalActionDefinitions,
            allowedBrowserBundleIDs: context.allowedBrowserBundleIDs,
            mode: effectiveMode,
            sourceFormat: context.loadedBundle.sourceFormat,
            duplicateResolutions: duplicateResolutions,
            restoreURLTriggerFlags: effectiveRestoreURL,
            unsupportedActionWarnings: context.loadedBundle.unsupportedActionWarnings
        )
        pendingImportPlan = updatedPlan
    }

    public func confirmPendingImport(keepSafeHotkeys: Bool = true) {
        guard let plan = pendingImportPlan else { return }
        pendingImportPlan = nil
        pendingImportSourceName = nil
        pendingImportContext = nil

        let previous = macros
        let next = MacroImporter.applyImportPlan(plan, to: previous, keepSafeHotkeys: keepSafeHotkeys)
        let activeCount = plan.activeImportCount
        let replacedCount = plan.replaceCount
        let skippedCount = plan.skipCount

        if next != previous {
            let shortcutsChanged =
                plan.importedMacros.contains { $0.keyboardShortcut != nil }
                || replacedCount > 0
            undoRedo.recordUnchecked(previousState: previous)
            macros = next
            if shortcutsChanged {
                libraryStore.incrementShortcutRevision()
            }
            persistMacros(syncMacroHotkeys: shortcutsChanged)
        }

        if let firstActiveID = plan.items.first(where: { $0.resolution != .skip })?.macro.id
            ?? plan.importedMacros.first?.id
        {
            selectedMacroID = firstActiveID
        }

        if activeCount == 0 {
            showToast("Skipped all \(skippedCount) macro(s)")
        } else if replacedCount > 0 || skippedCount > 0 {
            let addedCount = max(0, activeCount - replacedCount)
            var parts: [String] = []
            if addedCount > 0 { parts.append("imported \(addedCount)") }
            if replacedCount > 0 { parts.append("replaced \(replacedCount)") }
            if skippedCount > 0 { parts.append("skipped \(skippedCount)") }
            let summary = parts.joined(separator: ", ")
            showToast(summary.prefix(1).uppercased() + summary.dropFirst())
        } else {
            showToast("Imported \(activeCount) macro(s)")
        }
    }

    public func cancelPendingImport() {
        importTask?.cancel()
        pendingImportPlan = nil
        pendingImportSourceName = nil
        pendingImportContext = nil
        showToast("Import cancelled")
    }
}
