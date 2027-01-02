import CoreGraphics
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initial: Bool = false) {
        self.value = initial
    }

    var current: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private final class LockedHostBox: @unchecked Sendable {
    private let lock = NSLock()
    private var host: String?

    init(_ host: String? = nil) {
        self.host = host
    }

    var current: String? {
        get { lock.withLock { host } }
        set { lock.withLock { host = newValue } }
    }
}

private final class TypedStringLockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var currentTime: TimeInterval

    init(initial: TimeInterval) {
        self.currentTime = initial
    }

    var now: TimeInterval {
        lock.withLock { currentTime }
    }

    func advance(by delta: TimeInterval) {
        lock.withLock { currentTime += delta }
    }
}

private final class TypedStringMockAXFocusHandle: AXFocusObserverHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var invalidated = false
    private let onFocusChanged: @Sendable (Bool) -> Void

    init(onFocusChanged: @escaping @Sendable (Bool) -> Void) {
        self.onFocusChanged = onFocusChanged
    }

    var isInvalidated: Bool {
        lock.withLock { invalidated }
    }

    func emit(isSecure: Bool) {
        let shouldFire = lock.withLock { !invalidated }
        guard shouldFire else { return }
        onFocusChanged(isSecure)
    }

    func invalidate() {
        lock.withLock { invalidated = true }
    }
}

private final class TypedStringMockAXFocusBackend: AXFocusObserverBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _focusedElementIsSecure = false
    private var _secureCheckCount = 0
    private var handlesByPID: [pid_t: TypedStringMockAXFocusHandle] = [:]

    var focusedElementIsSecure: Bool {
        get { lock.withLock { _focusedElementIsSecure } }
        set { lock.withLock { _focusedElementIsSecure = newValue } }
    }

    var secureCheckCount: Int {
        lock.withLock { _secureCheckCount }
    }

    func latestHandle(for pid: pid_t) -> TypedStringMockAXFocusHandle? {
        lock.withLock { handlesByPID[pid] }
    }

    func isAccessibilityTrusted() -> Bool {
        true
    }

    func observeFocusedElementChanges(
        pid: pid_t,
        onFocusChanged: @escaping @Sendable (_ isSecure: Bool) -> Void
    ) -> AXFocusObserverHandle? {
        let handle = TypedStringMockAXFocusHandle(onFocusChanged: onFocusChanged)
        lock.withLock { handlesByPID[pid] = handle }
        return handle
    }

    func isFocusedElementSecureTextField() -> Bool {
        lock.withLock {
            _secureCheckCount += 1
            return _focusedElementIsSecure
        }
    }
}

private final class TypedStringMockTapHandle: EventTapHandle {
    let options: CGEventTapOptions
    let callback: (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?

    init(
        options: CGEventTapOptions,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) {
        self.options = options
        self.callback = callback
    }

    func setEnabled(_ enabled: Bool) {}

    func invalidate() {}

    @discardableResult
    func deliver(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        callback(type, event)
    }
}

private final class TypedStringMockTapBackend: EventTapBackend {
    var primaryTap: TypedStringMockTapHandle?

    func isAccessibilityTrusted() -> Bool {
        true
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        let handle = TypedStringMockTapHandle(options: options, callback: callback)
        if options == .defaultTap {
            primaryTap = handle
        }
        return handle
    }
}

final class TypedStringTriggerTests: XCTestCase {
    private func feedText(
        _ text: String,
        into recognizer: GlobalShortcutRecognizer,
        startTime: TimeInterval = 1_000.0,
        step: TimeInterval = 0.05
    ) {
        var now = startTime
        for ch in text {
            let str = String(ch)
            let key = keyCodeForCharacter(ch)
            let modifiers: ModifierFlags = ch.isUppercase ? [.shift] : []
            recognizer.handleTypedKey(Keystroke(key: key, modifiers: modifiers), characters: str, now: now)
            now += step
        }
    }

