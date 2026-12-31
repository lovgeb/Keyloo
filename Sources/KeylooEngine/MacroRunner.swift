import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import KeylooCore

public enum MacroRunnerError: LocalizedError, Equatable {
    case aborted
    case accessibilityPermissionMissing
    case elementNotFound(String)
    case menuItemNotFound([String])
    case dockItemNotFound(String)
    case appNotFound(String)
    case invalidURL(String)
    case invalidBrowser(String)
    case macroNotFound(UUID)
    case recursiveMacroCycle(UUID)
    case executionLimitExceeded(String)
    case scriptError(String)

    public var errorDescription: String? {
        switch self {
        case .aborted:
            return "Macro aborted."
        case .accessibilityPermissionMissing:
            return "Accessibility permission is required to simulate keyboard and mouse input."
        case .elementNotFound(let label):
            return "Could not find UI element \(label)."
        case .menuItemNotFound(let path):
            return "Could not find menu item \"\(path.joined(separator: " ▸ "))\"."
        case .dockItemNotFound(let name):
            return "Could not find Dock item \"\(name)\"."
        case .appNotFound(let name):
            return "Could not find or launch \"\(name)\"."
        case .invalidURL(let url):
            return "Invalid URL (only http:// and https:// URLs are allowed): \(url)"
        case .invalidBrowser(let bundleID):
            return "Cannot open URL in unverified browser \"\(bundleID)\"."
        case .macroNotFound(let id):
            return "Referenced macro (\(id.uuidString.prefix(8))) was not found."
        case .recursiveMacroCycle:
            return "Stopped to prevent an infinite macro recursion loop."
        case .executionLimitExceeded(let reason):
            return reason
        case .scriptError(let message):
            return message
        }
    }
}

public protocol MacroActionExecutor: Sendable {
    func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws
}

public final class LiveMacroActionExecutor: MacroActionExecutor, @unchecked Sendable {
    public init() {}

    public func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if isAborted() { throw MacroRunnerError.aborted }

        if action.shouldAutoLaunchApp, let app = action.appScope {
            try await activateOrLaunch(app: app)
        }

        if action.waitBeforeSeconds > 0 {
            try await sleepCancellable(seconds: action.waitBeforeSeconds, isAborted: isAborted)
        }

