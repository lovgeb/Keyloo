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

    public var runErrorKind: MacroRunErrorKind? {
        switch self {
        case .aborted:
            return nil
        case .accessibilityPermissionMissing:
            return .accessibilityPermissionMissing
        case .elementNotFound:
            return .elementNotFound
        case .menuItemNotFound:
            return .menuItemNotFound
        case .dockItemNotFound:
            return .dockItemNotFound
        case .appNotFound:
            return .appNotFound
        case .invalidURL:
            return .invalidURL
        case .invalidBrowser:
            return .invalidBrowser
        case .macroNotFound:
            return .macroNotFound
        case .recursiveMacroCycle:
            return .recursiveMacroCycle
        case .executionLimitExceeded:
            return .executionLimitExceeded
        case .scriptError:
            return .scriptError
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

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }
}

public final class LiveMacroActionExecutor: MacroActionExecutor, @unchecked Sendable {
    struct ReadinessConfig: Sendable {
        var elementTimeout: TimeInterval = 2.0
        var menuTimeout: TimeInterval = 1.5
        var dockTimeout: TimeInterval = 1.5
        var appActivationTimeout: TimeInterval = 2.0
        var appLaunchTimeout: TimeInterval = 4.0
        var windowResizeSettleTimeout: TimeInterval = 0.6
        var windowResizeTolerance: CGFloat = 2.0
        var initialPollInterval: TimeInterval = 0.02
        var maxPollInterval: TimeInterval = 0.10
        var backoffMultiplier: Double = 1.5

        static let `default` = ReadinessConfig()
    }

    enum ElementClickResolution: Sendable, Equatable {
        case pressed
        case resolvedPoint(CGPoint)
        case notFound
        case aborted
    }

    struct AppActivationHandle: Sendable {
        let pid: pid_t?
        let isColdLaunch: Bool
    }

    struct Dependencies: Sendable {
        var isAccessibilityTrusted: @Sendable () -> Bool
        var now: @Sendable () -> TimeInterval
        var sleep: @Sendable (TimeInterval) async throws -> Void
        var targetPID: @Sendable (AppReference?) -> pid_t?
        var menuBarTargetPID: @Sendable (AppReference?) -> pid_t?
        var frontWindowFrame: @Sendable (pid_t) -> CGRect?
        var resizeFrontWindow: @Sendable (pid_t, CGSize) -> Void
        var resolveElementClick:
            @Sendable (
                AXElementTarget,
                pid_t,
                MouseButtonType,
                Int,
                ModifierFlags,
                @escaping @Sendable () -> Bool
            ) -> ElementClickResolution
        var postMouseClick: @Sendable (CGPoint, MouseButtonType, Int, ModifierFlags) -> Void
        var postKeystroke: @Sendable (Keystroke) -> Void
        var clickMenuItem: @Sendable ([String], pid_t) -> Bool
        var clickMenuBarStatusItem: @Sendable (String, pid_t) -> Bool
        var clickDockItem: @Sendable (String) -> Bool
        var activateOrLaunchApp: @Sendable (AppReference) async throws -> AppActivationHandle
        var isAppFrontmost: @Sendable (AppReference) -> Bool
        var enableEnhancedAX: @Sendable (AppReference) -> Void

