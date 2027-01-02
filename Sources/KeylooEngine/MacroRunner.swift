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
    case windowNotFound(String)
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
        case .windowNotFound(let title):
            return "Could not find window \"\(title)\"."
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
        case .windowNotFound:
            return .windowNotFound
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
        var resolveRegisteredBrowserURL: @Sendable (String) -> URL? = {
            LaunchServicesAppIndex.shared.resolveRegisteredBrowserURL(forBundleIdentifier: $0)
        }
        var openURLWithApplication: @Sendable (URL, URL) async throws -> Void = { url, appURL in
            try await NSWorkspace.shared.open(
                [url],
                withApplicationAt: appURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
        var openDefaultURL: @Sendable (URL) -> Void = { url in
            NSWorkspace.shared.open(url)
        }
        var focusWindow: @Sendable (pid_t, String) -> Bool = { pid, title in
            AXElementInspector.focusWindow(pid: pid, matchingTitle: title)
        }
        var windowFrame: @Sendable (pid_t, String?) -> CGRect? = { pid, title in
            AXElementInspector.windowFrame(pid: pid, matchingTitle: title)
        }
        var setWindowFrame: @Sendable (pid_t, String?, CGRect) -> Bool = { pid, title, frame in
            AXElementInspector.setWindowFrame(pid: pid, matchingTitle: title, to: frame)
        }
        var visibleScreenFrame: @Sendable (CGRect?) -> CGRect = { windowFrame in
            AXElementInspector.visibleFrame(forWindowFrame: windowFrame)
        }

        static var live: Dependencies {
            live(enhancedAXManager: EnhancedAXModeManager(), launchServicesIndex: .shared)
        }

        static func live(
            enhancedAXManager: EnhancedAXModeManager,
            launchServicesIndex: LaunchServicesAppIndex = .shared
        ) -> Dependencies {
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
                        enhancedAXManager.enableIfAppropriate(for: running)
                        return AppActivationHandle(pid: running.processIdentifier, isColdLaunch: false)
                    }
                    guard let url = launchServicesIndex.applicationURL(forBundleIdentifier: app.bundleID) else {
                        throw MacroRunnerError.appNotFound(app.name)
                    }
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    let launched = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                    enhancedAXManager.enableIfAppropriate(for: launched)
                    return AppActivationHandle(pid: launched.processIdentifier, isColdLaunch: true)
                },
                isAppFrontmost: { app in
                    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleID
                },
                enableEnhancedAX: { app in
                    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
                    {
                        enhancedAXManager.enableIfAppropriate(for: running)
                    } else if let front = NSWorkspace.shared.frontmostApplication,
                        front.bundleIdentifier == app.bundleID
                    {
                        enhancedAXManager.enableIfAppropriate(for: front)
                    }
                },
                resolveRegisteredBrowserURL: { bundleID in
                    launchServicesIndex.resolveRegisteredBrowserURL(forBundleIdentifier: bundleID)
                },
                openURLWithApplication: { url, appURL in
                    try await NSWorkspace.shared.open(
                        [url],
                        withApplicationAt: appURL,
                        configuration: NSWorkspace.OpenConfiguration()
                    )
                },
                openDefaultURL: { url in
                    NSWorkspace.shared.open(url)
                },
                focusWindow: { pid, title in
                    AXElementInspector.focusWindow(pid: pid, matchingTitle: title)
                },
                windowFrame: { pid, title in
                    AXElementInspector.windowFrame(pid: pid, matchingTitle: title)
                },
                setWindowFrame: { pid, title, frame in
                    AXElementInspector.setWindowFrame(pid: pid, matchingTitle: title, to: frame)
                },
                visibleScreenFrame: { windowFrame in
                    AXElementInspector.visibleFrame(forWindowFrame: windowFrame)
                }
            )
        }
    }

    private let readinessConfig: ReadinessConfig
    private let pasteboard: NSPasteboard
    private let pastePreDelaySeconds: TimeInterval
    private let pastePostDelaySeconds: TimeInterval
    private let dependencies: Dependencies
    private let launchServicesIndex: LaunchServicesAppIndex
    private let axQueue = DispatchQueue(
        label: "app.keyloo.MacroRunner.axSearch",
        qos: .userInitiated
    )

    public convenience init(
        enhancedAXManager: EnhancedAXModeManager = EnhancedAXModeManager(),
        launchServicesIndex: LaunchServicesAppIndex = .shared
    ) {
        self.init(
            readinessConfig: .default,
            pasteboard: .general,
            pastePreDelaySeconds: 0.04,
            pastePostDelaySeconds: 0.16,
            dependencies: .live(
                enhancedAXManager: enhancedAXManager,
                launchServicesIndex: launchServicesIndex
            ),
            launchServicesIndex: launchServicesIndex
        )
    }

    init(
        readinessConfig: ReadinessConfig = .default,
        pasteboard: NSPasteboard = .general,
        pastePreDelaySeconds: TimeInterval = 0.04,
        pastePostDelaySeconds: TimeInterval = 0.16,
        dependencies: Dependencies = .live,
        launchServicesIndex: LaunchServicesAppIndex = .shared
    ) {
        self.readinessConfig = readinessConfig
        self.pasteboard = pasteboard
        self.pastePreDelaySeconds = pastePreDelaySeconds
        self.pastePostDelaySeconds = pastePostDelaySeconds
        self.dependencies = dependencies
        self.launchServicesIndex = launchServicesIndex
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
                let url = launchServicesIndex.applicationURL(forBundleIdentifier: bundleID)
            {
                try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
            try ensureAccessibility()
            try await executeDockItemClick(named: itemName, isAborted: isAborted)

        case .activateApp(let app, let windowTitle):
            try await activateOrLaunch(app: app, windowTitle: windowTitle, isAborted: isAborted)

        case .manageWindow(let app, let windowTitle, let preset, let customBounds):
            try await executeManageWindow(
                app: app,
                windowTitle: windowTitle,
                preset: preset,
                customBounds: customBounds,
                appScope: action.appScope,
                isAborted: isAborted
            )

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
                guard let appURL = dependencies.resolveRegisteredBrowserURL(browserID) else {
                    throw MacroRunnerError.invalidBrowser(browserID)
                }
                try await dependencies.openURLWithApplication(url, appURL)
            } else {
                dependencies.openDefaultURL(url)
            }
        }
    }

    public static func registeredWebBrowserURLs() -> [URL] {
        LaunchServicesAppIndex.shared.registeredWebBrowserURLs()
    }

    public static func registeredWebBrowserBundleIDs() -> Set<String> {
        LaunchServicesAppIndex.shared.registeredWebBrowserBundleIDs()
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

    private func activateOrLaunch(
        app: AppReference,
        windowTitle: String? = nil,
        isAborted: @Sendable () -> Bool
    ) async throws {
        if isAborted() || Task.isCancelled {
            throw MacroRunnerError.aborted
        }

        let requestedWindowTitle = MacroActionKind.normalizedOptionalWindowTitle(windowTitle)
        if requestedWindowTitle != nil {
            try ensureAccessibility()
        }

        let handle = try await dependencies.activateOrLaunchApp(app)
        let timeout =
            handle.isColdLaunch
            ? readinessConfig.appLaunchTimeout
            : readinessConfig.appActivationTimeout
        var didEnableEnhancedAX = false
        let deps = dependencies

        let ready = try await pollUntilReady(timeout: timeout, isAborted: isAborted) { () async throws -> Bool? in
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

            if let targetTitle = requestedWindowTitle {
                let focused = try await runOffCooperativePool(isAborted: isAborted) { _ in
                    deps.focusWindow(pid, targetTitle)
                }
                return focused ? true : nil
            }

            let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.frontWindowFrame(pid)
            }
            return frame != nil ? true : nil
        }

        if let targetTitle = requestedWindowTitle, ready != true {
            throw MacroRunnerError.windowNotFound(targetTitle)
        }
    }

    private func executeManageWindow(
        app: AppReference?,
        windowTitle: String?,
        preset: WindowLayoutPreset,
        customBounds: CodableRect?,
        appScope: AppReference?,
        isAborted: @Sendable () -> Bool
    ) async throws {
        try ensureAccessibility()
        let deps = dependencies
        let requestedTitle = MacroActionKind.normalizedOptionalWindowTitle(windowTitle)
        let effectiveApp = app ?? appScope

        if let targetApp = app {
            try await activateOrLaunch(app: targetApp, windowTitle: requestedTitle, isAborted: isAborted)
        }

        guard let pid = deps.targetPID(effectiveApp) else {
            throw MacroRunnerError.appNotFound(effectiveApp?.name ?? "active app")
        }

        if app == nil, let targetTitle = requestedTitle {
            let focused = try await pollUntilReady(
                timeout: readinessConfig.appActivationTimeout,
                isAborted: isAborted
            ) { () async throws -> Bool? in
                let didFocus = try await runOffCooperativePool(isAborted: isAborted) { _ in
                    deps.focusWindow(pid, targetTitle)
                }
                return didFocus ? true : nil
            }
            guard focused == true else {
                throw MacroRunnerError.windowNotFound(targetTitle)
            }
        }

        let currentFrame = try await runOffCooperativePool(isAborted: isAborted) { _ in
            deps.windowFrame(pid, requestedTitle)
        }
        guard let currentFrame else {
            let missingLabel = requestedTitle ?? effectiveApp?.name ?? "front window"
            throw MacroRunnerError.windowNotFound(missingLabel)
        }

        let visibleFrame = deps.visibleScreenFrame(currentFrame)
        let targetFrame = preset.targetFrame(
            in: visibleFrame,
            currentWindowFrame: currentFrame,
            customBounds: customBounds
        )

        let applied = try await runOffCooperativePool(isAborted: isAborted) { _ in
            deps.setWindowFrame(pid, requestedTitle, targetFrame)
        }
        if !applied {
            let stillPresent = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.windowFrame(pid, requestedTitle) != nil
            }
            if !stillPresent {
                let missingLabel = requestedTitle ?? effectiveApp?.name ?? "front window"
                throw MacroRunnerError.windowNotFound(missingLabel)
            }
        }

        try await waitForWindowFrameSettle(
            pid: pid,
            windowTitle: requestedTitle,
            targetFrame: targetFrame,
            isAborted: isAborted
        )
    }

    private func waitForWindowFrameSettle(
        pid: pid_t,
        windowTitle: String?,
        targetFrame: CGRect,
        isAborted: @Sendable () -> Bool
    ) async throws {
        let deps = dependencies
        let tolerance = readinessConfig.windowResizeTolerance
        _ = try await pollUntilReady(
            timeout: readinessConfig.windowResizeSettleTimeout,
            isAborted: isAborted
        ) { () async throws -> CGRect? in
            let frame = try await runOffCooperativePool(isAborted: isAborted) { _ in
                deps.windowFrame(pid, windowTitle)
            }
            guard let frame else { return nil }
            let xDelta = abs(frame.origin.x - targetFrame.origin.x)
            let yDelta = abs(frame.origin.y - targetFrame.origin.y)
            let widthDelta = abs(frame.width - targetFrame.width)
            let heightDelta = abs(frame.height - targetFrame.height)
            if xDelta <= tolerance && yDelta <= tolerance
                && widthDelta <= tolerance && heightDelta <= tolerance
            {
                return frame
            }
            return nil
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
    private var nextRunToken: UInt64 = 1
    private var activeRunToken: UInt64?
    private var activeRunCancelFlag: CancellationFlag?
    private var cyborgContinuation: CheckedContinuation<Void, Error>?
    private var cyborgWaitRunToken: UInt64?
    private var activeTask: Task<Void, Never>?
    private var activeLaunchToken: UInt64 = 0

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
        if let priorToken = activeRunToken {
            abortRun(token: priorToken)
        }

        let runToken = allocateToken()
        let runCancelFlag = CancellationFlag()
        activeRunToken = runToken
        activeRunCancelFlag = runCancelFlag

        let iterations = MacroLimits.clampRepeatCount(repeatCount ?? macro.repeatCount)
        let startedAt = Date()
        let startTime = startedAt.timeIntervalSince1970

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
                if runCancelFlag.isCancelled || Task.isCancelled {
                    throw MacroRunnerError.aborted
                }
                if activeRunToken == runToken {
                    currentIteration = iteration
                }
                try await executeSequence(
                    macro: macro,
                    lookup: lookup,
                    visited: [macro.id],
                    depth: 0,
                    isRoot: true,
                    runToken: runToken,
                    cancelFlag: runCancelFlag,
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
        let isCurrentRun = activeRunToken == runToken

        if wasAborted {
            failureErrorKind = nil
            failedActionID = nil
            failedStepIndex = nil
            failedActionSummary = nil
            errorMessage = "Aborted by user"
            if isCurrentRun {
                lastFailure = nil
                lastError = nil
            }
        } else if let error = runError {
            let resolvedKind = (error as? MacroRunnerError)?.runErrorKind ?? .unknown
            let localizedMessage = error.localizedDescription
            failureErrorKind = resolvedKind
            failedActionID = activeRootActionID
            failedStepIndex = activeRootStepIndex
            failedActionSummary = activeRootActionSummary
            errorMessage = localizedMessage
            if isCurrentRun {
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
            }
        } else {
            failureErrorKind = nil
            failedActionID = nil
            failedStepIndex = nil
            failedActionSummary = nil
            errorMessage = nil
            if isCurrentRun {
                lastFailure = nil
                lastError = nil
            }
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

        if isCurrentRun {
            lastRunWasAborted = wasAborted
            isRunning = false
            isWaitingForCyborg = false
            cyborgPrompt = ""
            activeRunToken = nil
            activeRunCancelFlag = nil
        }
        let runnerError: MacroRunnerError? = wasAborted ? nil : (runError as? MacroRunnerError)
        onRunLogAppended?(macro.id, log)
        onRunCompleted?(macro.id, log, runnerError)
        return log
    }

    public func launchInBackground(macro: Macro, repeatCount: Int? = nil, allMacros: [Macro] = []) {
        let previousTask = activeTask
        let launchToken = allocateToken()
        activeLaunchToken = launchToken

        if let priorToken = activeRunToken {
            abortRun(token: priorToken)
        }
        previousTask?.cancel()

        activeTask = Task { @MainActor [weak self] in
            if let previousTask {
                await previousTask.value
            }
            guard let self = self,
                !Task.isCancelled,
                self.activeLaunchToken == launchToken
            else {
                return
            }
            _ = await self.run(macro: macro, repeatCount: repeatCount, allMacros: allMacros)
        }
    }

    public func resumeCyborgWait() {
        guard isWaitingForCyborg, let cont = cyborgContinuation else { return }
        cyborgContinuation = nil
        cyborgWaitRunToken = nil
        isWaitingForCyborg = false
        cyborgPrompt = ""
        cont.resume()
    }

    public func abort() {
        activeLaunchToken = allocateToken()
        lastRunWasAborted = true
        if let currentToken = activeRunToken {
            abortRun(token: currentToken)
        } else if let cont = cyborgContinuation {
            cyborgContinuation = nil
            cyborgWaitRunToken = nil
            isWaitingForCyborg = false
            cyborgPrompt = ""
            cont.resume(throwing: MacroRunnerError.aborted)
        }
        activeTask?.cancel()
    }

    private func allocateToken() -> UInt64 {
        let token = nextRunToken
        nextRunToken &+= 1
        return token
    }

    private func abortRun(token: UInt64) {
        if activeRunToken == token {
            activeRunCancelFlag?.cancel()
        }
        cancelCyborgWait(forRunToken: token)
    }

    private func cancelCyborgWait(forRunToken runToken: UInt64) {
        guard cyborgWaitRunToken == runToken, let cont = cyborgContinuation else { return }
        cyborgContinuation = nil
        cyborgWaitRunToken = nil
        if activeRunToken == runToken {
            isWaitingForCyborg = false
            cyborgPrompt = ""
        }
        cont.resume(throwing: MacroRunnerError.aborted)
    }

    private func executeSequence(
        macro: Macro,
        lookup: [UUID: Macro],
        visited: Set<UUID>,
        depth: Int,
        isRoot: Bool,
        runToken: UInt64,
        cancelFlag: CancellationFlag,
        executedCount: inout Int,
        activeRootActionID: inout UUID?,
        activeRootStepIndex: inout Int?,
        activeRootActionSummary: inout String?
    ) async throws {
        var enabledRootStepIndex = 0
        for (index, action) in macro.actions.enumerated() {
            if cancelFlag.isCancelled || Task.isCancelled { throw MacroRunnerError.aborted }
            guard action.isEnabled else { continue }
            if isRoot {
                enabledRootStepIndex += 1
                if activeRunToken == runToken {
                    currentStepIndex = enabledRootStepIndex
                }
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
                try await waitForCyborg(
                    prompt: prompt,
                    continueOnEnter: continueOnEnter,
                    runToken: runToken,
                    cancelFlag: cancelFlag
                )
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
                    runToken: runToken,
                    cancelFlag: cancelFlag,
                    executedCount: &executedCount,
                    activeRootActionID: &activeRootActionID,
                    activeRootStepIndex: &activeRootStepIndex,
                    activeRootActionSummary: &activeRootActionSummary
                )

            default:
                try await executor.execute(
                    action: action,
                    in: macro,
                    isAborted: {
                        cancelFlag.isCancelled || Task.isCancelled
                    }
                )
                executedCount += 1
            }
        }
    }

    private func waitForCyborg(
        prompt: String,
        continueOnEnter: Bool,
        runToken: UInt64,
        cancelFlag: CancellationFlag
    ) async throws {
        if cancelFlag.isCancelled || Task.isCancelled {
            throw MacroRunnerError.aborted
        }
        if activeRunToken == runToken {
            cyborgPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            cyborgContinueOnEnter = continueOnEnter
            isWaitingForCyborg = true
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if cancelFlag.isCancelled || Task.isCancelled || activeRunToken != runToken {
                    if activeRunToken == runToken {
                        isWaitingForCyborg = false
                        cyborgPrompt = ""
                    }
                    continuation.resume(throwing: MacroRunnerError.aborted)
                    return
                }
                self.cyborgContinuation = continuation
                self.cyborgWaitRunToken = runToken
            }
        } onCancel: {
            cancelFlag.cancel()
            Task { @MainActor [weak self] in
                self?.cancelCyborgWait(forRunToken: runToken)
            }
        }
    }
}