    private func keyCodeForCharacter(_ character: Character) -> KeyCode {
        switch character.lowercased() {
        case "a": return .a
        case "b": return .b
        case "c": return .c
        case "d": return .d
        case "e": return .e
        case "f": return .f
        case "g": return .g
        case "h": return .h
        case "i": return .i
        case "j": return .j
        case "k": return .k
        case "l": return .l
        case "m": return .m
        case "n": return .n
        case "o": return .o
        case "p": return .p
        case "q": return .q
        case "r": return .r
        case "s": return .s
        case "t": return .t
        case "u": return .u
        case "v": return .v
        case "w": return .w
        case "x": return .x
        case "y": return .y
        case "z": return .z
        case "/": return .slash
        case ";": return .semicolon
        case " ": return .space
        case "-": return .minus
        case ".": return .period
        default: return .a
        }
    }

    func testMacroBackwardCompatibleDecodingWithoutTypedStringTrigger() throws {
        let legacyID = UUID()
        let legacyJSON = """
            [
              {
                "id": "\(legacyID.uuidString)",
                "name": "Legacy Macro",
                "actions": [],
                "repeatCount": 1,
                "keyboardShortcutScope": { "global": {} },
                "shouldResizeWindowsBeforeActions": false,
                "shouldConvertAllClicksToCoordinate": false,
                "allowURLTrigger": false,
                "runLogs": []
              }
            ]
            """
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-legacy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try Data(legacyJSON.utf8).write(to: tempURL)

        let store = MacroStorePersistence(fileURL: tempURL)
        let loaded = try store.load()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].id, legacyID)
        XCTAssertNil(loaded[0].typedStringTrigger)
    }

    func testMacroRoundTripCodableWithTypedStringTriggerAndReferencedApps() throws {
        let trigger = TypedStringTrigger(
            keyword: "//sig",
            scope: .app(bundleID: "com.apple.mail", appName: "Mail"),
            isCaseSensitive: true,
            autoDelete: false
        )
        let macro = Macro(
            name: "Email Signature",
            actions: [MacroAction(kind: .typedText(text: "Best regards"))],
            typedStringTrigger: trigger
        )

        XCTAssertTrue(macro.referencedAppBundleIDs.contains("com.apple.mail"))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(macro)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Macro.self, from: data)
        XCTAssertEqual(decoded, macro)
        XCTAssertEqual(decoded.typedStringTrigger, trigger)
    }

    func testTypedStringTriggerValidationAndConflictDetection() {
        let existingGlobal = Macro(
            name: "Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let existingShort = Macro(
            name: "Short",
            typedStringTrigger: TypedStringTrigger(keyword: "sig", scope: .global)
        )
        let existingPrefix = Macro(
            name: "Prefix",
            typedStringTrigger: TypedStringTrigger(keyword: "//si", scope: .global)
        )

        // Fewer than 2 non-whitespace characters is invalid
        let tooShort = TypedStringTrigger(keyword: " a ", scope: .global)
        XCTAssertFalse(tooShort.isValid)
        XCTAssertEqual(
            TypedStringTriggerValidator.validate(tooShort, forMacroID: nil, against: []),
            [.tooShort(minimumNonWhitespace: 2)]
        )

        // Longer than 64 characters is invalid
        let tooLong = TypedStringTrigger(keyword: String(repeating: "a", count: 65), scope: .global)
        XCTAssertFalse(tooLong.isValid)
        XCTAssertEqual(
            TypedStringTriggerValidator.validate(tooLong, forMacroID: nil, against: []),
            [.tooLong(maximumLength: 64)]
        )

        // Exact duplicate in same scope (case-insensitive)
        let dup = TypedStringTriggerValidator.validate(
            TypedStringTrigger(keyword: "//SIG", scope: .global, isCaseSensitive: false),
            forMacroID: nil,
            against: [existingGlobal]
        )
        XCTAssertEqual(dup, [.duplicateMacro(macroName: "Signature", scopeName: "Everywhere")])

        // Same keyword in a different scope does not conflict
        let diffScope = TypedStringTriggerValidator.validate(
            TypedStringTrigger(
                keyword: "//sig",
                scope: .app(bundleID: "com.apple.Notes", appName: "Notes")
            ),
            forMacroID: nil,
            against: [existingGlobal]
        )
        XCTAssertTrue(diffScope.isEmpty)

        // Suffix overlap warning
        let suffixOverlap = TypedStringTriggerValidator.validate(
            TypedStringTrigger(keyword: "//sig", scope: .global),
            forMacroID: nil,
            against: [existingShort]
        )
        XCTAssertEqual(
            suffixOverlap,
            [.suffixConflict(macroName: "Short", otherKeyword: "sig", scopeName: "Everywhere")]
        )
        XCTAssertFalse(suffixOverlap[0].isSevere)

        // Prefix overlap warning
        let prefixOverlap = TypedStringTriggerValidator.validate(
            TypedStringTrigger(keyword: "//sig", scope: .global),
            forMacroID: nil,
            against: [existingPrefix]
        )
        XCTAssertEqual(
            prefixOverlap,
            [.prefixConflict(macroName: "Prefix", otherKeyword: "//si", scopeName: "Everywhere")]
        )
    }

    func testLongestSuffixMatchingAndCaseSensitivity() {
        let shortMacro = Macro(
            name: "Short Sig",
            typedStringTrigger: TypedStringTrigger(keyword: "sig", scope: .global)
        )
        let longMacro = Macro(
            name: "Full Sig",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let caseSensitiveMacro = Macro(
            name: "Case PR",
            typedStringTrigger: TypedStringTrigger(keyword: "//PR", scope: .global, isCaseSensitive: true)
        )

        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        recognizer.macros = [shortMacro, longMacro, caseSensitiveMacro]

        var triggeredNames: [String] = []
        recognizer.onMacroTriggered = { macro in
            triggeredNames.append(macro.name)
        }

        // Longest suffix ("//sig") wins over shorter suffix ("sig")
        feedText("hello //sig", into: recognizer, startTime: 100.0)
        XCTAssertEqual(triggeredNames, ["Full Sig"])

        // Case-sensitive trigger ignores lowercase
        feedText("//pr", into: recognizer, startTime: 102.0)
        XCTAssertEqual(triggeredNames, ["Full Sig"])

        // Case-sensitive trigger fires on exact case
        feedText("//PR", into: recognizer, startTime: 104.0)
        XCTAssertEqual(triggeredNames, ["Full Sig", "Case PR"])
    }

    func testBackspaceEditingInsideRollingBuffer() {
        let sigMacro = Macro(
            name: "Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        recognizer.macros = [sigMacro]

        var triggered: [Macro] = []
        recognizer.onMacroTriggered = { triggered.append($0) }

        // Type "//sx", hit backspace, then type "ig" -> matches "//sig"
        feedText("//sx", into: recognizer, startTime: 200.0)
        recognizer.handleTypedKey(Keystroke(key: .delete), characters: nil, now: 200.25)
        feedText("ig", into: recognizer, startTime: 200.30)

        XCTAssertEqual(triggered.map(\.id), [sigMacro.id])
    }

    func testScopePrecedenceWebsiteOverAppOverGlobal() {
        let hostBox = LockedHostBox("github.com")
        let browserCache = ActiveBrowserHostCache.makeForTesting(hostFetcher: { _ in hostBox.current })
        browserCache.updateActiveApplication(bundleID: "com.apple.Safari", refreshIfBrowser: false)

        let refreshFirst = expectation(description: "Refresh github.com host")
        browserCache.requestRefresh(for: "com.apple.Safari") { _ in
            refreshFirst.fulfill()
        }
        wait(for: [refreshFirst], timeout: 2.0)

        var activeApp: String? = "com.apple.Safari"
        let recognizer = GlobalShortcutRecognizer(
            browserHostCache: browserCache,
            activeAppBundleIDProvider: { activeApp }
        )

        let globalMacro = Macro(
            name: "Global PR",
            typedStringTrigger: TypedStringTrigger(keyword: "//pr", scope: .global)
        )
        let safariMacro = Macro(
            name: "Safari PR",
            typedStringTrigger: TypedStringTrigger(
                keyword: "//pr",
                scope: .app(bundleID: "com.apple.Safari", appName: "Safari")
            )
        )
        let githubMacro = Macro(
            name: "GitHub PR",
            typedStringTrigger: TypedStringTrigger(keyword: "//pr", scope: .website(host: "github.com"))
        )
        recognizer.macros = [globalMacro, safariMacro, githubMacro]

        var triggered: [String] = []
        recognizer.onMacroTriggered = { triggered.append($0.name) }

        // Website scope wins on github.com in Safari
        feedText("//pr", into: recognizer, startTime: 300.0)
        XCTAssertEqual(triggered, ["GitHub PR"])

        // Switch browser host to example.com -> App scope wins in Safari
        hostBox.current = "example.com"
        let refreshSecond = expectation(description: "Refresh example.com host")
        browserCache.requestRefresh(for: "com.apple.Safari") { _ in
            refreshSecond.fulfill()
        }
        wait(for: [refreshSecond], timeout: 2.0)

        feedText("//pr", into: recognizer, startTime: 302.0)
        XCTAssertEqual(triggered, ["GitHub PR", "Safari PR"])

        // Switch app to Notes -> Global scope wins
        activeApp = "com.apple.Notes"
        feedText("//pr", into: recognizer, startTime: 304.0)
        XCTAssertEqual(triggered, ["GitHub PR", "Safari PR", "Global PR"])
    }

    func testTiedTypedStringMatchesRouteToConflictCallbackAndAllocator() {
        let first = Macro(
            name: "Alpha Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let second = Macro(
            name: "Beta Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )

        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        recognizer.macros = [first, second]

        var conflictMacros: [Macro] = []
        var directCount = 0
        recognizer.onMacroTriggered = { _ in directCount += 1 }
        recognizer.onMacroConflictTriggered = { conflictMacros = $0 }

        feedText("//sig", into: recognizer, startTime: 400.0)

        XCTAssertEqual(directCount, 0)
        XCTAssertEqual(conflictMacros.map(\.id), [first.id, second.id])
        XCTAssertEqual(recognizer.lastMatchedTypedStringTrigger?.keyword, "//sig")

        let entries = ConflictPaletteAllocator.assignTriggerKeys(to: conflictMacros)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].triggerKey, "A")
        XCTAssertEqual(entries[1].triggerKey, "B")
    }

    func testSecureFieldSuppressionUsesEventDrivenMonitorWithoutPerKeystrokeAXIPC() throws {
        let clock = TypedStringLockedClock(initial: 1_000.0)
        let isSecureEventInput = LockedFlag(false)
        let axBackend = TypedStringMockAXFocusBackend()
        let focusMonitor = SecureFieldFocusMonitor(
            backend: axBackend,
            postSecureTransitionWindow: 0.15,
            nowProvider: { clock.now }
        )
        let focusQueue = DispatchQueue(label: "test.typedString.secureFocus")
        let sigMacro = Macro(
            name: "Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let recognizer = GlobalShortcutRecognizer(
            activeAppBundleIDProvider: { nil },
            secureFocusMonitor: focusMonitor,
            isSecureEventInputEnabled: { isSecureEventInput.current },
            secureFocusQueue: focusQueue
        )
        recognizer.macros = [sigMacro]

        focusMonitor.updateFrontmostApplication(pid: 4242, refreshQueue: focusQueue)
        focusQueue.sync {}
        let handle = try XCTUnwrap(axBackend.latestHandle(for: 4242))

        var triggeredCount = 0
        recognizer.onMacroTriggered = { _ in triggeredCount += 1 }

        // 1. Typing in a normal field performs zero per-keystroke AX IPC inside handleTypedKey.
        let checksBeforeTyping = axBackend.secureCheckCount
        feedText("//si", into: recognizer, startTime: 500.0)
        XCTAssertEqual(axBackend.secureCheckCount, checksBeforeTyping)

        // 2. Programmatic password focus (modal/JS focus without Tab, click, or app switch)
        //    clears the rolling buffer immediately via onSecureFocusEvent, even with no keystroke
        //    typed while inside the password field.
        handle.emit(isSecure: true)
        handle.emit(isSecure: false)
        clock.advance(by: 0.20)
        feedText("g", into: recognizer, startTime: 500.5)
        XCTAssertEqual(triggeredCount, 0)
        XCTAssertEqual(axBackend.secureCheckCount, checksBeforeTyping)

        // 3. Keystrokes typed while focused on a secure field or within the post-secure transition
        //    window are dropped synchronously without triggering or calling AX IPC.
        feedText("//si", into: recognizer, startTime: 501.0)
        handle.emit(isSecure: true)
        feedText("g", into: recognizer, startTime: 501.3)
        handle.emit(isSecure: false)
        clock.advance(by: 0.05)
        feedText("//sig", into: recognizer, startTime: 501.4)
        XCTAssertEqual(triggeredCount, 0)
        XCTAssertEqual(axBackend.secureCheckCount, checksBeforeTyping)

        // 4. Carbon IsSecureEventInputEnabled() guard clears the buffer and drops keystrokes.
        clock.advance(by: 0.20)
        feedText("//si", into: recognizer, startTime: 502.0)
        isSecureEventInput.current = true
        feedText("g", into: recognizer, startTime: 502.3)
        isSecureEventInput.current = false
        feedText("g", into: recognizer, startTime: 502.5)
        XCTAssertEqual(triggeredCount, 0)

        // 5. Typing full trigger outside secure field fires normally with zero per-keystroke AX IPC.
        feedText("//sig", into: recognizer, startTime: 503.0)
        XCTAssertEqual(triggeredCount, 1)
        XCTAssertEqual(axBackend.secureCheckCount, checksBeforeTyping)
    }

    func testSecureFocusSelfHealsOnTabAndPrimaryMouseDownWhenBlurNotificationMissed() throws {
        let clock = TypedStringLockedClock(initial: 2_000.0)
        let axBackend = TypedStringMockAXFocusBackend()
        let focusMonitor = SecureFieldFocusMonitor(
            backend: axBackend,
            postSecureTransitionWindow: 0.15,
            nowProvider: { clock.now }
        )
        let focusQueue = DispatchQueue(label: "test.typedString.selfHeal")
        let sigMacro = Macro(
            name: "Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let recognizer = GlobalShortcutRecognizer(
            activeAppBundleIDProvider: { nil },
            secureFocusMonitor: focusMonitor,
            isSecureEventInputEnabled: { false },
            secureFocusQueue: focusQueue
        )
        recognizer.macros = [sigMacro]

        focusMonitor.updateFrontmostApplication(pid: 5150, refreshQueue: focusQueue)
        focusQueue.sync {}
        let handle = try XCTUnwrap(axBackend.latestHandle(for: 5150))

        var triggeredCount = 0
        recognizer.onMacroTriggered = { _ in triggeredCount += 1 }

        // 1. Enter password field, then move away without an AX blur notification; Tab self-heals.
        handle.emit(isSecure: true)
        axBackend.focusedElementIsSecure = false
        recognizer.handleTypedKey(Keystroke(key: .tab), characters: "\t", now: 510.0)
        focusQueue.sync {}
        XCTAssertFalse(focusMonitor.isSecureFieldFocused)

        feedText("//sig", into: recognizer, startTime: 510.2)
        XCTAssertEqual(triggeredCount, 1)

        // 2. Enter password field again without blur notification; primary mouse click self-heals.
        handle.emit(isSecure: true)
        axBackend.focusedElementIsSecure = false
        recognizer.handlePrimaryMouseDown()
        focusQueue.sync {}
        XCTAssertFalse(focusMonitor.isSecureFieldFocused)

        feedText("//sig", into: recognizer, startTime: 511.0)
        XCTAssertEqual(triggeredCount, 2)
    }

    func testBufferClearsOnAppSwitchMouseClickNavigationModifiersSuppressionAndIdleTimeout() {
        let sigMacro = Macro(
            name: "Signature",
            typedStringTrigger: TypedStringTrigger(keyword: "//sig", scope: .global)
        )
        let recognizer = GlobalShortcutRecognizer(
            activeAppBundleIDProvider: { nil },
            typedStringIdleTimeout: 1.0
        )
        recognizer.macros = [sigMacro]

        var triggeredCount = 0
        recognizer.onMacroTriggered = { _ in triggeredCount += 1 }

        // 1. Frontmost app switch clears buffer
        recognizer.updateCachedFrontmostBundleID("com.apple.Notes")
        feedText("//si", into: recognizer, startTime: 600.0)
        recognizer.updateCachedFrontmostBundleID("com.apple.Safari")
        feedText("g", into: recognizer, startTime: 600.3)
        XCTAssertEqual(triggeredCount, 0)

        // 2. Mouse click clears buffer
        feedText("//si", into: recognizer, startTime: 610.0)
        recognizer.clearTypedStringBuffer()
        feedText("g", into: recognizer, startTime: 610.3)
        XCTAssertEqual(triggeredCount, 0)

        // 3. Navigation key clears buffer
        feedText("//si", into: recognizer, startTime: 620.0)
        recognizer.handleTypedKey(Keystroke(key: .leftArrow), characters: nil, now: 620.25)
        feedText("g", into: recognizer, startTime: 620.3)
        XCTAssertEqual(triggeredCount, 0)

        // 4. Non-shift modifier chord clears buffer
        feedText("//si", into: recognizer, startTime: 630.0)
        recognizer.handleTypedKey(Keystroke(key: .c, modifiers: [.command]), characters: "c", now: 630.25)
        feedText("g", into: recognizer, startTime: 630.3)
        XCTAssertEqual(triggeredCount, 0)

        // 5. suppressMacroTriggers clears buffer
        feedText("//si", into: recognizer, startTime: 640.0)
        recognizer.suppressMacroTriggers = true
        recognizer.suppressMacroTriggers = false
        feedText("g", into: recognizer, startTime: 640.3)
        XCTAssertEqual(triggeredCount, 0)

        // 6. Idle timeout clears buffer
        feedText("//si", into: recognizer, startTime: 650.0)
        feedText("g", into: recognizer, startTime: 652.0)
        XCTAssertEqual(triggeredCount, 0)

        // Control check: uninterrupted trigger within idle window fires
        feedText("//sig", into: recognizer, startTime: 660.0)
        XCTAssertEqual(triggeredCount, 1)
    }

    func testRollingBufferCappedAtMaxConfiguredTriggerLength() {
        let maxKeyword = String(repeating: "a", count: TypedStringTrigger.maxLength)
        let macro = Macro(
            name: "Max Length",
            typedStringTrigger: TypedStringTrigger(keyword: maxKeyword, scope: .global)
        )
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        recognizer.macros = [macro]

        var triggeredCount = 0
        recognizer.onMacroTriggered = { _ in triggeredCount += 1 }

        let noise = String(repeating: "b", count: 80)
        feedText(noise + maxKeyword, into: recognizer, startTime: 700.0, step: 0.01)
        XCTAssertEqual(triggeredCount, 1)
    }

    func testSystemEventMonitorForwardsNonAutorepeatKeyDownAndNotifiesOnSecureInputAndMouseDown() throws {
        let backend = TypedStringMockTapBackend()
        let isSecureInput = LockedFlag(false)
        let monitor = SystemEventMonitor(
            backend: backend,
            isSecureEventInputEnabled: { isSecureInput.current }
        )

        var observedChars: [String?] = []
        var secureNotificationCount = 0
        var mouseDownCount = 0

        monitor.typedStringKeyObserver = { _, chars, _ in
            observedChars.append(chars)
        }
        monitor.onSecureInputKeyDown = {
            secureNotificationCount += 1
        }
        monitor.primaryMouseDownObserver = {
            mouseDownCount += 1
        }

        XCTAssertTrue(monitor.start())
        let tap = try XCTUnwrap(backend.primaryTap)

        // Non-autorepeat keyDown is forwarded
        let keyEvent = try XCTUnwrap(
            CGEvent(keyboardEventSource: nil, virtualKey: KeyCode.s.virtualKeyCode, keyDown: true)
        )
        var sChar: UniChar = 0x0073  // 's'
        keyEvent.keyboardSetUnicodeString(stringLength: 1, unicodeString: &sChar)
        _ = tap.deliver(type: .keyDown, event: keyEvent)
        XCTAssertEqual(observedChars, ["s"])

        // Autorepeat keyDown is ignored
        keyEvent.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        _ = tap.deliver(type: .keyDown, event: keyEvent)
        XCTAssertEqual(observedChars, ["s"])

        // Secure event input triggers onSecureInputKeyDown without forwarding characters
        keyEvent.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        isSecureInput.current = true
        _ = tap.deliver(type: .keyDown, event: keyEvent)
        XCTAssertEqual(observedChars, ["s"])
        XCTAssertEqual(secureNotificationCount, 1)

        // Mouse down notifies primaryMouseDownObserver
        let mouseEvent = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil,
                mouseType: .leftMouseDown,
                mouseCursorPosition: CGPoint(x: 10, y: 10),
                mouseButton: .left
            )
        )
        _ = tap.deliver(type: .leftMouseDown, event: mouseEvent)
        XCTAssertEqual(mouseDownCount, 1)
    }
}
