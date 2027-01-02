import ApplicationServices
import Carbon
import Foundation

/// Detects whether keyboard input is currently directed at a secure password field
/// (either via macOS Secure Event Input or Accessibility `AXSecureTextField` subrole/role)
/// so passwords are never captured into plaintext macros.
public enum SecureTextFieldGuard {
    /// Returns `true` when macOS Carbon Secure Event Input is currently active.
    public static func isSecureEventInputEnabled() -> Bool {
        IsSecureEventInputEnabled()
    }

    /// Returns `true` when Secure Event Input is active or the system-wide focused
    /// Accessibility element is a secure text field. Fails open (`false`) when Accessibility
    /// IPC is unavailable so normal recording continues while still honoring `IsSecureEventInputEnabled()`.
    public static func isFocusedElementSecureTextField() -> Bool {
        if IsSecureEventInputEnabled() {
            return true
        }
        guard AXIsProcessTrusted() else {
            return false
        }
        let systemWide = AXUIElementCreateSystemWide()
        return isFocusedElementSecureTextField(
            systemWide: systemWide,
            provider: SystemAXAttributeProvider(),
            isSecureEventInputEnabled: { false }
        )
    }

    /// Returns `true` when the given Accessibility element represents a secure text field.
    public static func isSecureTextFieldElement(_ element: AXUIElement) -> Bool {
        isSecureTextFieldElement(element, provider: SystemAXAttributeProvider())
    }

    static func isFocusedElementSecureTextField<Provider: AXAttributeProvider>(
        systemWide: Provider.Element,
        provider: Provider,
        isSecureEventInputEnabled: () -> Bool = { IsSecureEventInputEnabled() }
    ) -> Bool {
        if isSecureEventInputEnabled() {
            return true
        }
        guard let focused = provider.copyElement(systemWide, kAXFocusedUIElementAttribute) else {
            return false
        }
        return isSecureTextFieldElement(focused, provider: provider)
    }

    static func isSecureTextFieldElement<Provider: AXAttributeProvider>(
        _ element: Provider.Element,
        provider: Provider
    ) -> Bool {
        let attributes = AXElementInspector.fetchAttributes(
            [kAXSubroleAttribute, kAXRoleAttribute],
            from: element,
            provider: provider
        )
        if let subrole = AXElementInspector.stringValue(for: kAXSubroleAttribute, in: attributes),
            subrole == kAXSecureTextFieldSubrole
        {
            return true
        }
        if let role = AXElementInspector.stringValue(for: kAXRoleAttribute, in: attributes),
            role == kAXSecureTextFieldSubrole
        {
            return true
        }
        return false
    }
}

/// Handle representing an active `AXObserver` registration for focused-element changes.
protocol AXFocusObserverHandle: AnyObject, Sendable {
    func invalidate()
}

/// Abstraction over `AXObserver` registration and Accessibility trust checks for deterministic testing.
protocol AXFocusObserverBackend: Sendable {
    func isAccessibilityTrusted() -> Bool
    func observeFocusedElementChanges(
        pid: pid_t,
        onFocusChanged: @escaping @Sendable (_ isSecure: Bool) -> Void
    ) -> AXFocusObserverHandle?
    func isFocusedElementSecureTextField() -> Bool
}

private final class AXFocusCallbackBox: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (Bool) -> Void)?

    init(handler: @escaping @Sendable (Bool) -> Void) {
        self.handler = handler
    }

    func invoke(element: AXUIElement) {
        let currentHandler = lock.withLock { handler }
        guard let currentHandler = currentHandler else { return }
        currentHandler(SecureTextFieldGuard.isSecureTextFieldElement(element))
    }

    func cancel() {
        lock.withLock { handler = nil }
    }
}

private func liveAXFocusChangedCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon = refcon else { return }
    let box = Unmanaged<AXFocusCallbackBox>.fromOpaque(refcon).takeUnretainedValue()
    box.invoke(element: element)
}

private final class LiveAXFocusObserverHandle: AXFocusObserverHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var runLoopSource: CFRunLoopSource?
    private var callbackBox: AXFocusCallbackBox?

    init?(pid: pid_t, onFocusChanged: @escaping @Sendable (Bool) -> Void) {
        var createdObserver: AXObserver?
        let createError = AXObserverCreate(pid, liveAXFocusChangedCallback, &createdObserver)
        guard createError == .success, let axObserver = createdObserver else {
            return nil
        }

        let box = AXFocusCallbackBox(handler: onFocusChanged)
        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(box).toOpaque()
        let addError = AXObserverAddNotification(
            axObserver,
            appElement,
            kAXFocusedUIElementChangedNotification as CFString,
            refcon
        )
        guard addError == .success else {
            box.cancel()
            return nil
        }

        let source = AXObserverGetRunLoopSource(axObserver)
        self.observer = axObserver
        self.appElement = appElement
        self.runLoopSource = source
        self.callbackBox = box

        if Thread.isMainThread {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        } else {
            DispatchQueue.main.sync {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            }
        }
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        struct Teardown {
            let observer: AXObserver?
            let appElement: AXUIElement?
            let source: CFRunLoopSource?
            let box: AXFocusCallbackBox?
        }

        let teardown: Teardown = lock.withLock {
            let current = Teardown(
                observer: observer,
                appElement: appElement,
                source: runLoopSource,
                box: callbackBox
            )
            observer = nil
            appElement = nil
            runLoopSource = nil
            callbackBox = nil
            return current
        }

        teardown.box?.cancel()
        if let axObserver = teardown.observer, let appElement = teardown.appElement {
            AXObserverRemoveNotification(
                axObserver,
                appElement,
                kAXFocusedUIElementChangedNotification as CFString
            )
        }
        if let source = teardown.source {
            if Thread.isMainThread {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            } else {
                let retainedBox = teardown.box
                DispatchQueue.main.async {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                    _ = retainedBox
                }
            }
        }
    }
}