        static var live: Dependencies {
            Dependencies(
                isAccessibilityTrusted: {
                    AXIsProcessTrusted()
                },
                now: {
                    ProcessInfo.processInfo.systemUptime
                },
                sleep: { seconds in
                    let nanoseconds = UInt64(max(0, seconds) * 1_000_000_000)
                    try await Task.sleep(nanoseconds: nanoseconds)
                },
                targetPID: { appScope in
                    if let bundleID = appScope?.bundleID,
                        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
                    {
                        return app.processIdentifier
                    }
                    return NSWorkspace.shared.frontmostApplication?.processIdentifier
                },
                menuBarTargetPID: { appScope in
                    if let bundleID = appScope?.bundleID,
                        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
                    {
                        return app.processIdentifier
                    }
                    return NSWorkspace.shared.frontmostApplication?.processIdentifier
                        ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systemuiserver")
                        .first?.processIdentifier
                },
                frontWindowFrame: { pid in
                    AXElementInspector.frontWindowFrame(pid: pid)
                },
                resizeFrontWindow: { pid, size in
                    AXElementInspector.resizeFrontWindow(pid: pid, to: size)
                },
                resolveElementClick: { target, pid, button, clickCount, modifiers, shouldAbort in
                    if shouldAbort() { return .aborted }
                    guard
                        let element = AXElementInspector.findElement(
                            matching: target,
                            in: pid,
                            shouldAbort: shouldAbort
                        )
                    else {
                        return shouldAbort() ? .aborted : .notFound
                    }
                    if shouldAbort() { return .aborted }
                    if clickCount == 1 && button == .left && modifiers.isEmpty
                        && AXElementInspector.performPress(on: element)
                    {
                        return .pressed
                    }
                    if shouldAbort() { return .aborted }
                    if let point = AXElementInspector.centerPoint(of: element) {
                        return .resolvedPoint(point)
                    }
                    return shouldAbort() ? .aborted : .notFound
                },
                postMouseClick: { point, button, clickCount, modifiers in
                    LiveMacroActionExecutor.postLiveMouseClick(
                        at: point,
                        button: button,
                        clickCount: clickCount,
                        modifiers: modifiers
                    )
                },
                postKeystroke: { keystroke in
                    LiveMacroActionExecutor.postLiveKeystroke(keystroke)
                },
                clickMenuItem: { path, pid in
                    AXElementInspector.clickMenuItem(path: path, in: pid)
                },
                clickMenuBarStatusItem: { title, pid in
                    AXElementInspector.clickMenuBarStatusItem(title: title, in: pid)
                },
                clickDockItem: { name in
                    AXElementInspector.clickDockItem(named: name)
                },
                activateOrLaunchApp: { app in
                    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
                    {
                        running.activate(options: [.activateIgnoringOtherApps])
                        EnhancedAXModeManager().enableIfAppropriate(for: running)
                        return AppActivationHandle(pid: running.processIdentifier, isColdLaunch: false)
                    }
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else {
                        throw MacroRunnerError.appNotFound(app.name)
                    }
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    let launched = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                    EnhancedAXModeManager().enableIfAppropriate(for: launched)
                    return AppActivationHandle(pid: launched.processIdentifier, isColdLaunch: true)
                },
                isAppFrontmost: { app in
                    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleID
                },
                enableEnhancedAX: { app in
                    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
                    {
                        EnhancedAXModeManager().enableIfAppropriate(for: running)
                    } else if let front = NSWorkspace.shared.frontmostApplication,
                        front.bundleIdentifier == app.bundleID
                    {
                        EnhancedAXModeManager().enableIfAppropriate(for: front)
                    }
                }
            )
        }
    }

    private let readinessConfig: ReadinessConfig
    private let pasteboard: NSPasteboard
    private let pastePreDelaySeconds: TimeInterval
    private let pastePostDelaySeconds: TimeInterval
    private let dependencies: Dependencies
    private let axQueue = DispatchQueue(
        label: "app.keyloo.MacroRunner.axSearch",
        qos: .userInitiated
    )

    public convenience init() {
        self.init(
            readinessConfig: .default,
            pasteboard: .general,
            pastePreDelaySeconds: 0.04,
            pastePostDelaySeconds: 0.16,
            dependencies: .live
        )
    }

    init(
        readinessConfig: ReadinessConfig = .default,
        pasteboard: NSPasteboard = .general,
        pastePreDelaySeconds: TimeInterval = 0.04,
        pastePostDelaySeconds: TimeInterval = 0.16,
        dependencies: Dependencies = .live
    ) {
        self.readinessConfig = readinessConfig
        self.pasteboard = pasteboard
        self.pastePreDelaySeconds = pastePreDelaySeconds
        self.pastePostDelaySeconds = pastePostDelaySeconds
        self.dependencies = dependencies
    }

