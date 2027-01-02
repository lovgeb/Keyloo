import AppKit
import Combine
import CoreGraphics
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class FailingTapBackend: EventTapBackend {
    func isAccessibilityTrusted() -> Bool {
        true
    }

    func createTap(
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: @escaping (_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>?
    ) -> EventTapHandle? {
        nil
    }
}

private final class MockExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var recorded: [MacroActionKind] = []

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() { throw MacroRunnerError.aborted }
        lock.withLock {
            recorded.append(action.kind)
        }
    }
}

final class MacroRunnerTests: XCTestCase {
    @MainActor
    func testExecutesSequenceAndRepeatCount() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Repeat Test",
            actions: [
                MacroAction(kind: .typedText(text: "A")),
                MacroAction(kind: .systemKeystroke(Keystroke(key: .return)))
            ],
            repeatCount: 3
        )

        let log = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertTrue(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.executedActionCount, 6)
        XCTAssertEqual(mock.recorded.count, 6)
    }

    @MainActor
    func testDetectsRecursiveMacroCycle() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let idA = UUID()
        let idB = UUID()
        let macroA = Macro(id: idA, name: "A", actions: [MacroAction(kind: .executeMacro(macroID: idB))])
        let macroB = Macro(id: idB, name: "B", actions: [MacroAction(kind: .executeMacro(macroID: idA))])

        let log = await runner.run(macro: macroA, allMacros: [macroA, macroB])
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertTrue(log.errorMessage?.contains("recursion") == true)
    }

    @MainActor
    func testCyborgWaitPausesAndResumes() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Cyborg",
            actions: [
                MacroAction(kind: .typedText(text: "Before")),
                MacroAction(kind: .cyborgWait(prompt: "Check result", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "After"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.cyborgPrompt, "Check result")
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before")])

        runner.resumeCyborgWait()
        let log = await task.value
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before"), .typedText(text: "After")])
    }

    @MainActor
    func testCyborgWaitAbortsCleanly() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Abortable",
            actions: [
                MacroAction(kind: .cyborgWait(prompt: "Stop me", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "Never"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        runner.abort()

        let log = await task.value
        XCTAssertFalse(log.succeeded)
        XCTAssertTrue(log.aborted)
        XCTAssertTrue(mock.recorded.isEmpty)
    }

    @MainActor
    func testCyborgWaitWithContinueOnEnterFalse() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Manual Continue",
            actions: [
                MacroAction(kind: .typedText(text: "Before")),
                MacroAction(kind: .cyborgWait(prompt: "Type multi-line notes", continueOnEnter: false)),
                MacroAction(kind: .typedText(text: "After"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertFalse(runner.cyborgContinueOnEnter)
        XCTAssertEqual(runner.cyborgPrompt, "Type multi-line notes")
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before")])

        runner.resumeCyborgWait()
        let log = await task.value
        XCTAssertTrue(log.succeeded)
        XCTAssertFalse(runner.isWaitingForCyborg)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Before"), .typedText(text: "After")])
    }

    @MainActor
    func testSequentialCyborgWaitsUpdateContinueOnEnterBeforeWaitingFlag() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        var observedWaits: [(prompt: String, continueOnEnter: Bool)] = []
        var cancellables = Set<AnyCancellable>()
        runner.$isWaitingForCyborg
            .sink { isWaiting in
                if isWaiting {
                    observedWaits.append((prompt: runner.cyborgPrompt, continueOnEnter: runner.cyborgContinueOnEnter))
                }
            }
            .store(in: &cancellables)

        let macro = Macro(
            name: "Sequential Cyborg Waits",
            actions: [
                MacroAction(kind: .cyborgWait(prompt: "First", continueOnEnter: true)),
                MacroAction(kind: .cyborgWait(prompt: "Second", continueOnEnter: false)),
                MacroAction(kind: .typedText(text: "Done"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        for _ in 0..<40 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.cyborgPrompt, "First")
        XCTAssertTrue(runner.cyborgContinueOnEnter)

        runner.resumeCyborgWait()

        for _ in 0..<40 where !(runner.isWaitingForCyborg && runner.cyborgPrompt == "Second") {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.cyborgPrompt, "Second")
        XCTAssertFalse(runner.cyborgContinueOnEnter)

        runner.resumeCyborgWait()
        let log = await task.value
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Done")])
        XCTAssertEqual(observedWaits.count, 2)
        XCTAssertEqual(observedWaits.first?.prompt, "First")
        XCTAssertEqual(observedWaits.first?.continueOnEnter, true)
        XCTAssertEqual(observedWaits.last?.prompt, "Second")
        XCTAssertEqual(observedWaits.last?.continueOnEnter, false)
    }

    func testGlobalShortcutRecognizerPassesThroughReturnWhenCyborgEnterDisabled() {
        let recognizer = GlobalShortcutRecognizer(activeAppBundleIDProvider: { nil })
        var continueCount = 0
        recognizer.onCyborgEnterPressed = { continueCount += 1 }

        recognizer.isWaitingForCyborg = true
        recognizer.isWaitingForCyborgEnter = false
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .keypadEnter)))
        XCTAssertEqual(continueCount, 0)

        recognizer.isWaitingForCyborgEnter = true
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .keypadEnter)))
        XCTAssertEqual(continueCount, 2)
    }

    @MainActor
    func testAppStateGatesCyborgEnterInterceptionAcrossSequentialWaits() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-cyborg-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

        let suiteName = "app.keyloo.cyborg.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            runner: runner
        )
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let macro = Macro(
            name: "Gated Return Flow",
            actions: [
                MacroAction(kind: .cyborgWait(prompt: "Enter OK", continueOnEnter: true)),
                MacroAction(kind: .cyborgWait(prompt: "Manual only", continueOnEnter: false)),
                MacroAction(kind: .typedText(text: "Finished"))
            ]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }

        let recognizer = appState.shortcutRecognizer
        for _ in 0..<40 where !(runner.isWaitingForCyborg && recognizer.isWaitingForCyborgEnter) {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(recognizer.isWaitingForCyborg)
        XCTAssertTrue(recognizer.isWaitingForCyborgEnter)
        XCTAssertTrue(recognizer.handleKeystroke(Keystroke(key: .return)))

        for _ in 0..<40 where !(runner.isWaitingForCyborg && runner.cyborgPrompt == "Manual only") {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        for _ in 0..<40 where !(recognizer.isWaitingForCyborg && !recognizer.isWaitingForCyborgEnter) {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(recognizer.isWaitingForCyborg)
        XCTAssertFalse(recognizer.isWaitingForCyborgEnter)
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .return)))
        XCTAssertFalse(recognizer.handleKeystroke(Keystroke(key: .keypadEnter)))
        XCTAssertTrue(runner.isWaitingForCyborg)

        XCTAssertTrue(recognizer.handleKeystroke(appState.preferences.cyborgContinueHotkey))
        let log = await task.value
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Finished")])
    }

    func testFloatingHUDPanelVisibilityAndPositionResetRules() {
        let primaryScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let externalScreen = NSRect(x: 1440, y: 0, width: 1920, height: 1080)

        let draggedOnPrimary = NSRect(x: 220, y: 340, width: 320, height: 72)
        let draggedOnExternal = NSRect(x: 1800, y: 600, width: 320, height: 72)
        let partiallyVisible = NSRect(x: 1400, y: 300, width: 320, height: 72)
        let touchingEdgeOnly = NSRect(x: 1440, y: 300, width: 320, height: 72)

        // First presentation always positions near top-center
        XCTAssertTrue(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: false,
                frame: draggedOnPrimary,
                visibleFrames: [primaryScreen]
            )
        )

        // Subsequent transitions preserve a valid user-dragged frame on screen
        XCTAssertTrue(FloatingHUDPanel.isFrameVisible(draggedOnPrimary, on: [primaryScreen]))
        XCTAssertFalse(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: draggedOnPrimary,
                visibleFrames: [primaryScreen]
            )
        )
        XCTAssertTrue(FloatingHUDPanel.isFrameVisible(partiallyVisible, on: [primaryScreen]))
        XCTAssertFalse(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: partiallyVisible,
                visibleFrames: [primaryScreen]
            )
        )

        // Dragged frame on external display stays put while connected, resets when disconnected
        XCTAssertTrue(FloatingHUDPanel.isFrameVisible(draggedOnExternal, on: [primaryScreen, externalScreen]))
        XCTAssertFalse(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: draggedOnExternal,
                visibleFrames: [primaryScreen, externalScreen]
            )
        )
        XCTAssertFalse(FloatingHUDPanel.isFrameVisible(draggedOnExternal, on: [primaryScreen]))
        XCTAssertTrue(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: draggedOnExternal,
                visibleFrames: [primaryScreen]
            )
        )

        // Edge-only contact or empty screen list requires repositioning
        XCTAssertFalse(FloatingHUDPanel.isFrameVisible(touchingEdgeOnly, on: [primaryScreen]))
        XCTAssertTrue(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: touchingEdgeOnly,
                visibleFrames: [primaryScreen]
            )
        )
        XCTAssertFalse(FloatingHUDPanel.isFrameVisible(draggedOnPrimary, on: []))
        XCTAssertTrue(
            FloatingHUDPanel.shouldPositionNearTopCenter(
                hasPositioned: true,
                frame: draggedOnPrimary,
                visibleFrames: []
            )
        )
    }

    @MainActor
    func testRunnerHandlesDuplicateMacroIDsWithoutCrashing() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let sharedID = UUID()
        let first = Macro(id: sharedID, name: "First", actions: [MacroAction(kind: .typedText(text: "A"))])
        let second = Macro(id: sharedID, name: "Duplicate", actions: [MacroAction(kind: .typedText(text: "B"))])

        let log = await runner.run(macro: first, allMacros: [first, second])
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "A")])
    }

    @MainActor
    func testRunnerClampsIntMaxRepeatCount() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let macro = Macro(
            name: "Huge Repeat",
            actions: [MacroAction(kind: .typedText(text: "x"))],
            repeatCount: 1
        )

        let log = await runner.run(macro: macro, repeatCount: Int.max, allMacros: [macro])
        XCTAssertTrue(log.succeeded)
        XCTAssertEqual(log.executedActionCount, MacroLimits.maxRepeatCount)
    }

    func testWaitDurationClampingHandlesExtremeAndNonFiniteValues() {
        XCTAssertEqual(MacroLimits.clampWaitSeconds(1e300), MacroLimits.maxWaitSeconds)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(.infinity), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(-.infinity), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(.nan), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(-5.0), 0)
        XCTAssertEqual(MacroLimits.clampWaitSeconds(2.5), 2.5)
    }

    @MainActor
    func testRunnerStopsExponentialAcyclicDAGAtActionBudget() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        // Acyclic 15-level binary DAG: level i calls level i+1 twice (~32,768 leaf actions without budget).
        // Depth 15 stays within maxNestingDepth (16) so it deterministically hits maxTotalExecutedActions (10,000).
        let ids = (0..<15).map { _ in UUID() }
        var macros: [Macro] = []
        for i in 0..<14 {
            macros.append(
                Macro(
                    id: ids[i],
                    name: "Node \(i)",
                    actions: [
                        MacroAction(kind: .executeMacro(macroID: ids[i + 1])),
                        MacroAction(kind: .executeMacro(macroID: ids[i + 1]))
                    ]
                )
            )
        }
        macros.append(
            Macro(
                id: ids[14],
                name: "Leaf",
                actions: [MacroAction(kind: .typedText(text: "leaf"))]
            )
        )

        let log = await runner.run(macro: macros[0], allMacros: macros)
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.executedActionCount, MacroLimits.maxTotalExecutedActions)
        XCTAssertTrue(log.errorMessage?.contains("maximum limit") == true)
    }

    @MainActor
    func testRunnerStopsWhenExceedingMaxNestingDepth() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let chainCount = MacroLimits.maxNestingDepth + 2
        let ids = (0..<chainCount).map { _ in UUID() }
        var macros: [Macro] = []
        for i in 0..<(chainCount - 1) {
            macros.append(
                Macro(
                    id: ids[i],
                    name: "Chain \(i)",
                    actions: [MacroAction(kind: .executeMacro(macroID: ids[i + 1]))]
                )
            )
        }
        macros.append(
            Macro(
                id: ids[chainCount - 1],
                name: "Tail",
                actions: [MacroAction(kind: .typedText(text: "done"))]
            )
        )

        let log = await runner.run(macro: macros[0], allMacros: macros)
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertTrue(log.errorMessage?.contains("maximum nested macro depth") == true)
    }

    // MARK: - LiveMacroActionExecutor Readiness Polling Tests

    private final class VirtualClock: @unchecked Sendable {
        private let lock = NSLock()
        private var currentTime: TimeInterval = 0
        private(set) var sleepCalls: [TimeInterval] = []

        func now() -> TimeInterval {
            lock.withLock { currentTime }
        }

        func sleep(_ seconds: TimeInterval) {
            lock.withLock {
                sleepCalls.append(seconds)
                currentTime += max(0, seconds)
            }
        }
    }

    private final class AtomicBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: Value

        init(_ initial: Value) {
            self.storage = initial
        }

        var value: Value {
            get { lock.withLock { storage } }
            set { lock.withLock { storage = newValue } }
        }

        @discardableResult
        func modify<R>(_ transform: (inout Value) -> R) -> R {
            lock.withLock { transform(&storage) }
        }
    }

    private func makeTestDependencies(clock: VirtualClock) -> LiveMacroActionExecutor.Dependencies {
        LiveMacroActionExecutor.Dependencies(
            isAccessibilityTrusted: { true },
            now: { clock.now() },
            sleep: { seconds in
                clock.sleep(seconds)
            },
            targetPID: { _ in 4242 },
            menuBarTargetPID: { _ in 4242 },
            frontWindowFrame: { _ in CGRect(x: 100, y: 100, width: 800, height: 600) },
            resizeFrontWindow: { _, _ in },
            resolveElementClick: { _, _, _, _, _, _ in .notFound },
            postMouseClick: { _, _, _, _ in },
            postKeystroke: { _ in },
            clickMenuItem: { _, _ in false },
            clickMenuBarStatusItem: { _, _ in false },
            clickDockItem: { _ in false },
            activateOrLaunchApp: { _ in
                LiveMacroActionExecutor.AppActivationHandle(pid: 4242, isColdLaunch: false)
            },
            isAppFrontmost: { _ in true },
            enableEnhancedAX: { _ in }
        )
    }

    func testElementClickPollsUntilElementAppearsWithoutCoordinateFallback() async throws {
        let clock = VirtualClock()
        let attempts = AtomicBox(0)
        let mouseClicks = AtomicBox<[CGPoint]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.resolveElementClick = { _, _, _, _, _, _ in
            let current = attempts.modify { count -> Int in
                count += 1
                return count
            }
            return current >= 3 ? .pressed : .notFound
        }
        deps.postMouseClick = { point, _, _, _ in
            mouseClicks.modify { $0.append(point) }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                elementTimeout: 1.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.10,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let action = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: RelativePoint(x: 200, y: 100),
                screenPoint: CodablePoint(x: 10, y: 10),
                originalWindowSize: nil
            )
        )

        try await executor.execute(action: action, in: Macro(name: "Test"), isAborted: { false })
        XCTAssertEqual(attempts.value, 3)
        XCTAssertTrue(mouseClicks.value.isEmpty, "Should press semantic element instead of falling back to coordinates")
        XCTAssertFalse(clock.sleepCalls.isEmpty)
    }

    func testElementClickFallsBackToWindowRelativeAfterTimeout() async throws {
        let clock = VirtualClock()
        let attempts = AtomicBox(0)
        let mouseClicks = AtomicBox<[CGPoint]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.frontWindowFrame = { _ in CGRect(x: 100, y: 200, width: 400, height: 200) }
        deps.resolveElementClick = { _, _, _, _, _, _ in
            attempts.modify { $0 += 1 }
            return .notFound
        }
        deps.postMouseClick = { point, _, _, _ in
            mouseClicks.modify { $0.append(point) }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                elementTimeout: 0.25,
                initialPollInterval: 0.05,
                maxPollInterval: 0.10,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let action = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Missing"),
                windowRelative: RelativePoint(x: 200, y: 100),
                screenPoint: CodablePoint(x: 10, y: 10),
                originalWindowSize: nil
            )
        )

        try await executor.execute(action: action, in: Macro(name: "Fallback"), isAborted: { false })
        XCTAssertGreaterThan(attempts.value, 1)
        XCTAssertEqual(mouseClicks.value, [CGPoint(x: 300, y: 300)])
    }

    func testElementClickAbortsMidReadinessWaitWithoutClickingFallback() async {
        let clock = VirtualClock()
        let aborted = AtomicBox(false)
        let attempts = AtomicBox(0)
        let mouseClicks = AtomicBox<[CGPoint]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.resolveElementClick = { _, _, _, _, _, _ in
            let count = attempts.modify { value -> Int in
                value += 1
                return value
            }
            if count == 2 {
                aborted.value = true
            }
            return .notFound
        }
        deps.postMouseClick = { point, _, _, _ in
            mouseClicks.modify { $0.append(point) }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                elementTimeout: 2.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.05,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let action = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Delayed"),
                windowRelative: RelativePoint(x: 200, y: 100),
                screenPoint: CodablePoint(x: 10, y: 10),
                originalWindowSize: nil
            )
        )

        do {
            try await executor.execute(action: action, in: Macro(name: "Abort"), isAborted: { aborted.value })
            XCTFail("Expected MacroRunnerError.aborted")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .aborted)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(attempts.value, 2)
        XCTAssertTrue(mouseClicks.value.isEmpty, "Aborted wait must never click fallback coordinates")
    }

    func testMenuAndDockClicksRetryUntilReady() async throws {
        let clock = VirtualClock()
        let menuAttempts = AtomicBox(0)
        let statusAttempts = AtomicBox(0)
        let dockAttempts = AtomicBox(0)

        var deps = makeTestDependencies(clock: clock)
        deps.clickMenuItem = { _, _ in
            menuAttempts.modify {
                $0 += 1
                return $0 >= 3
            }
        }
        deps.clickMenuBarStatusItem = { _, _ in
            statusAttempts.modify {
                $0 += 1
                return $0 >= 2
            }
        }
        deps.clickDockItem = { _ in
            dockAttempts.modify {
                $0 += 1
                return $0 >= 3
            }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                menuTimeout: 1.0,
                dockTimeout: 1.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.08,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let macro = Macro(name: "Menus")
        try await executor.execute(
            action: MacroAction(kind: .menuItemClick(menuPath: ["File", "Export"])),
            in: macro,
            isAborted: { false }
        )
        try await executor.execute(
            action: MacroAction(kind: .menuBarItemSelect(itemTitle: "Wi-Fi", menuPath: [])),
            in: macro,
            isAborted: { false }
        )
        try await executor.execute(
            action: MacroAction(kind: .dockItemClick(itemName: "Safari", targetBundleID: nil)),
            in: macro,
            isAborted: { false }
        )

        XCTAssertEqual(menuAttempts.value, 3)
        XCTAssertEqual(statusAttempts.value, 2)
        XCTAssertEqual(dockAttempts.value, 3)
    }

    func testActivateAppPollsFrontmostWindowAndEnablesEnhancedAX() async throws {
        let clock = VirtualClock()
        let frontmostChecks = AtomicBox(0)
        let windowChecks = AtomicBox(0)
        let enhancedAXCalls = AtomicBox<[String]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.isAppFrontmost = { _ in
            frontmostChecks.modify {
                $0 += 1
                return $0 >= 2
            }
        }
        deps.frontWindowFrame = { _ in
            let attempt = windowChecks.modify {
                $0 += 1
                return $0
            }
            return attempt >= 2 ? CGRect(x: 0, y: 0, width: 1200, height: 800) : nil
        }
        deps.enableEnhancedAX = { app in
            enhancedAXCalls.modify { $0.append(app.bundleID) }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                appActivationTimeout: 1.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.08,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let electronApp = AppReference(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code")
        try await executor.execute(
            action: MacroAction(kind: .activateApp(app: electronApp, windowTitle: nil)),
            in: Macro(name: "Activate"),
            isAborted: { false }
        )

        XCTAssertEqual(frontmostChecks.value, 3)
        XCTAssertEqual(windowChecks.value, 2)
        XCTAssertEqual(enhancedAXCalls.value, ["com.microsoft.VSCode"])
    }

    func testActivateAppDegradesGracefullyWithoutAccessibilityPermission() async throws {
        let clock = VirtualClock()
        let windowChecks = AtomicBox(0)

        var deps = makeTestDependencies(clock: clock)
        deps.isAccessibilityTrusted = { false }
        deps.isAppFrontmost = { _ in true }
        deps.frontWindowFrame = { _ in
            windowChecks.modify { $0 += 1 }
            return nil
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                appActivationTimeout: 2.0,
                initialPollInterval: 0.05,
                maxPollInterval: 0.10,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let app = AppReference(bundleID: "com.apple.TextEdit", name: "TextEdit")
        try await executor.execute(
            action: MacroAction(kind: .activateApp(app: app, windowTitle: nil)),
            in: Macro(name: "Activate No AX"),
            isAborted: { false }
        )

        XCTAssertEqual(windowChecks.value, 0, "Should not poll AX window frame when AX permission is missing")
        XCTAssertTrue(clock.sleepCalls.isEmpty)
    }

    func testWindowResizeWaitsForFrameConvergenceBeforeWindowRelativeClick() async throws {
        let clock = VirtualClock()
        let resizedTo = AtomicBox<CGSize?>(nil)
        let frameReadCount = AtomicBox(0)
        let mouseClicks = AtomicBox<[CGPoint]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.resizeFrontWindow = { _, size in
            resizedTo.value = size
        }
        deps.frontWindowFrame = { _ in
            let count = frameReadCount.modify {
                $0 += 1
                return $0
            }
            if count < 3 {
                return CGRect(x: 0, y: 0, width: 500, height: 400)
            }
            return CGRect(x: 50, y: 100, width: 1000, height: 800)
        }
        deps.postMouseClick = { point, _, _, _ in
            mouseClicks.modify { $0.append(point) }
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                windowResizeSettleTimeout: 0.6,
                windowResizeTolerance: 2.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.08,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let macro = Macro(name: "Resize Click", shouldResizeWindowsBeforeActions: true)
        let action = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .windowRelative,
                elementTarget: nil,
                windowRelative: RelativePoint(x: 100, y: 50, baseCorner: .bottomRight),
                screenPoint: nil,
                originalWindowSize: CodableSize(width: 1000, height: 800)
            )
        )

        try await executor.execute(action: action, in: macro, isAborted: { false })
        XCTAssertEqual(resizedTo.value, CGSize(width: 1000, height: 800))
        XCTAssertGreaterThanOrEqual(frameReadCount.value, 4)
        XCTAssertEqual(mouseClicks.value, [CGPoint(x: 950, y: 850)])
    }

    // MARK: - LiveMacroActionExecutor Pasteboard Preservation Tests

    func testCustomTextPastePreservesRichClipboardAndTagsTransientDuringPaste() async throws {
        let clock = VirtualClock()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let rtfData = Data("{\\rtf1\\ansi Rich \\b Text\\b0}".utf8)
        let pngData = Data([0x89, 0x50, 0x4E, 0x47])
        let originalItem = NSPasteboardItem()
        originalItem.setData(rtfData, forType: .rtf)
        originalItem.setData(pngData, forType: .png)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([originalItem]))

        let sawTransientAtKeystroke = AtomicBox(false)
        let pastedTextAtKeystroke = AtomicBox<String?>(nil)
        let postedKeystrokes = AtomicBox<[Keystroke]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.postKeystroke = { keystroke in
            postedKeystrokes.modify { $0.append(keystroke) }
            pastedTextAtKeystroke.value = pasteboard.string(forType: .string)
            let types = Set(pasteboard.types ?? [])
            sawTransientAtKeystroke.value =
                types.contains(PasteboardSnapshot.transientType) && types.contains(PasteboardSnapshot.autoGeneratedType)
        }

        let executor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            pastePreDelaySeconds: 0.04,
            pastePostDelaySeconds: 0.16,
            dependencies: deps
        )

        try await executor.execute(
            action: MacroAction(kind: .pasteText(text: "Injected Snippet", strategy: .customText)),
            in: Macro(name: "Paste"),
            isAborted: { false }
        )

        XCTAssertEqual(postedKeystrokes.value, [Keystroke(key: .v, modifiers: [.command])])
        XCTAssertEqual(pastedTextAtKeystroke.value, "Injected Snippet")
        XCTAssertTrue(sawTransientAtKeystroke.value)

        let restoredItem = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertEqual(restoredItem.data(forType: .rtf), rtfData)
        XCTAssertEqual(restoredItem.data(forType: .png), pngData)
    }

    func testCustomTextPasteRestoresEmptyClipboard() async throws {
        let clock = VirtualClock()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        let deps = makeTestDependencies(clock: clock)
        let executor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            pastePreDelaySeconds: 0.02,
            pastePostDelaySeconds: 0.02,
            dependencies: deps
        )

        try await executor.execute(
            action: MacroAction(kind: .pasteText(text: "Temporary", strategy: .customText)),
            in: Macro(name: "Empty Paste"),
            isAborted: { false }
        )

        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertTrue(pasteboard.pasteboardItems?.isEmpty ?? true)
    }

    func testCustomTextPasteSkipsRestoreWhenClipboardChangesExternally() async throws {
        let clock = VirtualClock()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("Initial", forType: .string)

        var deps = makeTestDependencies(clock: clock)
        deps.postKeystroke = { _ in
            // Simulate an external clipboard update occurring right after Command-V.
            pasteboard.clearContents()
            pasteboard.setString("External Copy", forType: .string)
        }

        let executor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            pastePreDelaySeconds: 0.02,
            pastePostDelaySeconds: 0.04,
            dependencies: deps
        )

        try await executor.execute(
            action: MacroAction(kind: .pasteText(text: "Macro Text", strategy: .customText)),
            in: Macro(name: "External Change"),
            isAborted: { false }
        )

        XCTAssertEqual(pasteboard.string(forType: .string), "External Copy")
    }

    func testCurrentClipboardPastePassesThroughWithoutTouchingPasteboard() async throws {
        let clock = VirtualClock()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("Keep Me Untouched", forType: .string)
        let initialChangeCount = pasteboard.changeCount

        let postedKeystrokes = AtomicBox<[Keystroke]>([])
        var deps = makeTestDependencies(clock: clock)
        deps.postKeystroke = { keystroke in
            postedKeystrokes.modify { $0.append(keystroke) }
        }

        let executor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            dependencies: deps
        )

        try await executor.execute(
            action: MacroAction(kind: .pasteText(text: "Ignored", strategy: .currentClipboard)),
            in: Macro(name: "Current Clipboard"),
            isAborted: { false }
        )

        XCTAssertEqual(postedKeystrokes.value, [Keystroke(key: .v, modifiers: [.command])])
        XCTAssertEqual(pasteboard.changeCount, initialChangeCount)
        XCTAssertEqual(pasteboard.string(forType: .string), "Keep Me Untouched")
    }

    func testCustomTextPasteRestoresClipboardWhenAbortedMidPaste() async throws {
        let clock = VirtualClock()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let rtfData = Data("{\\rtf1\\ansi Preserved On Abort}".utf8)
        let item = NSPasteboardItem()
        item.setData(rtfData, forType: .rtf)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([item]))
        let originalItemTypes = pasteboard.pasteboardItems?.first?.types
        let originalPlainText = pasteboard.string(forType: .string)

        let aborted = AtomicBox(false)
        var deps = makeTestDependencies(clock: clock)
        deps.postKeystroke = { _ in
            aborted.value = true
        }

        let executor = LiveMacroActionExecutor(
            pasteboard: pasteboard,
            pastePreDelaySeconds: 0.02,
            pastePostDelaySeconds: 0.10,
            dependencies: deps
        )

        do {
            try await executor.execute(
                action: MacroAction(kind: .pasteText(text: "Aborted Text", strategy: .customText)),
                in: Macro(name: "Abort Paste"),
                isAborted: { aborted.value }
            )
            XCTFail("Expected MacroRunnerError.aborted")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .aborted)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let restoredItem = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertEqual(restoredItem.data(forType: .rtf), rtfData)
        XCTAssertEqual(restoredItem.types, originalItemTypes)
        XCTAssertEqual(pasteboard.string(forType: .string), originalPlainText)
        XCTAssertNotEqual(pasteboard.string(forType: .string), "Aborted Text")
    }

    // MARK: - Step Failure Attribution & lastFailure Tests

    private final class ConfigurableMockExecutor: MacroActionExecutor, @unchecked Sendable {
        private let lock = NSLock()
        private var handler: @Sendable (MacroAction, Macro) throws -> Void

        init(handler: @escaping @Sendable (MacroAction, Macro) throws -> Void) {
            self.handler = handler
        }

        func setHandler(_ newHandler: @escaping @Sendable (MacroAction, Macro) throws -> Void) {
            lock.withLock { handler = newHandler }
        }

        func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
            if isAborted() { throw MacroRunnerError.aborted }
            let currentHandler = lock.withLock { handler }
            try currentHandler(action, macro)
        }
    }

    @MainActor
    func testRunnerAttributesElementNotFoundFailureToStepAndClearsOnSuccess() async {
        let step1 = MacroAction(kind: .typedText(text: "One"))
        let step2 = MacroAction(kind: .typedText(text: "Two"))
        let step3 = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        let macro = Macro(name: "Click Flow", actions: [step1, step2, step3])

        let mock = ConfigurableMockExecutor { action, _ in
            if action.id == step3.id {
                throw MacroRunnerError.elementNotFound("\"Save\" button")
            }
        }
        let runner = MacroRunner(executor: mock)

        let failedLog = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertFalse(failedLog.succeeded)
        XCTAssertFalse(failedLog.aborted)
        XCTAssertEqual(failedLog.executedActionCount, 2)
        XCTAssertEqual(failedLog.failedActionID, step3.id)
        XCTAssertEqual(failedLog.failedStepIndex, 3)
        XCTAssertEqual(failedLog.failedActionSummary, step3.kind.summary)
        XCTAssertEqual(failedLog.errorKind, .elementNotFound)
        XCTAssertEqual(failedLog.errorMessage, MacroRunnerError.elementNotFound("\"Save\" button").localizedDescription)

        let failure = runner.lastFailure
        XCTAssertNotNil(failure)
        XCTAssertEqual(failure?.macroID, macro.id)
        XCTAssertEqual(failure?.macroName, "Click Flow")
        XCTAssertEqual(failure?.failedActionID, step3.id)
        XCTAssertEqual(failure?.failedStepIndex, 3)
        XCTAssertEqual(failure?.totalSteps, 3)
        XCTAssertEqual(failure?.failedActionSummary, step3.kind.summary)
        XCTAssertEqual(failure?.errorKind, .elementNotFound)
        XCTAssertEqual(failure?.message, failedLog.errorMessage)
        XCTAssertEqual(runner.lastError, failedLog.errorMessage)

        // Subsequent successful run clears lastFailure and lastError
        mock.setHandler { _, _ in }
        let successLog = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertTrue(successLog.succeeded)
        XCTAssertFalse(successLog.aborted)
        XCTAssertNil(successLog.failedActionID)
        XCTAssertNil(successLog.failedStepIndex)
        XCTAssertNil(successLog.failedActionSummary)
        XCTAssertNil(successLog.errorKind)
        XCTAssertNil(runner.lastFailure)
        XCTAssertNil(runner.lastError)
    }

    @MainActor
    func testRunnerAttributesAccessibilityPermissionFailureAndSupportsClear() async {
        let step1 = MacroAction(kind: .typedText(text: "Starter"))
        let macro = Macro(name: "Starter Macro", actions: [step1])

        let mock = ConfigurableMockExecutor { _, _ in
            throw MacroRunnerError.accessibilityPermissionMissing
        }
        let runner = MacroRunner(executor: mock)

        let log = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.failedActionID, step1.id)
        XCTAssertEqual(log.failedStepIndex, 1)
        XCTAssertEqual(log.failedActionSummary, step1.kind.summary)
        XCTAssertEqual(log.errorKind, .accessibilityPermissionMissing)
        XCTAssertEqual(runner.lastFailure?.errorKind, .accessibilityPermissionMissing)
        XCTAssertEqual(runner.lastFailure?.failedActionID, step1.id)
        XCTAssertEqual(runner.lastFailure?.failedStepIndex, 1)
        XCTAssertEqual(runner.lastFailure?.totalSteps, 1)
        XCTAssertEqual(runner.lastFailure?.failedActionSummary, step1.kind.summary)

        runner.clearLastFailure()
        XCTAssertNil(runner.lastFailure)
        XCTAssertNil(runner.lastError)
    }

    @MainActor
    func testRunnerAttributesNestedMacroFailureToRootStep() async {
        let subAction = MacroAction(kind: .executeAppleScript(script: "error \"boom\""))
        let subMacro = Macro(name: "Sub Macro", actions: [subAction])
        let rootStep1 = MacroAction(kind: .typedText(text: "Start"))
        let rootStep2 = MacroAction(kind: .executeMacro(macroID: subMacro.id))
        let rootMacro = Macro(name: "Root Macro", actions: [rootStep1, rootStep2])

        let mock = ConfigurableMockExecutor { action, _ in
            if action.id == subAction.id {
                throw MacroRunnerError.scriptError("AppleScript boom")
            }
        }
        let runner = MacroRunner(executor: mock)

        let log = await runner.run(macro: rootMacro, allMacros: [rootMacro, subMacro])
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertEqual(log.failedActionID, rootStep2.id)
        XCTAssertEqual(log.failedStepIndex, 2)
        XCTAssertEqual(log.failedActionSummary, rootStep2.kind.summary)
        XCTAssertEqual(log.errorKind, .scriptError)
        XCTAssertEqual(runner.lastFailure?.macroID, rootMacro.id)
        XCTAssertEqual(runner.lastFailure?.failedActionID, rootStep2.id)
        XCTAssertEqual(runner.lastFailure?.failedStepIndex, 2)
        XCTAssertEqual(runner.lastFailure?.totalSteps, 2)
        XCTAssertEqual(runner.lastFailure?.failedActionSummary, rootStep2.kind.summary)
        XCTAssertEqual(runner.lastFailure?.errorKind, .scriptError)
    }

    @MainActor
    func testRunnerTreatsAbortAndCancellationAsCancelledNotFailure() async {
        let step1 = MacroAction(kind: .typedText(text: "Abort"))
        let macro = Macro(name: "Cancelled Macro", actions: [step1])

        let abortMock = ConfigurableMockExecutor { _, _ in
            throw MacroRunnerError.aborted
        }
        let abortRunner = MacroRunner(executor: abortMock)
        let abortLog = await abortRunner.run(macro: macro, allMacros: [macro])
        XCTAssertFalse(abortLog.succeeded)
        XCTAssertTrue(abortLog.aborted)
        XCTAssertNil(abortLog.failedActionID)
        XCTAssertNil(abortLog.failedStepIndex)
        XCTAssertNil(abortLog.failedActionSummary)
        XCTAssertNil(abortLog.errorKind)
        XCTAssertNil(abortRunner.lastFailure)
        XCTAssertNil(abortRunner.lastError)

        let cancelMock = ConfigurableMockExecutor { _, _ in
            throw CancellationError()
        }
        let cancelRunner = MacroRunner(executor: cancelMock)
        let cancelLog = await cancelRunner.run(macro: macro, allMacros: [macro])
        XCTAssertFalse(cancelLog.succeeded)
        XCTAssertTrue(cancelLog.aborted)
        XCTAssertNil(cancelLog.failedActionID)
        XCTAssertNil(cancelLog.failedStepIndex)
        XCTAssertNil(cancelLog.failedActionSummary)
        XCTAssertNil(cancelLog.errorKind)
        XCTAssertNil(cancelRunner.lastFailure)
        XCTAssertNil(cancelRunner.lastError)
    }

    @MainActor
    func testRunnerSkipsDisabledStepsIncludingCyborgWaitAndExecuteMacro() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)

        let missingMacroID = UUID()
        let subMacro = Macro(
            name: "Sub",
            actions: [
                MacroAction(kind: .typedText(text: "SubDisabled"), isEnabled: false),
                MacroAction(kind: .typedText(text: "SubEnabled"), isEnabled: true)
            ]
        )
        let skippedSubMacro = Macro(
            name: "SkippedSub",
            actions: [MacroAction(kind: .typedText(text: "ShouldNotRun"))]
        )

        let rootMacro = Macro(
            name: "Disabled Steps",
            actions: [
                MacroAction(kind: .typedText(text: "Step1"), isEnabled: true),
                MacroAction(kind: .typedText(text: "DisabledText"), isEnabled: false),
                MacroAction(
                    kind: .cyborgWait(prompt: "Should not pause", continueOnEnter: true),
                    isEnabled: false
                ),
                MacroAction(kind: .executeMacro(macroID: skippedSubMacro.id), isEnabled: false),
                MacroAction(kind: .executeMacro(macroID: missingMacroID), isEnabled: false),
                MacroAction(kind: .executeMacro(macroID: subMacro.id), isEnabled: true),
                MacroAction(kind: .typedText(text: "StepLast"), isEnabled: true)
            ]
        )

        let log = await runner.run(
            macro: rootMacro,
            allMacros: [rootMacro, subMacro, skippedSubMacro]
        )
        XCTAssertTrue(log.succeeded)
        XCTAssertFalse(log.aborted)
        XCTAssertFalse(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.totalSteps, 3)
        // Executed: Step1 (1) + executeMacro(subMacro) (1) + SubEnabled (1) + StepLast (1) = 4
        XCTAssertEqual(log.executedActionCount, 4)
        XCTAssertEqual(
            mock.recorded,
            [
                .typedText(text: "Step1"),
                .typedText(text: "SubEnabled"),
                .typedText(text: "StepLast")
            ]
        )
    }

    @MainActor
    func testOnRunCompletedReportsTypedErrorAndNilOnSuccessAndAbort() async {
        let step = MacroAction(kind: .systemKeystroke(Keystroke(key: .a, modifiers: [.command])))
        let macro = Macro(name: "Typed Callback Macro", actions: [step])

        let mock = ConfigurableMockExecutor { _, _ in
            throw MacroRunnerError.accessibilityPermissionMissing
        }
        let runner = MacroRunner(executor: mock)

        var receivedErrors: [MacroRunnerError?] = []
        var receivedSucceeded: [Bool] = []
        runner.onRunCompleted = { _, log, error in
            receivedSucceeded.append(log.succeeded)
            receivedErrors.append(error)
        }

        _ = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertEqual(receivedSucceeded, [false])
        XCTAssertEqual(receivedErrors, [.accessibilityPermissionMissing])

        mock.setHandler { _, _ in }
        _ = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertEqual(receivedSucceeded, [false, true])
        XCTAssertEqual(receivedErrors, [.accessibilityPermissionMissing, nil])

        mock.setHandler { _, _ in
            throw MacroRunnerError.aborted
        }
        _ = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertEqual(receivedSucceeded, [false, true, false])
        XCTAssertEqual(receivedErrors, [.accessibilityPermissionMissing, nil, nil])
    }

    @MainActor
    func testStartRecordingAndRepickReturnEarlyWithRecoveryAlertWhenEventTapFails() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-tap-guard-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))
        let clickAction = MacroAction(
            kind: .systemClick(
                button: .left,
                clickCount: 1,
                modifiers: [],
                strategy: .element,
                elementTarget: AXElementTarget(role: "AXButton", title: "Save"),
                windowRelative: nil,
                screenPoint: nil,
                originalWindowSize: nil
            )
        )
        let macro = Macro(name: "Tap Guard Macro", actions: [clickAction])
        try persistence.save([macro])

        var refreshCount = 0
        var openSettingsCount = 0
        var promptCount = 0
        let permissions = PermissionsManager(
            trustProvider: {
                refreshCount += 1
                return true
            },
            promptTrustProvider: {
                promptCount += 1
                return false
            },
            openAccessibilitySettingsHandler: {
                openSettingsCount += 1
            },
            notificationCenter: NotificationCenter()
        )
        let eventMonitor = SystemEventMonitor(backend: FailingTapBackend())
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            permissions: permissions,
            eventMonitor: eventMonitor
        )
        let writer = appState.persistenceWriter
        defer {
            permissions.stopMonitoring()
        }
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        var presentedAlerts: [AlertPresentation] = []
        appState.onPresentAlert = { presentation in
            presentedAlerts.append(presentation)
        }

        let refreshesBeforeRecord = refreshCount
        appState.startRecording(into: macro.id)
        XCTAssertFalse(appState.recorder.isRecording)
        XCTAssertNil(appState.statusMessage)
        XCTAssertGreaterThan(refreshCount, refreshesBeforeRecord)
        XCTAssertEqual(presentedAlerts.count, 1)
        XCTAssertEqual(presentedAlerts[0].title, "Accessibility Permission Required")
        XCTAssertEqual(presentedAlerts[0].primaryAction?.title, "Open Settings")
        XCTAssertEqual(presentedAlerts[0].secondaryAction?.title, "Grant Access")

        let refreshesBeforeRepick = refreshCount
        appState.repickClickElement(actionID: clickAction.id, in: macro.id)
        XCTAssertFalse(appState.recorder.isPickingElement)
        XCTAssertNil(appState.statusMessage)
        XCTAssertGreaterThan(refreshCount, refreshesBeforeRepick)
        XCTAssertEqual(presentedAlerts.count, 2)
        XCTAssertEqual(presentedAlerts[1].title, "Accessibility Permission Required")
        XCTAssertEqual(presentedAlerts[1].primaryAction?.title, "Open Settings")
        XCTAssertEqual(presentedAlerts[1].secondaryAction?.title, "Grant Access")

        presentedAlerts[0].primaryAction?.handler()
        XCTAssertEqual(openSettingsCount, 1)
        presentedAlerts[0].secondaryAction?.handler()
        XCTAssertEqual(promptCount, 1)
    }

    @MainActor
    func testAppStateShowsRecoveryAlertForAccessibilityRunErrorAndAllowsNonInputMacros() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-run-recovery-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let persistence = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let inputMacro = Macro(
            name: "Type Greeting",
            actions: [MacroAction(kind: .typedText(text: "Hello"))]
        )
        let nonInputMacro = Macro(
            name: "Run Script",
            actions: [MacroAction(kind: .executeAppleScript(script: "return 1"))]
        )
        try persistence.save([inputMacro, nonInputMacro])

        let mock = ConfigurableMockExecutor { action, _ in
            switch action.kind {
            case .typedText, .systemKeystroke, .systemClick, .pasteText:
                throw MacroRunnerError.accessibilityPermissionMissing
            default:
                break
            }
        }
        let runner = MacroRunner(executor: mock)
        let permissions = PermissionsManager(
            trustProvider: { false },
            promptTrustProvider: { false },
            openAccessibilitySettingsHandler: {},
            notificationCenter: NotificationCenter()
        )
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            runner: runner,
            permissions: permissions,
            eventMonitor: SystemEventMonitor(backend: FailingTapBackend())
        )
        let writer = appState.persistenceWriter
        defer {
            permissions.stopMonitoring()
        }
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        var showMainWindowCount = 0
        var presentedAlerts: [AlertPresentation] = []
        appState.onShowMainWindow = { showMainWindowCount += 1 }
        appState.onPresentAlert = { presentedAlerts.append($0) }

        // Non-input macro runs cleanly without Accessibility alert.
        let scriptLog = await runner.run(macro: nonInputMacro, allMacros: appState.macros)
        XCTAssertTrue(scriptLog.succeeded)
        XCTAssertEqual(showMainWindowCount, 0)
        XCTAssertTrue(presentedAlerts.isEmpty)

        // Input macro triggers main window focus and Accessibility recovery alert.
        let inputLog = await runner.run(macro: inputMacro, allMacros: appState.macros)
        XCTAssertFalse(inputLog.succeeded)
        XCTAssertEqual(showMainWindowCount, 1)
        XCTAssertEqual(presentedAlerts.count, 1)
        XCTAssertEqual(presentedAlerts[0].title, "Accessibility Permission Required")
        XCTAssertEqual(presentedAlerts[0].primaryAction?.title, "Open Settings")
        XCTAssertEqual(presentedAlerts[0].secondaryAction?.title, "Grant Access")
    }

    func testFloatingHUDPanelTopAnchoredFrameAndFailureSubtitle() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let initial = NSRect(x: 540, y: 788, width: 360, height: 84)  // midX = 720, maxY = 872

        // Growing vertically preserves top edge (maxY) and horizontal center (midX)
        let expanded = FloatingHUDPanel.topAnchoredFrame(
            from: initial,
            to: NSSize(width: 360, height: 156),
            within: visible
        )
        XCTAssertEqual(expanded.maxY, initial.maxY, accuracy: 0.5)
        XCTAssertEqual(expanded.midX, initial.midX, accuracy: 0.5)
        XCTAssertEqual(expanded.height, 156, accuracy: 0.5)

        // Shrinking vertically also preserves top edge
        let shrunk = FloatingHUDPanel.topAnchoredFrame(
            from: expanded,
            to: NSSize(width: 340, height: 72),
            within: visible
        )
        XCTAssertEqual(shrunk.maxY, expanded.maxY, accuracy: 0.5)
        XCTAssertEqual(shrunk.midX, expanded.midX, accuracy: 0.5)
        XCTAssertEqual(shrunk.width, 340, accuracy: 0.5)
        XCTAssertEqual(shrunk.height, 72, accuracy: 0.5)

        // Expanding near the right edge clamps horizontally inside visibleFrame
        let nearRight = NSRect(x: 1120, y: 788, width: 320, height: 84)
        let clamped = FloatingHUDPanel.topAnchoredFrame(
            from: nearRight,
            to: NSSize(width: 440, height: 140),
            within: visible
        )
        XCTAssertLessThanOrEqual(clamped.maxX, visible.maxX)
        XCTAssertEqual(clamped.maxY, nearRight.maxY, accuracy: 0.5)

        // Step subtitle formatting
        let fullFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Send Weekly Report",
            failedStepIndex: 4,
            totalSteps: 7,
            failedActionSummary: "Click Submit",
            errorKind: .elementNotFound,
            message: "Could not find UI element Submit in Safari."
        )
        XCTAssertEqual(FloatingHUDPanel.failureStepSubtitle(for: fullFailure), "Step 4 of 7 · Click Submit")

        let noTotalFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Send Weekly Report",
            failedStepIndex: 4,
            failedActionSummary: "Click Submit",
            errorKind: .elementNotFound,
            message: "Missing element"
        )
        XCTAssertEqual(FloatingHUDPanel.failureStepSubtitle(for: noTotalFailure), "Step 4 · Click Submit")

        let noSummaryFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Send Weekly Report",
            failedStepIndex: 4,
            totalSteps: 7,
            errorKind: .elementNotFound,
            message: "Missing element"
        )
        XCTAssertEqual(FloatingHUDPanel.failureStepSubtitle(for: noSummaryFailure), "Step 4 of 7 failed")

        let genericFailure = MacroRunFailure(
            macroID: UUID(),
            macroName: "Send Weekly Report",
            errorKind: .unknown,
            message: "Unexpected error"
        )
        XCTAssertEqual(FloatingHUDPanel.failureStepSubtitle(for: genericFailure), "Macro failed")
    }

    @MainActor
    func testAppStateClearsFailureOnRecordingAndSupportsInspectAndDismiss() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-failure-hud-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

        let suiteName = "app.keyloo.failure.hud.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let failingStep = MacroAction(kind: .typedText(text: "Trigger"))
        let macro = Macro(name: "Broken Flow", actions: [failingStep])
        let mock = ConfigurableMockExecutor { _, _ in
            throw MacroRunnerError.elementNotFound("Submit")
        }
        let runner = MacroRunner(executor: mock)
        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: defaults,
            runner: runner
        )
        appState.macros = [macro]

        var showMainWindowCount = 0
        var showHUDCount = 0
        var hideHUDCount = 0
        appState.onShowMainWindow = { showMainWindowCount += 1 }
        appState.onShowHUD = { showHUDCount += 1 }
        appState.onHideHUD = { hideHUDCount += 1 }

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        _ = await runner.run(macro: macro, allMacros: [macro])
        for _ in 0..<20 where showHUDCount == 0 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let failure = try XCTUnwrap(runner.lastFailure)
        XCTAssertEqual(failure.failedActionSummary, failingStep.kind.summary)
        XCTAssertGreaterThan(showHUDCount, 0)

        // Open Macro (inspectFailure) selects macro, highlights failing step, and shows main window
        appState.inspectFailure(failure)
        XCTAssertEqual(appState.selectedMacroID, macro.id)
        XCTAssertEqual(appState.selectionStore.highlightedActionID, failingStep.id)
        XCTAssertEqual(showMainWindowCount, 1)

        // Starting recording clears the active failure state immediately
        appState.recorder.startRecording()
        for _ in 0..<40 where runner.lastFailure != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(runner.lastFailure)
        _ = appState.recorder.stopRecording()

        // Running again populates failure and dismissRunFailure clears it and hides HUD
        _ = await runner.run(macro: macro, allMacros: [macro])
        XCTAssertNotNil(runner.lastFailure)
        appState.dismissRunFailure()
        XCTAssertNil(runner.lastFailure)
        XCTAssertGreaterThan(hideHUDCount, 0)
    }

    @MainActor
    func testLaunchInBackgroundDuringActiveRunAbortsFirstAndCompletesSecond() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)
        var completedLogs: [(UUID, MacroRunLog)] = []
        runner.onRunCompleted = { id, log, _ in completedLogs.append((id, log)) }

        let first = Macro(
            name: "First",
            actions: [
                MacroAction(kind: .typedText(text: "FirstStep")),
                MacroAction(kind: .cyborgWait(prompt: "Waiting", continueOnEnter: true)),
                MacroAction(kind: .typedText(text: "NeverRuns"))
            ]
        )
        let second = Macro(
            name: "Second",
            actions: [
                MacroAction(kind: .typedText(text: "SecondStep1")),
                MacroAction(kind: .typedText(text: "SecondStep2"))
            ]
        )

        runner.launchInBackground(macro: first, allMacros: [first, second])
        for _ in 0..<50 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)

        runner.launchInBackground(macro: second, allMacros: [first, second])
        for _ in 0..<80 where completedLogs.count < 2 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(completedLogs.count, 2)
        XCTAssertEqual(completedLogs[0].0, first.id)
        XCTAssertTrue(completedLogs[0].1.aborted)
        XCTAssertEqual(completedLogs[1].0, second.id)
        XCTAssertTrue(completedLogs[1].1.succeeded)
        XCTAssertFalse(completedLogs[1].1.aborted)
        XCTAssertEqual(
            mock.recorded,
            [.typedText(text: "FirstStep"), .typedText(text: "SecondStep1"), .typedText(text: "SecondStep2")]
        )
        XCTAssertFalse(runner.isRunning)
    }

    @MainActor
    func testCancellingTaskPausedInCyborgWaitThrowsAbortedOnce() async {
        let runner = MacroRunner(executor: MockExecutor())
        let macro = Macro(
            name: "Cancellable Cyborg",
            actions: [MacroAction(kind: .cyborgWait(prompt: "Pause", continueOnEnter: true))]
        )

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro])
        }
        for _ in 0..<50 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)

        task.cancel()
        let log = await task.value
        XCTAssertTrue(log.aborted)
        XCTAssertFalse(log.succeeded)
        XCTAssertFalse(runner.isWaitingForCyborg)
        XCTAssertFalse(runner.isRunning)
        runner.resumeCyborgWait()
        runner.abort()
    }

    @MainActor
    func testStaleRunCleanupDoesNotClobberNewerRunHUDState() async {
        final class DeferredUnwindExecutor: MacroActionExecutor, @unchecked Sendable {
            private let lock = NSLock()
            private var started = false
            let release = DispatchSemaphore(value: 0)
            var hasStarted: Bool { lock.withLock { started } }
            func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
                lock.withLock { started = true }
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().async {
                        _ = self.release.wait(timeout: .now() + 2.0)
                        cont.resume()
                    }
                }
                if isAborted() { throw MacroRunnerError.aborted }
            }
        }

        let executor = DeferredUnwindExecutor()
        let runner = MacroRunner(executor: executor)
        let first = Macro(name: "Old", actions: [MacroAction(kind: .typedText(text: "Slow"))])
        let second = Macro(
            name: "New",
            actions: [MacroAction(kind: .cyborgWait(prompt: "New Prompt", continueOnEnter: true))]
        )

        let firstTask = Task { @MainActor in await runner.run(macro: first, allMacros: [first, second]) }
        for _ in 0..<200 where !executor.hasStarted {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(executor.hasStarted)

        let secondTask = Task { @MainActor in await runner.run(macro: second, allMacros: [first, second]) }
        for _ in 0..<50 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(runner.cyborgPrompt, "New Prompt")

        executor.release.signal()
        let firstLog = await firstTask.value
        XCTAssertTrue(firstLog.aborted)
        XCTAssertTrue(runner.isRunning)
        XCTAssertTrue(runner.isWaitingForCyborg)
        XCTAssertEqual(runner.cyborgPrompt, "New Prompt")
        XCTAssertFalse(runner.lastRunWasAborted)

        runner.resumeCyborgWait()
        let secondLog = await secondTask.value
        XCTAssertTrue(secondLog.succeeded)
        XCTAssertFalse(runner.isRunning)
    }
}