private struct LiveAXFocusObserverBackend: AXFocusObserverBackend {
    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func observeFocusedElementChanges(
        pid: pid_t,
        onFocusChanged: @escaping @Sendable (_ isSecure: Bool) -> Void
    ) -> AXFocusObserverHandle? {
        LiveAXFocusObserverHandle(pid: pid, onFocusChanged: onFocusChanged)
    }

    func isFocusedElementSecureTextField() -> Bool {
        SecureTextFieldGuard.isFocusedElementSecureTextField()
    }
}

/// Event-driven Accessibility focus monitor that caches whether the frontmost app's
/// focused UI element is a secure text field so keystroke observers can evaluate
/// secure-focus state synchronously in O(1) without blocking the event tap.
final class SecureFieldFocusMonitor: @unchecked Sendable {
    struct Decision: Sendable {
        let shouldDrop: Bool
        let shouldVerifyOnNavigation: Bool
        let generation: UInt64
    }

    static let defaultPostSecureTransitionWindow: TimeInterval = 0.15

    private struct State {
        var isRunning: Bool = false
        var observedPID: pid_t?
        var observerHandle: AXFocusObserverHandle?
        var isSecureFieldFocused: Bool = false
        var lastSecureClearedAt: TimeInterval?
        var generation: UInt64 = 0
        var onSecureFocusEvent: (@Sendable () -> Void)?
    }

    private let lock = NSLock()
    private var state = State()
    private let backend: AXFocusObserverBackend
    private let postSecureTransitionWindow: TimeInterval
    private let nowProvider: @Sendable () -> TimeInterval

    init(
        backend: AXFocusObserverBackend = LiveAXFocusObserverBackend(),
        postSecureTransitionWindow: TimeInterval = defaultPostSecureTransitionWindow,
        nowProvider: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.backend = backend
        self.postSecureTransitionWindow = postSecureTransitionWindow
        self.nowProvider = nowProvider
    }

    deinit {
        stop()
    }

    var onSecureFocusEvent: (@Sendable () -> Void)? {
        get { lock.withLock { state.onSecureFocusEvent } }
        set { lock.withLock { state.onSecureFocusEvent = newValue } }
    }

    var isRunning: Bool {
        lock.withLock { state.isRunning }
    }

    var isSecureFieldFocused: Bool {
        lock.withLock { state.isSecureFieldFocused }
    }

    var currentGeneration: UInt64 {
        lock.withLock { state.generation }
    }

    /// Evaluates cached secure-focus state synchronously in O(1).
    func evaluateSynchronously() -> Decision {
        lock.withLock {
            if state.isSecureFieldFocused {
                return Decision(shouldDrop: true, shouldVerifyOnNavigation: true, generation: state.generation)
            }
            if let clearedAt = state.lastSecureClearedAt {
                let elapsed = nowProvider() - clearedAt
                if elapsed >= 0 && elapsed < postSecureTransitionWindow {
                    return Decision(shouldDrop: true, shouldVerifyOnNavigation: false, generation: state.generation)
                }
                state.lastSecureClearedAt = nil
            }
            return Decision(shouldDrop: false, shouldVerifyOnNavigation: false, generation: state.generation)
        }
    }

    func start(frontmostPID: pid_t?, refreshQueue: DispatchQueue) {
        let oldHandle: AXFocusObserverHandle? = lock.withLock {
            let previous = state.observerHandle
            state.observerHandle = nil
            state.observedPID = nil
            state.isRunning = true
            state.isSecureFieldFocused = false
            state.lastSecureClearedAt = nil
            state.generation &+= 1
            return previous
        }
        oldHandle?.invalidate()
        attachObserver(for: frontmostPID, refreshQueue: refreshQueue)
    }