    public func execute(
        action: MacroAction,
        in macro: Macro,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if isAborted() || Task.isCancelled { throw MacroRunnerError.aborted }

        if action.shouldAutoLaunchApp, let app = action.appScope {
            try await activateOrLaunch(app: app, isAborted: isAborted)
        }

        if action.waitBeforeSeconds > 0 {
            try await sleepCancellable(seconds: action.waitBeforeSeconds, isAborted: isAborted)
        }

        switch action.kind {
        case .systemKeystroke(let keystroke):
            try ensureAccessibility()
            dependencies.postKeystroke(keystroke)

        case .typedText(let text):
            try ensureAccessibility()
            try await typeUnicodeText(text, isAborted: isAborted)

        case .pasteText(let text, let strategy):
            try ensureAccessibility()
            try await paste(text: text, strategy: strategy, isAborted: isAborted)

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
            try await executeClick(
                button: button,
                clickCount: clickCount,
                modifiers: modifiers,
                strategy: macro.shouldConvertAllClicksToCoordinate
                    ? (windowRelative != nil ? .windowRelative : .screenRelative) : strategy,
                elementTarget: elementTarget,
                windowRelative: windowRelative,
                screenPoint: screenPoint,
                originalWindowSize: originalWindowSize,
                shouldResizeWindow: macro.shouldResizeWindowsBeforeActions,
                appScope: action.appScope,
                isAborted: isAborted
            )

        case .menuItemClick(let path):
            try ensureAccessibility()
            try await executeMenuItemClick(path: path, appScope: action.appScope, isAborted: isAborted)

        case .menuBarItemSelect(let itemTitle, let path):
            try ensureAccessibility()
            try await executeMenuBarItemSelect(
                itemTitle: itemTitle,
                path: path,
                appScope: action.appScope,
                isAborted: isAborted
            )

        case .dockItemClick(let itemName, let targetBundleID):
            if isAborted() || Task.isCancelled { throw MacroRunnerError.aborted }
            if let bundleID = targetBundleID,
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            {
                try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
            try ensureAccessibility()
            try await executeDockItemClick(named: itemName, isAborted: isAborted)

        case .activateApp(let app, _):
            try await activateOrLaunch(app: app, isAborted: isAborted)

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
                !browserID.isEmpty
            {
                let registeredBrowserURLs = Set(
                    Self.registeredWebBrowserURLs().map(\.standardizedFileURL)
                )
                guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browserID),
                    registeredBrowserURLs.contains(appURL.standardizedFileURL)
                else {
                    throw MacroRunnerError.invalidBrowser(browserID)
                }
                try await NSWorkspace.shared.open(
                    [url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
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
        guard dependencies.isAccessibilityTrusted() else {
            throw MacroRunnerError.accessibilityPermissionMissing
        }
    }

    private func runOffCooperativePool<T: Sendable>(
        isAborted: @Sendable () -> Bool,
        work: @escaping @Sendable (@escaping @Sendable () -> Bool) -> T
    ) async throws -> T {
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }
        let flag = CancellationFlag()
        let queue = axQueue
        let result: T = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
                queue.async {
                    let value = work { flag.isCancelled }
                    continuation.resume(returning: value)
                }
            }
        } onCancel: {
            flag.cancel()
        }
        if flag.isCancelled || isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }
        return result
    }

    func pollUntilReady<T>(
        timeout: TimeInterval,
        isAborted: @Sendable () -> Bool,
        probe: () async throws -> T?
    ) async throws -> T? {
        let clampedTimeout = max(0, timeout)
        let deadline = dependencies.now() + clampedTimeout
        var interval = max(0.001, readinessConfig.initialPollInterval)
        let maxInterval = max(interval, readinessConfig.maxPollInterval)
        let multiplier = max(1.0, readinessConfig.backoffMultiplier)

        while true {
            if isAborted() || Task.isCancelled {
                throw MacroRunnerError.aborted
            }
            if let value = try await probe() {
                if isAborted() || Task.isCancelled {
                    throw MacroRunnerError.aborted
                }
                return value
            }
            if isAborted() || Task.isCancelled {
                throw MacroRunnerError.aborted
            }
            let remaining = deadline - dependencies.now()
            if remaining <= 0 {
                return nil
            }
            let delay = min(interval, remaining)
            try await sleepCancellable(seconds: delay, isAborted: isAborted)
            interval = min(maxInterval, interval * multiplier)
        }
    }