private final class SelectiveFailExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    let failingActionID: UUID?
    var recorded: [MacroActionKind] = []
    init(failingActionID: UUID? = nil) { self.failingActionID = failingActionID }
    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if action.id == failingActionID { throw MacroRunnerError.elementNotFound("Target") }
        lock.withLock { recorded.append(action.kind) }
    }
}

extension MacroRunnerTests {
    @MainActor
    func testSingleStepRunsTargetOnceSkipsLogAndReportsError() async {
        let disabledStep = MacroAction(kind: .typedText(text: "DisabledTarget"), isEnabled: false)
        let macro = Macro(
            name: "Single Step",
            actions: [
                MacroAction(kind: .typedText(text: "S1")), disabledStep, MacroAction(kind: .typedText(text: "S3"))
            ],
            repeatCount: 3
        )
        let okExec = SelectiveFailExecutor()
        let okRunner = MacroRunner(executor: okExec)
        var appendedCount = 0
        okRunner.onRunLogAppended = { _, _ in appendedCount += 1 }

        let okLog = await okRunner.run(
            macro: macro, allMacros: [macro], executionScope: .singleStep(actionID: disabledStep.id))
        XCTAssertTrue(okLog.succeeded)
        XCTAssertEqual(okLog.executedActionCount, 1)
        XCTAssertEqual(okExec.recorded, [.typedText(text: "DisabledTarget")])
        XCTAssertEqual(okRunner.totalSteps, 1)
        XCTAssertEqual(okRunner.currentStepIndex, 1)
        XCTAssertEqual(okRunner.totalIterations, 1)
        XCTAssertEqual(appendedCount, 0)

        let failRunner = MacroRunner(executor: SelectiveFailExecutor(failingActionID: disabledStep.id))
        failRunner.onRunLogAppended = { _, _ in appendedCount += 1 }
        let failLog = await failRunner.run(
            macro: macro,
            allMacros: [macro],
            executionScope: .singleStep(actionID: disabledStep.id)
        )
        XCTAssertFalse(failLog.succeeded)
        XCTAssertEqual(failLog.failedActionID, disabledStep.id)
        XCTAssertEqual(failLog.failedStepIndex, 2)
        XCTAssertEqual(failRunner.lastFailure?.failedStepIndex, 2)
        XCTAssertEqual(failRunner.lastFailure?.totalSteps, 3)
        XCTAssertEqual(appendedCount, 0)

        let missingLog = await okRunner.run(
            macro: macro, allMacros: [macro], executionScope: .singleStep(actionID: UUID()))
        XCTAssertTrue(missingLog.succeeded)
        XCTAssertEqual(missingLog.executedActionCount, 0)
        XCTAssertEqual(okRunner.totalSteps, 0)
    }

