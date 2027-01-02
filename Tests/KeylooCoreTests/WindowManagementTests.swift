import ApplicationServices
import CoreGraphics
import Foundation
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class WindowTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: TimeInterval = 0

    func now() -> TimeInterval {
        lock.withLock { current }
    }

    func sleep(_ seconds: TimeInterval) {
        lock.withLock { current += max(0, seconds) }
    }
}

private final class WindowAtomicBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        lock.withLock { storage }
    }

    @discardableResult
    func modify<R>(_ transform: (inout Value) -> R) -> R {
        lock.withLock { transform(&storage) }
    }
}

private final class MockWindowNode {
    let id: String
    let title: String?
    var windows: [MockWindowNode] = []
    var focusedWindow: MockWindowNode?
    var mainWindow: MockWindowNode?

    init(id: String, title: String? = nil) {
        self.id = id
        self.title = title
    }
}

private final class MockWindowAXProvider: AXAttributeProvider {
    typealias Element = MockWindowNode

    func isSameElement(_ lhs: MockWindowNode, _ rhs: MockWindowNode) -> Bool {
        lhs === rhs
    }

    func copyAttribute(_ element: MockWindowNode, _ attribute: String) -> AnyObject? {
        if attribute == kAXTitleAttribute, let title = element.title {
            return title as NSString
        }
        return nil
    }

    func copyMultipleAttributes(_ element: MockWindowNode, _ attributes: [String]) -> [String: AnyObject]? {
        nil
    }

    func copyElement(_ element: MockWindowNode, _ attribute: String) -> MockWindowNode? {
        if attribute == kAXFocusedWindowAttribute {
            return element.focusedWindow
        }
        if attribute == kAXMainWindowAttribute {
            return element.mainWindow
        }
        return nil
    }

    func copyElementArray(_ element: MockWindowNode, _ attribute: String) -> [MockWindowNode]? {
        if attribute == kAXWindowsAttribute {
            return element.windows
        }
        return nil
    }
}

final class WindowManagementTests: XCTestCase {
    private func makeTestDependencies(clock: WindowTestClock) -> LiveMacroActionExecutor.Dependencies {
        LiveMacroActionExecutor.Dependencies(
            isAccessibilityTrusted: { true },
            now: { clock.now() },
            sleep: { seconds in
                clock.sleep(seconds)
            },
            targetPID: { _ in 4_242 },
            menuBarTargetPID: { _ in 4_242 },
            frontWindowFrame: { _ in CGRect(x: 100, y: 100, width: 800, height: 600) },
            resizeFrontWindow: { _, _ in },
            resolveElementClick: { _, _, _, _, _, _ in .notFound },
            postMouseClick: { _, _, _, _ in },
            postKeystroke: { _ in },
            clickMenuItem: { _, _ in false },
            clickMenuBarStatusItem: { _, _ in false },
            clickDockItem: { _ in false },
            activateOrLaunchApp: { _ in
                LiveMacroActionExecutor.AppActivationHandle(pid: 4_242, isColdLaunch: false)
            },
            isAppFrontmost: { _ in true },
            enableEnhancedAX: { _ in },
            focusWindow: { _, _ in true },
            windowFrame: { _, _ in CGRect(x: 100, y: 100, width: 800, height: 600) },
            setWindowFrame: { _, _, _ in true },
            visibleScreenFrame: { _ in CGRect(x: 0, y: 25, width: 1_920, height: 985) }
        )
    }

    func testWindowTitleMatchingPrioritizesExactOverSubstringCaseInsensitively() {
        let app = MockWindowNode(id: "app")
        let substringWin = MockWindowNode(id: "sub", title: "Project Notes - Draft")
        let exactWin = MockWindowNode(id: "exact", title: "Notes")
        let emptyWin = MockWindowNode(id: "empty", title: "   ")
        app.windows = [emptyWin, substringWin, exactWin]

        let provider = MockWindowAXProvider()

        let exactMatch = AXElementInspector.findWindow(matchingTitle: "notes", in: app, provider: provider)
        XCTAssertTrue(exactMatch === exactWin)

        let substringMatch = AXElementInspector.findWindow(matchingTitle: "draft", in: app, provider: provider)
        XCTAssertTrue(substringMatch === substringWin)

        let missingMatch = AXElementInspector.findWindow(matchingTitle: "Nonexistent", in: app, provider: provider)
        XCTAssertNil(missingMatch)
    }