    private func activateOrLaunch(app: AppReference, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        let handle = try await dependencies.activateOrLaunchApp(app)
        let timeout =
            handle.isColdLaunch
            ? readinessConfig.appLaunchTimeout
            : readinessConfig.appActivationTimeout
        var didEnableEnhancedAX = false
        let deps = dependencies

        _ = try await pollUntilReady(timeout: timeout, isAborted: isAborted) { () async throws -> Bool? in
            guard deps.isAppFrontmost(app) else {
                return nil
            }

            if !didEnableEnhancedAX {
                deps.enableEnhancedAX(app)
                didEnableEnhancedAX = true
            }

            guard deps.isAccessibilityTrusted() else {
                // Degrade gracefully without hanging when Accessibility permission is not granted.
                return true
            }

            let pid = handle.pid ?? deps.targetPID(app)
            guard let pid else {
                return nil
            }

            let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.frontWindowFrame(pid)
            }
            return frame != nil ? true : nil
        }
    }

    private static func postLiveKeystroke(_ keystroke: Keystroke) {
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

    private static func postLiveMouseClick(
        at point: CGPoint,
        button: MouseButtonType,
        clickCount: Int,
        modifiers: ModifierFlags
    ) {
        let source = CGEventSource(stateID: .hidSystemState)
        let cgButton: CGMouseButton
        let downType: CGEventType
        let upType: CGEventType
        switch button {
        case .left:
            cgButton = .left
            downType = .leftMouseDown
            upType = .leftMouseUp
        case .right:
            cgButton = .right
            downType = .rightMouseDown
            upType = .rightMouseUp
        case .other:
            cgButton = .center
            downType = .otherMouseDown
            upType = .otherMouseUp
        }

        let count = max(1, min(clickCount, 3))
        for i in 1...count {
            if let down = CGEvent(
                mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: cgButton)
            {
                down.flags = modifiers.cgEventFlags
                down.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(
                mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: cgButton)
            {
                up.flags = modifiers.cgEventFlags
                up.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func typeUnicodeText(_ text: String, isAborted: @Sendable () -> Bool) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        for ch in text {
            if isAborted() || Task.isCancelled { throw MacroRunnerError.aborted }
            let utf16 = Array(String(ch).utf16)
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                up.post(tap: .cghidEventTap)
            }
            try await sleepCancellable(seconds: 0.008, isAborted: isAborted)
        }
    }

    private func paste(
        text: String,
        strategy: PasteStrategy,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        if strategy == .currentClipboard {
            dependencies.postKeystroke(Keystroke(key: .v, modifiers: [.command]))
            return
        }

        let targetPasteboard = pasteboard
        let snapshot = PasteboardSnapshot.capture(from: targetPasteboard)
        let writtenChangeCount = PasteboardSnapshot.writeTransientString(text, to: targetPasteboard)

        defer {
            snapshot.restore(to: targetPasteboard, expectedChangeCount: writtenChangeCount)
        }

        try await sleepCancellable(seconds: pastePreDelaySeconds, isAborted: isAborted)
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        dependencies.postKeystroke(Keystroke(key: .v, modifiers: [.command]))
        try await sleepCancellable(seconds: pastePostDelaySeconds, isAborted: isAborted)
    }

    private func executeMenuItemClick(
        path: [String],
        appScope: AppReference?,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let deps = dependencies
        var sawPID = false

        let succeeded = try await pollUntilReady(timeout: readinessConfig.menuTimeout, isAborted: isAborted) {
            () async throws -> Bool? in
            guard let pid = deps.targetPID(appScope) else {
                return nil
            }
            sawPID = true
            let clicked = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.clickMenuItem(path, pid)
            }
            return clicked ? true : nil
        }

        guard succeeded == true else {
            if !sawPID {
                throw MacroRunnerError.appNotFound(appScope?.name ?? "active app")
            }
            throw MacroRunnerError.menuItemNotFound(path)
        }
    }

    private func executeMenuBarItemSelect(
        itemTitle: String,
        path: [String],
        appScope: AppReference?,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let deps = dependencies
        var sawPID = false

        let succeeded = try await pollUntilReady(timeout: readinessConfig.menuTimeout, isAborted: isAborted) {
            () async throws -> Bool? in
            guard let pid = deps.menuBarTargetPID(appScope) else {
                return nil
            }
            sawPID = true
            let clicked = try await runOffCooperativePool(isAborted: isAborted) { _ in
                if deps.clickMenuBarStatusItem(itemTitle, pid) {
                    return true
                }
                if !path.isEmpty && deps.clickMenuItem([itemTitle] + path, pid) {
                    return true
                }
                return false
            }
            return clicked ? true : nil
        }

        guard succeeded == true else {
            if !sawPID {
                throw MacroRunnerError.appNotFound(appScope?.name ?? "menu bar")
            }
            throw MacroRunnerError.menuItemNotFound([itemTitle] + path)
        }
    }

    private func executeDockItemClick(
        named itemName: String,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let deps = dependencies
        let succeeded = try await pollUntilReady(timeout: readinessConfig.dockTimeout, isAborted: isAborted) {
            () async throws -> Bool? in
            let clicked = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.clickDockItem(itemName)
            }
            return clicked ? true : nil
        }

        guard succeeded == true else {
            throw MacroRunnerError.dockItemNotFound(itemName)
        }
    }

    private func waitForWindowResizeSettle(
        pid: pid_t,
        targetSize: CGSize,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let deps = dependencies
        let tolerance = readinessConfig.windowResizeTolerance
        _ = try await pollUntilReady(
            timeout: readinessConfig.windowResizeSettleTimeout,
            isAborted: isAborted
        ) { () async throws -> CGRect? in
            let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.frontWindowFrame(pid)
            }
            guard let frame else { return nil }
            let widthDelta = abs(frame.width - targetSize.width)
            let heightDelta = abs(frame.height - targetSize.height)
            if widthDelta <= tolerance && heightDelta <= tolerance {
                return frame
            }
            return nil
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
        appScope: AppReference?,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        let deps = dependencies
        let pid = deps.targetPID(appScope)

        if shouldResizeWindow, let pid = pid, let size = originalWindowSize {
            try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.resizeFrontWindow(pid, size.cgSize)
            }
            try await waitForWindowResizeSettle(pid: pid, targetSize: size.cgSize, isAborted: isAborted)
        }

        var resolvedPoint: CGPoint?
        switch strategy {
        case .element:
            if let target = elementTarget, let pid = pid {
                let resolution = try await pollUntilReady(
                    timeout: readinessConfig.elementTimeout,
                    isAborted: isAborted
                ) { () async throws -> ElementClickResolution? in
                    let outcome = try await runOffCooperativePool(isAborted: isAborted) { shouldAbort in
                        deps.resolveElementClick(target, pid, button, clickCount, modifiers, shouldAbort)
                    }
                    switch outcome {
                    case .pressed, .resolvedPoint:
                        return outcome
                    case .aborted:
                        throw MacroRunnerError.aborted
                    case .notFound:
                        return nil
                    }
                }

                if case .pressed = resolution {
                    return
                }
                if case .resolvedPoint(let point) = resolution {
                    resolvedPoint = point
                }
            }
            if isAborted() || Task.isCancelled {
                throw MacroRunnerError.aborted
            }
            if resolvedPoint == nil, let wp = windowRelative, let pid = pid {
                let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                    deps.frontWindowFrame(pid)
                }
                if let frame {
                    resolvedPoint = wp.resolveScreenPoint(windowFrame: frame)
                }
            }
            if resolvedPoint == nil {
                resolvedPoint = screenPoint?.cgPoint
            }
            if resolvedPoint == nil {
                throw MacroRunnerError.elementNotFound(elementTarget?.displayLabel ?? "element")
            }

        case .windowRelative:
            if let wp = windowRelative, let pid = pid {
                let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                    deps.frontWindowFrame(pid)
                }
                if let frame {
                    resolvedPoint = wp.resolveScreenPoint(windowFrame: frame)
                } else {
                    resolvedPoint = screenPoint?.cgPoint
                }
            } else {
                resolvedPoint = screenPoint?.cgPoint
            }

        case .screenRelative:
            resolvedPoint = screenPoint?.cgPoint
        }

        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        guard let point = resolvedPoint else {
            throw MacroRunnerError.elementNotFound("target coordinates")
        }

        deps.postMouseClick(point, button, clickCount, modifiers)
    }

    private func sleepCancellable(seconds: Double, isAborted: @Sendable () -> Bool) async throws {
        let clamped = MacroLimits.clampWaitSeconds(seconds)
        guard clamped > 0 else { return }
        let deadline = dependencies.now() + clamped
        let slice: TimeInterval = 0.05
        while true {
            if isAborted() || Task.isCancelled { throw MacroRunnerError.aborted }
            let remaining = deadline - dependencies.now()
            if remaining <= 0 { break }
            let step = min(slice, remaining)
            do {
                try await dependencies.sleep(step)
            } catch is CancellationError {
                throw MacroRunnerError.aborted
            }
        }
        if isAborted() || Task.isCancelled { throw MacroRunnerError.aborted }
    }
}