        switch action.kind {
        case .systemKeystroke(let keystroke):
            try ensureAccessibility()
            postKeystroke(keystroke)

        case .typedText(let text):
            try ensureAccessibility()
            try await typeUnicodeText(text, isAborted: isAborted)

        case .pasteText(let text, let strategy):
            try ensureAccessibility()
            try await paste(text: text, strategy: strategy)

        case .systemClick(
            let button,
            let clickCount,
            let modifiers,
            let strategy,
            let elementTarget,
            let windowRelative,
            let screenPoint,
            let originalWindowSize
        ):
            try ensureAccessibility()
            try executeClick(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: macro.shouldConvertAllClicksToCoordinate ? (windowRelative != nil ? .windowRelative : .screenRelative) : strategy,
                elementTarget: elementTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize,
                shouldResizeWindow: macro.shouldResizeWindowsBeforeActions,
                appScope: action.appScope
            )

        case .menuItemClick(let path):
            try ensureAccessibility()
            let pid = targetPID(for: action.appScope)
            guard let pid = pid else {
                throw MacroRunnerError.appNotFound(action.appScope?.name ?? "active app")
            }
            if !AXElementInspector.clickMenuItem(path: path, in: pid) {
                throw MacroRunnerError.menuItemNotFound(path)
            }

        case .menuBarItemSelect(let itemTitle, let path):
            try ensureAccessibility()
            let pid = targetPID(for: action.appScope)
                ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systemuiserver").first?.processIdentifier
                ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard let pid = pid else {
                throw MacroRunnerError.appNotFound(action.appScope?.name ?? "menu bar")
            }
            let pressed = AXElementInspector.clickMenuBarStatusItem(title: itemTitle, in: pid)
            if !pressed {
                if !path.isEmpty && AXElementInspector.clickMenuItem(path: [itemTitle] + path, in: pid) {
                    return
                }
                throw MacroRunnerError.menuItemNotFound([itemTitle] + path)
            }

        case .dockItemClick(let itemName, let targetBundleID):
            if let bundleID = targetBundleID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
            try ensureAccessibility()
            if !AXElementInspector.clickDockItem(named: itemName) {
                throw MacroRunnerError.dockItemNotFound(itemName)
            }

        case .activateApp(let app, _):
            try await activateOrLaunch(app: app)

        case .insertDate(let format):
            try ensureAccessibility()
            let formatted = format.format(Date())
            try await typeUnicodeText(formatted, isAborted: isAborted)

        case .manualWait(let seconds):
            try await sleepCancellable(seconds: seconds, isAborted: isAborted)

        case .cyborgWait:
            // Handled directly by MacroRunner state machine.
            break

        case .executeAppleScript(let script):
            do {
                _ = try await AppleScriptService.execute(script)
            } catch {
                throw MacroRunnerError.scriptError(error.localizedDescription)
            }

        case .executeAppleShortcut(let shortcutName):
            do {
                try await AppleShortcutsService.runShortcut(named: shortcutName)
            } catch {
                throw MacroRunnerError.scriptError(error.localizedDescription)
            }

        case .executeMacro:
            // Handled directly by MacroRunner with cycle detection.
            break

        case .openURL(let urlString, let browserBundleID):
            guard let url = OpenURLValidator.validatedURL(from: urlString) else {
                throw MacroRunnerError.invalidURL(urlString)
            }
            if let browserID = browserBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !browserID.isEmpty {
                let registeredBrowserURLs = Set(
                    Self.registeredWebBrowserURLs().map(\.standardizedFileURL)
                )
                guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browserID),
                      registeredBrowserURLs.contains(appURL.standardizedFileURL) else {
                    throw MacroRunnerError.invalidBrowser(browserID)
                }
                try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    public static func registeredWebBrowserURLs() -> [URL] {
        guard let probeURL = URL(string: "https://example.com") else { return [] }
        return NSWorkspace.shared.urlsForApplications(toOpen: probeURL)
    }

    public static func registeredWebBrowserBundleIDs() -> Set<String> {
        Set(registeredWebBrowserURLs().compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    private func ensureAccessibility() throws {
        guard AXIsProcessTrusted() else {
            throw MacroRunnerError.accessibilityPermissionMissing
        }
    }

    private func targetPID(for appScope: AppReference?) -> pid_t? {
        if let bundleID = appScope?.bundleID,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            return app.processIdentifier
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private func activateOrLaunch(app: AppReference) async throws {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first {
            running.activate(options: [.activateIgnoringOtherApps])
            try? await Task.sleep(nanoseconds: 120_000_000)
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else {
            throw MacroRunnerError.appNotFound(app.name)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try? await Task.sleep(nanoseconds: 250_000_000)
    }

    private func postKeystroke(_ keystroke: Keystroke) {
        let source = CGEventSource(stateID: .hidSystemState)
        let vk = keystroke.key.virtualKeyCode
        let flags = keystroke.modifiers.cgEventFlags

        if let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private func typeUnicodeText(_ text: String, isAborted: @Sendable () -> Bool) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        for ch in text {
            if isAborted() { throw MacroRunnerError.aborted }
            let utf16 = Array(String(ch).utf16)
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                up.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(nanoseconds: 8_000_000)
        }
    }

    private func paste(text: String, strategy: PasteStrategy) async throws {
        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)

        if strategy == .customText {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            try? await Task.sleep(nanoseconds: 40_000_000)
        }

        postKeystroke(Keystroke(key: .v, modifiers: [.command]))

        if strategy == .customText {
            try? await Task.sleep(nanoseconds: 160_000_000)
            pasteboard.clearContents()
            if let previousString = previousString {
                pasteboard.setString(previousString, forType: .string)
            }
        }
    }

    private func executeClick(
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags,
        strategy: ClickTargetStrategy,
        elementTarget: AXElementTarget?,
        windowRelative: RelativePoint?,
        screenPoint: CodablePoint?,
        originalWindowSize: CodableSize?,
        shouldResizeWindow: Bool,
        appScope: AppReference?
    ) throws {
        let pid = targetPID(for: appScope)

        if shouldResizeWindow, let pid = pid, let size = originalWindowSize {
            AXElementInspector.resizeFrontWindow(pid: pid, to: size.cgSize)
        }

        var resolvedPoint: CGPoint?
        switch strategy {
        case .element:
            if let target = elementTarget, let pid = pid,
               let element = AXElementInspector.findElement(matching: target, in: pid) {
                if clickCount == 1 && button == .left && modifiers.isEmpty && AXElementInspector.performPress(on: element) {
                    return
                }
                resolvedPoint = AXElementInspector.centerPoint(of: element)
            }
            if resolvedPoint == nil, let wp = windowRelative, let pid = pid,
               let frame = AXElementInspector.frontWindowFrame(pid: pid) {
                resolvedPoint = wp.resolveScreenPoint(windowFrame: frame)
            }
            if resolvedPoint == nil {
                resolvedPoint = screenPoint?.cgPoint
            }
            if resolvedPoint == nil {
                throw MacroRunnerError.elementNotFound(elementTarget?.displayLabel ?? "element")
            }

        case .windowRelative:
            if let wp = windowRelative, let pid = pid,
               let frame = AXElementInspector.frontWindowFrame(pid: pid) {
                resolvedPoint = wp.resolveScreenPoint(windowFrame: frame)
            } else {
                resolvedPoint = screenPoint?.cgPoint
            }

        case .screenRelative:
            resolvedPoint = screenPoint?.cgPoint
        }

        guard let point = resolvedPoint else {
            throw MacroRunnerError.elementNotFound("target coordinates")
        }

        let source = CGEventSource(stateID: .hidSystemState)
        let cgButton: CGMouseButton
        let downType: CGEventType
        let upType: CGEventType
        switch button {
        case .left:
            cgButton = .left; downType = .leftMouseDown; upType = .leftMouseUp
        case .right:
            cgButton = .right; downType = .rightMouseDown; upType = .rightMouseUp
        case .other:
            cgButton = .center; downType = .otherMouseDown; upType = .otherMouseUp
        }

        let count = max(1, min(clickCount, 3))
        for i in 1...count {
            if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: cgButton) {
                down.flags = modifiers.cgEventFlags
                down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: cgButton) {
                up.flags = modifiers.cgEventFlags
                up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func sleepCancellable(seconds: Double, isAborted: @Sendable () -> Bool) async throws {
        let clamped = MacroLimits.clampWaitSeconds(seconds)
        guard clamped > 0 else { return }
        let deadline = Date().addingTimeInterval(clamped)
        let slice: TimeInterval = 0.05
        while true {
            if isAborted() { throw MacroRunnerError.aborted }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }
            let step = min(slice, remaining)
            try await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
        }
    }
}

@MainActor
public final class MacroRunner: ObservableObject {
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var isWaitingForCyborg: Bool = false
    @Published public private(set) var cyborgPrompt: String = ""
    @Published public private(set) var cyborgContinueOnEnter: Bool = true
    @Published public private(set) var runningMacroID: UUID?
    @Published public private(set) var runningMacroName: String = ""
    @Published public private(set) var currentStepIndex: Int = 0
    @Published public private(set) var totalSteps: Int = 0
    @Published public private(set) var currentIteration: Int = 1
    @Published public private(set) var totalIterations: Int = 1
    @Published public private(set) var lastError: String?

    public var onRunLogAppended: ((UUID, MacroRunLog) -> Void)?

    private let executor: MacroActionExecutor
    private var abortFlag: Bool = false
    private var cyborgContinuation: CheckedContinuation<Void, Error>?
    private var activeTask: Task<Void, Never>?

    public init(executor: MacroActionExecutor = LiveMacroActionExecutor()) {
        self.executor = executor
    }

    public func run(
        macro: Macro,
        repeatCount: Int? = nil,
        allMacros: [Macro] = []
    ) async -> MacroRunLog {
        if isRunning { abort() }

        let iterations = MacroLimits.clampRepeatCount(repeatCount ?? macro.repeatCount)
        let startedAt = Date()
        let startTime = startedAt.timeIntervalSince1970

        abortFlag = false
        isRunning = true
        isPaused = false
        isWaitingForCyborg = false
        cyborgPrompt = ""
        runningMacroID = macro.id
        runningMacroName = macro.name
        currentStepIndex = 0
        totalSteps = macro.actions.count
        currentIteration = 1
        totalIterations = iterations
        lastError = nil

        var executedCount = 0
        var runError: Error?
        var wasAborted = false

        let lookup = Dictionary(allMacros.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        do {
            for iteration in 1...iterations {
                if abortFlag { throw MacroRunnerError.aborted }
                currentIteration = iteration
                try await executeSequence(
                    macro: macro,
                    lookup: lookup,
                    visited: [macro.id],
                    depth: 0,
                    isRoot: true,
                    executedCount: &executedCount
                )
            }
        } catch MacroRunnerError.aborted {
            wasAborted = true
            runError = MacroRunnerError.aborted
        } catch is CancellationError {
            wasAborted = true
            runError = MacroRunnerError.aborted
        } catch {
            runError = error
        }

        let duration = max(0, Date().timeIntervalSince1970 - startTime)
        let log = MacroRunLog(
            startedAt: startedAt,
            durationSeconds: duration,
            succeeded: runError == nil,
            aborted: wasAborted,
            errorMessage: wasAborted ? "Aborted by user" : runError?.localizedDescription,
            executedActionCount: executedCount
        )

        isRunning = false
        isPaused = false
        isWaitingForCyborg = false
        cyborgPrompt = ""
        runningMacroID = nil
        lastError = wasAborted ? nil : runError?.localizedDescription
        onRunLogAppended?(macro.id, log)
        return log
    }

    public func launchInBackground(macro: Macro, repeatCount: Int? = nil, allMacros: [Macro] = []) {
        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            _ = await self.run(macro: macro, repeatCount: repeatCount, allMacros: allMacros)
        }
    }

    public func resumeCyborgWait() {
        guard isWaitingForCyborg else { return }
        isWaitingForCyborg = false
        isPaused = false
        cyborgPrompt = ""
        let cont = cyborgContinuation
        cyborgContinuation = nil
        cont?.resume()
    }

    public func abort() {
        abortFlag = true
        activeTask?.cancel()
        if let cont = cyborgContinuation {
            cyborgContinuation = nil
            isWaitingForCyborg = false
            isPaused = false
            cyborgPrompt = ""
            cont.resume(throwing: MacroRunnerError.aborted)
        }
    }

    private func executeSequence(
        macro: Macro,
        lookup: [UUID: Macro],
        visited: Set<UUID>,
        depth: Int,
        isRoot: Bool,
        executedCount: inout Int
    ) async throws {
        for (index, action) in macro.actions.enumerated() {
            if abortFlag || Task.isCancelled { throw MacroRunnerError.aborted }
            if executedCount >= MacroLimits.maxTotalExecutedActions {
                throw MacroRunnerError.executionLimitExceeded(
                    "Stopped after reaching the maximum limit of \(MacroLimits.maxTotalExecutedActions) executed steps."
                )
            }
            if isRoot {
                currentStepIndex = index + 1
            }

            switch action.kind {
            case .cyborgWait(let prompt, let continueOnEnter):
                try await waitForCyborg(prompt: prompt, continueOnEnter: continueOnEnter)
                executedCount += 1

            case .executeMacro(let targetID):
                if visited.contains(targetID) {
                    throw MacroRunnerError.recursiveMacroCycle(targetID)
                }
                if depth + 1 > MacroLimits.maxNestingDepth {
                    throw MacroRunnerError.executionLimitExceeded(
                        "Stopped after exceeding the maximum nested macro depth of \(MacroLimits.maxNestingDepth)."
                    )
                }
                guard let nested = lookup[targetID] else {
                    throw MacroRunnerError.macroNotFound(targetID)
                }
                var nextVisited = visited
                nextVisited.insert(targetID)
                try await executeSequence(
                    macro: nested,
                    lookup: lookup,
                    visited: nextVisited,
                    depth: depth + 1,
                    isRoot: false,
                    executedCount: &executedCount
                )
                executedCount += 1

            default:
                try await executor.execute(
                    action: action,
                    in: macro,
                    isAborted: { [weak self] in
                        // Read is synchronous-safe fallback; exact cancellation is checked between steps too.
                        self?.abortFlagSnapshot() ?? true
                    }
                )
                executedCount += 1
            }
        }
    }

    private nonisolated func abortFlagSnapshot() -> Bool {
        // Safely check cancellation via Task.isCancelled; full abort flag is checked on MainActor per step.
        Task.isCancelled
    }

    private func waitForCyborg(prompt: String, continueOnEnter: Bool) async throws {
        if abortFlag { throw MacroRunnerError.aborted }
        isPaused = true
        isWaitingForCyborg = true
        cyborgPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        cyborgContinueOnEnter = continueOnEnter

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if abortFlag {
                isWaitingForCyborg = false
                isPaused = false
                cyborgPrompt = ""
                continuation.resume(throwing: MacroRunnerError.aborted)
                return
            }
            self.cyborgContinuation = continuation
        }
    }
}