    func testAppKitToAXCoordinateConversionAndMultiDisplaySelection() {
        let primaryFrame = CGRect(x: 0, y: 0, width: 1_920, height: 1_080)
        let primaryVisible = CGRect(x: 0, y: 70, width: 1_920, height: 985)

        // Secondary 2560x1440 display positioned to the right and bottom-aligned with primary.
        let secondaryFrame = CGRect(x: 1_920, y: 0, width: 2_560, height: 1_440)
        let secondaryVisible = CGRect(x: 1_920, y: 0, width: 2_560, height: 1_415)

        let screens: [(frame: CGRect, visibleFrame: CGRect)] = [
            (frame: primaryFrame, visibleFrame: primaryVisible),
            (frame: secondaryFrame, visibleFrame: secondaryVisible)
        ]

        let primaryWindow = CGRect(x: 120, y: 120, width: 800, height: 600)
        let resolvedPrimary = AXElementInspector.visibleFrame(forWindowFrame: primaryWindow, screens: screens)
        XCTAssertEqual(resolvedPrimary, CGRect(x: 0, y: 25, width: 1_920, height: 985))

        let secondaryWindow = CGRect(x: 2_100, y: -200, width: 900, height: 700)
        let resolvedSecondary = AXElementInspector.visibleFrame(forWindowFrame: secondaryWindow, screens: screens)
        XCTAssertEqual(resolvedSecondary, CGRect(x: 1_920, y: -335, width: 2_560, height: 1_415))

        // Presets computed inside secondary display's AX visible frame stay strictly inside it.
        let leftHalf = WindowLayoutPreset.leftHalf.targetFrame(in: resolvedSecondary)
        let rightHalf = WindowLayoutPreset.rightHalf.targetFrame(in: resolvedSecondary)
        XCTAssertEqual(leftHalf, CGRect(x: 1_920, y: -335, width: 1_280, height: 1_415))
        XCTAssertEqual(rightHalf, CGRect(x: 3_200, y: -335, width: 1_280, height: 1_415))
        XCTAssertTrue(resolvedSecondary.contains(leftHalf))
        XCTAssertTrue(resolvedSecondary.contains(rightHalf))
    }

    func testWindowLayoutPresetTargetFramesInsideVisibleFrame() {
        let visible = CGRect(x: 0, y: 25, width: 1_600, height: 900)
        let current = CGRect(x: 50, y: 60, width: 800, height: 500)

        XCTAssertEqual(
            WindowLayoutPreset.leftHalf.targetFrame(in: visible, currentWindowFrame: current),
            CGRect(x: 0, y: 25, width: 800, height: 900)
        )
        XCTAssertEqual(
            WindowLayoutPreset.rightHalf.targetFrame(in: visible, currentWindowFrame: current),
            CGRect(x: 800, y: 25, width: 800, height: 900)
        )
        XCTAssertEqual(
            WindowLayoutPreset.topHalf.targetFrame(in: visible, currentWindowFrame: current),
            CGRect(x: 0, y: 25, width: 1_600, height: 450)
        )
        XCTAssertEqual(
            WindowLayoutPreset.bottomHalf.targetFrame(in: visible, currentWindowFrame: current),
            CGRect(x: 0, y: 475, width: 1_600, height: 450)
        )
        XCTAssertEqual(
            WindowLayoutPreset.center.targetFrame(in: visible, currentWindowFrame: current),
            CGRect(x: 400, y: 225, width: 800, height: 500)
        )
        XCTAssertEqual(
            WindowLayoutPreset.maximize.targetFrame(in: visible, currentWindowFrame: current),
            visible
        )
        XCTAssertEqual(
            WindowLayoutPreset.customBounds.targetFrame(
                in: visible,
                currentWindowFrame: current,
                customBounds: CodableRect(x: 240, y: 120, width: 960, height: 640)
            ),
            CGRect(x: 240, y: 120, width: 960, height: 640)
        )
    }