@MainActor
public final class MacroRunner: ObservableObject {
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isWaitingForCyborg: Bool = false
    @Published public private(set) var cyborgPrompt: String = ""
    @Published public private(set) var cyborgContinueOnEnter: Bool = true
    @Published public private(set) var runningMacroName: String = ""
    @Published public private(set) var currentStepIndex: Int = 0
    @Published public private(set) var totalSteps: Int = 0
    @Published public private(set) var currentIteration: Int = 1
    @Published public private(set) var totalIterations: Int = 1
    @Published public private(set) var lastError: String?
    @Published public private(set) var lastFailure: MacroRunFailure?
    public private(set) var lastRunWasAborted: Bool = false

    public var onRunLogAppended: ((UUID, MacroRunLog) -> Void)?
    public var onRunCompleted: ((UUID, MacroRunLog, MacroRunnerError?) -> Void)?

    private let executor: MacroActionExecutor
    private var abortFlag: Bool = false
    private var cyborgContinuation: CheckedContinuation<Void, Error>?
    private var activeTask: Task<Void, Never>?

    public init(executor: MacroActionExecutor = LiveMacroActionExecutor()) {
        self.executor = executor
    }

    public func clearLastFailure() {
        lastFailure = nil
        lastError = nil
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
        lastRunWasAborted = false
        lastFailure = nil
        lastError = nil
        isRunning = true
        isWaitingForCyborg = false
        cyborgPrompt = ""
        runningMacroName = macro.name
        currentStepIndex = 0
        totalSteps = macro.actions.filter(\.isEnabled).count
        currentIteration = 1
        totalIterations = iterations

        var executedCount = 0
        var runError: Error?
        var wasAborted = false
        var activeRootActionID: UUID?
        var activeRootStepIndex: Int?
        var activeRootActionSummary: String?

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
                    executedCount: &executedCount,
                    activeRootActionID: &activeRootActionID,
                    activeRootStepIndex: &activeRootStepIndex,
                    activeRootActionSummary: &activeRootActionSummary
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
        let failureErrorKind: MacroRunErrorKind?
        let failedActionID: UUID?
        let failedStepIndex: Int?
        let failedActionSummary: String?
        let errorMessage: String?

        if wasAborted {
            failureErrorKind = nil
            failedActionID = nil
            failedStepIndex = nil
            failedActionSummary = nil
            errorMessage = "Aborted by user"
            lastFailure = nil
            lastError = nil
        } else if let error = runError {
            let resolvedKind = (error as? MacroRunnerError)?.runErrorKind ?? .unknown
            let localizedMessage = error.localizedDescription
            failureErrorKind = resolvedKind
            failedActionID = activeRootActionID
            failedStepIndex = activeRootStepIndex
            failedActionSummary = activeRootActionSummary
            errorMessage = localizedMessage
            lastError = localizedMessage
            lastFailure = MacroRunFailure(
                macroID: macro.id,
                macroName: macro.name,
                failedActionID: activeRootActionID,
                failedStepIndex: activeRootStepIndex,
                totalSteps: macro.actions.count,
                failedActionSummary: activeRootActionSummary,
                errorKind: resolvedKind,
                message: localizedMessage,
                occurredAt: Date()
            )
        } else {
            failureErrorKind = nil
            failedActionID = nil
            failedStepIndex = nil
            failedActionSummary = nil
            errorMessage = nil
            lastFailure = nil
            lastError = nil
        }

        let log = MacroRunLog(
            startedAt: startedAt,
            durationSeconds: duration,
            succeeded: runError == nil,
            aborted: wasAborted,
            errorMessage: errorMessage,
            executedActionCount: executedCount,
            failedActionID: failedActionID,
            failedStepIndex: failedStepIndex,
            failedActionSummary: failedActionSummary,
            errorKind: failureErrorKind
        )

        lastRunWasAborted = wasAborted
        isRunning = false
        isWaitingForCyborg = false
        cyborgPrompt = ""
        let runnerError: MacroRunnerError? = wasAborted ? nil : (runError as? MacroRunnerError)
        onRunLogAppended?(macro.id, log)
        onRunCompleted?(macro.id, log, runnerError)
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
        cyborgPrompt = ""
        let cont = cyborgContinuation
        cyborgContinuation = nil
        cont?.resume()
    }