    func updateFrontmostApplication(pid: pid_t?, refreshQueue: DispatchQueue) {
        struct Transition {
            let shouldAttach: Bool
            let oldHandle: AXFocusObserverHandle?
            let callback: (@Sendable () -> Void)?
        }

        let transition: Transition = lock.withLock {
            guard state.isRunning else {
                return Transition(shouldAttach: false, oldHandle: nil, callback: nil)
            }
            if state.observedPID == pid && (pid == nil || state.observerHandle != nil) {
                return Transition(shouldAttach: false, oldHandle: nil, callback: nil)
            }
            let previous = state.observerHandle
            let wasSecure = state.isSecureFieldFocused
            state.observerHandle = nil
            state.observedPID = nil
            state.isSecureFieldFocused = false
            if wasSecure {
                state.lastSecureClearedAt = nowProvider()
            }
            state.generation &+= 1
            return Transition(
                shouldAttach: true,
                oldHandle: previous,
                callback: wasSecure ? state.onSecureFocusEvent : nil
            )
        }

        transition.oldHandle?.invalidate()
        transition.callback?()

        guard transition.shouldAttach else { return }
        attachObserver(for: pid, refreshQueue: refreshQueue)
    }

    func handleApplicationTerminated(pid: pid_t) {
        let teardown: (oldHandle: AXFocusObserverHandle?, callback: (@Sendable () -> Void)?) = lock.withLock {
            guard state.observedPID == pid else { return (nil, nil) }
            let previous = state.observerHandle
            let wasSecure = state.isSecureFieldFocused
            state.observerHandle = nil
            state.observedPID = nil
            state.isSecureFieldFocused = false
            if wasSecure {
                state.lastSecureClearedAt = nowProvider()
            }
            state.generation &+= 1
            return (previous, wasSecure ? state.onSecureFocusEvent : nil)
        }
        teardown.oldHandle?.invalidate()
        teardown.callback?()
    }

    /// Re-verifies the live focused element asynchronously when a target app may have failed
    /// to emit a focus-blur notification after navigation or a click.
    func verifyFocusedElementIfNeeded(expectedGeneration: UInt64) {
        let shouldVerify: Bool = lock.withLock {
            state.isRunning && state.generation == expectedGeneration && state.isSecureFieldFocused
        }
        guard shouldVerify, backend.isAccessibilityTrusted() else { return }
        let isSecure = backend.isFocusedElementSecureTextField()
        applyObservedFocusState(isSecure, expectedGeneration: expectedGeneration, recordTransition: false)
    }

    func stop() {
        let oldHandle: AXFocusObserverHandle? = lock.withLock {
            let previous = state.observerHandle
            state.observerHandle = nil
            state.observedPID = nil
            state.isRunning = false
            state.isSecureFieldFocused = false
            state.lastSecureClearedAt = nil
            state.generation &+= 1
            return previous
        }
        oldHandle?.invalidate()
    }

    private func attachObserver(for pid: pid_t?, refreshQueue: DispatchQueue) {
        guard let pid = pid, backend.isAccessibilityTrusted() else { return }

        let expectedGeneration: UInt64? = lock.withLock {
            guard state.isRunning else { return nil }
            state.observedPID = pid
            return state.generation
        }
        guard let generation = expectedGeneration else { return }

        let handle = backend.observeFocusedElementChanges(pid: pid) { [weak self] isSecure in
            self?.handleNotificationFocusState(isSecure, expectedPID: pid)
        }

        if let handle = handle {
            let installed: Bool = lock.withLock {
                guard state.isRunning, state.observedPID == pid, state.generation == generation else {
                    return false
                }
                state.observerHandle = handle
                return true
            }
            if !installed {
                handle.invalidate()
                return
            }
        }

        refreshQueue.async { [weak self] in
            guard let self = self else { return }
            let stillCurrent: Bool = self.lock.withLock {
                self.state.isRunning && self.state.observedPID == pid && self.state.generation == generation
            }
            guard stillCurrent else { return }
            let isSecure = self.backend.isFocusedElementSecureTextField()
            self.applyObservedFocusState(isSecure, expectedGeneration: generation, recordTransition: true)
        }
    }

    private func handleNotificationFocusState(_ isSecure: Bool, expectedPID: pid_t) {
        let callback: (@Sendable () -> Void)? = lock.withLock {
            guard state.isRunning, state.observedPID == expectedPID else { return nil }
            let wasSecure = state.isSecureFieldFocused
            state.isSecureFieldFocused = isSecure
            state.generation &+= 1
            if isSecure {
                state.lastSecureClearedAt = nil
                return state.onSecureFocusEvent
            } else if wasSecure {
                state.lastSecureClearedAt = nowProvider()
                return state.onSecureFocusEvent
            }
            return nil
        }
        callback?()
    }

    private func applyObservedFocusState(
        _ isSecure: Bool,
        expectedGeneration: UInt64,
        recordTransition: Bool
    ) {
        let callback: (@Sendable () -> Void)? = lock.withLock {
            guard state.isRunning, state.generation == expectedGeneration else { return nil }
            let wasSecure = state.isSecureFieldFocused
            state.isSecureFieldFocused = isSecure
            if isSecure {
                state.lastSecureClearedAt = nil
                return state.onSecureFocusEvent
            } else if wasSecure {
                state.lastSecureClearedAt = recordTransition ? nowProvider() : nil
                return recordTransition ? state.onSecureFocusEvent : nil
            }
            return nil
        }
        callback?()
    }
}