    func testManageWindowSanitizationAndCodableRoundTrip() throws {
        let safari = AppReference(bundleID: "com.apple.Safari", name: "Safari")
        let invalidBounds = CodableRect(x: .nan, y: .infinity, width: 0, height: -200)
        let action = MacroAction(
            kind: .manageWindow(
                app: safari,
                windowTitle: "   ",
                preset: .customBounds,
                customBounds: invalidBounds
            )
        )

        if case .manageWindow(let app, let title, let preset, let bounds) = action.kind {
            XCTAssertEqual(app, safari)
            XCTAssertNil(title)
            XCTAssertEqual(preset, .customBounds)
            XCTAssertEqual(bounds, WindowBoundsDefaults.customBounds)
        } else {
            XCTFail("Expected .manageWindow action kind")
        }

        let validAction = MacroAction(
            kind: .manageWindow(
                app: safari,
                windowTitle: "Docs",
                preset: .customBounds,
                customBounds: CodableRect(x: 150, y: 80, width: 1_100, height: 720)
            )
        )
        let macro = Macro(name: "Workspace", actions: [validAction])
        XCTAssertTrue(macro.referencedAppBundleIDs.contains("com.apple.Safari"))

        let data = try JSONEncoder().encode(macro)
        let decoded = try JSONDecoder().decode(Macro.self, from: data)
        XCTAssertEqual(decoded.actions, macro.actions)
        XCTAssertEqual(
            decoded.actions[0].summary,
            "Move/resize Safari (\"Docs\") to (150, 80, 1100×720)"
        )
    }

    func testActivateAppWindowTitleEditingUpdatesSummaryAndClearsToNil() {
        let safari = AppReference(bundleID: "com.apple.Safari", name: "Safari")
        let initial = MacroActionKind.activateApp(app: safari, windowTitle: nil)
        XCTAssertEqual(initial.summary, "Activate Safari")

        let filtered = initial.updatingActivateAppWindowTitle("Dashboard")
        XCTAssertEqual(filtered, .activateApp(app: safari, windowTitle: "Dashboard"))
        XCTAssertEqual(filtered.summary, "Activate Safari (\"Dashboard\")")

        let cleared = filtered.updatingActivateAppWindowTitle("   ")
        XCTAssertEqual(cleared, .activateApp(app: safari, windowTitle: nil))
        XCTAssertEqual(cleared.summary, "Activate Safari")
    }

    func testActivateAppWithWindowTitleFocusesMatchingWindow() async throws {
        let clock = WindowTestClock()
        let focusAttempts = WindowAtomicBox<[(pid_t, String)]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.focusWindow = { pid, title in
            let count = focusAttempts.modify { attempts -> Int in
                attempts.append((pid, title))
                return attempts.count
            }
            return count >= 2
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                appActivationTimeout: 1.0,
                initialPollInterval: 0.02,
                maxPollInterval: 0.10,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let safari = AppReference(bundleID: "com.apple.Safari", name: "Safari")
        let action = MacroAction(kind: .activateApp(app: safari, windowTitle: "Docs"))
        try await executor.execute(action: action, in: Macro(name: "Focus"), isAborted: { false })

        XCTAssertEqual(focusAttempts.value.count, 2)
        XCTAssertEqual(focusAttempts.value.first?.1, "Docs")
    }

    func testActivateAppWithMissingWindowTitleThrowsWindowNotFound() async {
        let clock = WindowTestClock()
        var deps = makeTestDependencies(clock: clock)
        deps.focusWindow = { _, _ in false }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                appActivationTimeout: 0.2,
                initialPollInterval: 0.05,
                maxPollInterval: 0.05,
                backoffMultiplier: 1.0
            ),
            dependencies: deps
        )

        let safari = AppReference(bundleID: "com.apple.Safari", name: "Safari")
        let action = MacroAction(kind: .activateApp(app: safari, windowTitle: "Missing Window"))