    public func abort() {
        abortFlag = true
        lastRunWasAborted = true
        activeTask?.cancel()
        if let cont = cyborgContinuation {
            cyborgContinuation = nil
            isWaitingForCyborg = false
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
        executedCount: inout Int,
        activeRootActionID: inout UUID?,
        activeRootStepIndex: inout Int?,
        activeRootActionSummary: inout String?
    ) async throws {
        var enabledRootStepIndex = 0
        for (index, action) in macro.actions.enumerated() {
            if abortFlag || Task.isCancelled { throw MacroRunnerError.aborted }
            guard action.isEnabled else { continue }
            if isRoot {
                enabledRootStepIndex += 1
                currentStepIndex = enabledRootStepIndex
                activeRootActionID = action.id
                activeRootStepIndex = index + 1
                activeRootActionSummary = action.kind.summary
            }
            if executedCount >= MacroLimits.maxTotalExecutedActions {
                throw MacroRunnerError.executionLimitExceeded(
                    "Stopped after reaching the maximum limit of \(MacroLimits.maxTotalExecutedActions) executed steps."
                )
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
                executedCount += 1
                try await executeSequence(
                    macro: nested,
                    lookup: lookup,
                    visited: nextVisited,
                    depth: depth + 1,
                    isRoot: false,
                    executedCount: &executedCount,
                    activeRootActionID: &activeRootActionID,
                    activeRootStepIndex: &activeRootStepIndex,
                    activeRootActionSummary: &activeRootActionSummary
                )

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
        cyborgPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        cyborgContinueOnEnter = continueOnEnter
        isWaitingForCyborg = true

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if abortFlag {
                isWaitingForCyborg = false
                cyborgPrompt = ""
                continuation.resume(throwing: MacroRunnerError.aborted)
                return
            }
            self.cyborgContinuation = continuation
        }
    }
}