    @MainActor
    func testSingleStepRespectsCancellation() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)
        let waitStep = MacroAction(kind: .cyborgWait(prompt: "Pause", continueOnEnter: true))
        let macro = Macro(name: "Cancel Single", actions: [MacroAction(kind: .typedText(text: "A")), waitStep])

        let task = Task { @MainActor in
            await runner.run(macro: macro, allMacros: [macro], executionScope: .singleStep(actionID: waitStep.id))
        }
        for _ in 0..<50 where !runner.isWaitingForCyborg {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(runner.isWaitingForCyborg)
        runner.abort()
        let abortedLog = await task.value
        XCTAssertTrue(abortedLog.aborted)
        XCTAssertTrue(mock.recorded.isEmpty)
    }

    @MainActor
    func testFromStepSkipsPriorAndReportsAccurateStepIndex() async {
        let step2 = MacroAction(kind: .typedText(text: "S2"))
        let step3Disabled = MacroAction(kind: .typedText(text: "S3"), isEnabled: false)
        let step4 = MacroAction(kind: .typedText(text: "S4"))
        let macro = Macro(
            name: "From Step",
            actions: [MacroAction(kind: .typedText(text: "S1")), step2, step3Disabled, step4],
            repeatCount: 3
        )

        let okExec = SelectiveFailExecutor()
        let okRunner = MacroRunner(executor: okExec)
        var appendedCount = 0
        okRunner.onRunLogAppended = { _, _ in appendedCount += 1 }

        let okLog = await okRunner.run(macro: macro, allMacros: [macro], executionScope: .fromStep(actionID: step2.id))
        XCTAssertTrue(okLog.succeeded)
        XCTAssertEqual(okLog.executedActionCount, 2)
        XCTAssertEqual(okExec.recorded, [.typedText(text: "S2"), .typedText(text: "S4")])
        XCTAssertEqual(okRunner.totalSteps, 2)
        XCTAssertEqual(okRunner.currentStepIndex, 2)
        XCTAssertEqual(okRunner.totalIterations, 1)
        XCTAssertEqual(appendedCount, 1)

        let failRunner = MacroRunner(executor: SelectiveFailExecutor(failingActionID: step4.id))
        let failLog = await failRunner.run(
            macro: macro, allMacros: [macro], executionScope: .fromStep(actionID: step2.id))
        XCTAssertFalse(failLog.succeeded)
        XCTAssertEqual(failLog.failedActionID, step4.id)
        XCTAssertEqual(failLog.failedStepIndex, 4)
        XCTAssertEqual(failRunner.lastFailure?.failedStepIndex, 4)
        XCTAssertEqual(failRunner.lastFailure?.totalSteps, 4)

        let missingLog = await okRunner.run(
            macro: macro, allMacros: [macro], executionScope: .fromStep(actionID: UUID()))
        XCTAssertTrue(missingLog.succeeded)
        XCTAssertEqual(missingLog.executedActionCount, 0)
    }

    @MainActor
    func testScopedNestedMacroEnforcesDepthLimit() async {
        let mock = MockExecutor()
        let runner = MacroRunner(executor: mock)
        let child = Macro(name: "Child", actions: [MacroAction(kind: .typedText(text: "Nested"))])
        let callAction = MacroAction(kind: .executeMacro(macroID: child.id))
        let parent = Macro(name: "Parent", actions: [MacroAction(kind: .typedText(text: "Before")), callAction])

        let singleLog = await runner.run(
            macro: parent,
            allMacros: [parent, child],
            executionScope: .singleStep(actionID: callAction.id)
        )
        XCTAssertTrue(singleLog.succeeded)
        XCTAssertEqual(mock.recorded, [.typedText(text: "Nested")])

        var chain: [Macro] = []
        var nextID: UUID?
        for idx in stride(from: MacroLimits.maxNestingDepth + 2, through: 0, by: -1) {
            let id = UUID()
            let actions = nextID.map { [MacroAction(kind: .executeMacro(macroID: $0))] } ?? []
            chain.append(Macro(id: id, name: "M\(idx)", actions: actions))
            nextID = id
        }
        guard let root = chain.last, let rootStep = root.actions.first else {
            return XCTFail("Expected non-empty nesting chain")
        }
        let depthLog = await runner.run(
            macro: root,
            allMacros: chain,
            executionScope: .singleStep(actionID: rootStep.id)
        )
        XCTAssertFalse(depthLog.succeeded)
        XCTAssertEqual(depthLog.errorKind, .executionLimitExceeded)
        XCTAssertEqual(depthLog.failedStepIndex, 1)
    }
}