        do {
            try await executor.execute(action: action, in: Macro(name: "Missing"), isAborted: { false })
            XCTFail("Expected MacroRunnerError.windowNotFound")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .windowNotFound("Missing Window"))
            XCTAssertEqual(error.runErrorKind, .windowNotFound)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testActivateAppWithoutWindowTitleDegradesGracefullyWithoutAccessibility() async throws {
        let clock = WindowTestClock()
        var deps = makeTestDependencies(clock: clock)
        deps.isAccessibilityTrusted = { false }

        let executor = LiveMacroActionExecutor(dependencies: deps)
        let finder = AppReference(bundleID: "com.apple.finder", name: "Finder")
        let action = MacroAction(kind: .activateApp(app: finder, windowTitle: nil))

        try await executor.execute(action: action, in: Macro(name: "Finder"), isAborted: { false })
    }

    func testManageWindowAppliesPresetsAndCustomBoundsAndSettlesFrame() async throws {
        let clock = WindowTestClock()
        let currentFrame = WindowAtomicBox<CGRect>(CGRect(x: 120, y: 120, width: 800, height: 600))
        let appliedFrames = WindowAtomicBox<[CGRect]>([])

        var deps = makeTestDependencies(clock: clock)
        deps.visibleScreenFrame = { _ in CGRect(x: 0, y: 25, width: 1_920, height: 985) }
        deps.windowFrame = { _, _ in currentFrame.value }
        deps.setWindowFrame = { _, _, frame in
            appliedFrames.modify { $0.append(frame) }
            currentFrame.modify { $0 = frame }
            return true
        }

        let executor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                windowResizeSettleTimeout: 0.5,
                initialPollInterval: 0.02,
                maxPollInterval: 0.05,
                backoffMultiplier: 1.5
            ),
            dependencies: deps
        )

        let presets: [WindowLayoutPreset] = [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .center, .maximize]
        for preset in presets {
            let action = MacroAction(
                kind: .manageWindow(app: nil, windowTitle: nil, preset: preset, customBounds: nil)
            )
            try await executor.execute(action: action, in: Macro(name: "Tile"), isAborted: { false })
            let visible = CGRect(x: 0, y: 25, width: 1_920, height: 985)
            XCTAssertTrue(visible.contains(currentFrame.value))
        }

        let custom = CodableRect(x: 300, y: 150, width: 1_024, height: 680)
        let customAction = MacroAction(
            kind: .manageWindow(
                app: AppReference(bundleID: "com.apple.Safari", name: "Safari"),
                windowTitle: "Docs",
                preset: .customBounds,
                customBounds: custom
            )
        )
        try await executor.execute(action: customAction, in: Macro(name: "Custom"), isAborted: { false })
        XCTAssertEqual(currentFrame.value, custom.cgRect)
        XCTAssertEqual(appliedFrames.value.last, custom.cgRect)
    }

    func testManageWindowFailsWhenUntrustedOrWindowMissing() async {
        let clock = WindowTestClock()
        var untrustedDeps = makeTestDependencies(clock: clock)
        untrustedDeps.isAccessibilityTrusted = { false }
        let untrustedExecutor = LiveMacroActionExecutor(dependencies: untrustedDeps)
        let action = MacroAction(
            kind: .manageWindow(app: nil, windowTitle: "Docs", preset: .leftHalf, customBounds: nil)
        )

        do {
            try await untrustedExecutor.execute(action: action, in: Macro(name: "Untrusted"), isAborted: { false })
            XCTFail("Expected accessibilityPermissionMissing")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .accessibilityPermissionMissing)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        var missingDeps = makeTestDependencies(clock: clock)
        missingDeps.focusWindow = { _, _ in false }
        let missingExecutor = LiveMacroActionExecutor(
            readinessConfig: LiveMacroActionExecutor.ReadinessConfig(
                appActivationTimeout: 0.1,
                initialPollInterval: 0.05,
                maxPollInterval: 0.05,
                backoffMultiplier: 1.0
            ),
            dependencies: missingDeps
        )

        do {
            try await missingExecutor.execute(action: action, in: Macro(name: "Missing"), isAborted: { false })
            XCTFail("Expected windowNotFound")
        } catch let error as MacroRunnerError {
            XCTAssertEqual(error, .windowNotFound("Docs"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
