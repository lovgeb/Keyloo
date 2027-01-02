import AppKit
import ApplicationServices
import Combine
import Foundation
import Keyloo
import KeylooCore
import XCTest

@testable import KeylooEngine

private final class PermissionsTestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

final class PermissionsManagerTests: XCTestCase {
    @MainActor
    private func waitUntil(
        timeoutSeconds: TimeInterval = 2.0,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }

    @MainActor
    func testRefreshSkipsObjectWillChangeWhenTrustUnchangedAndPublishesTransitions() {
        var trusted = false
        let notificationCenter = NotificationCenter()
        let manager = PermissionsManager(
            trustProvider: { trusted },
            notificationCenter: notificationCenter
        )

        var objectWillChangeCount = 0
        var publishedValues: [Bool] = []
        var cancellables = Set<AnyCancellable>()

        manager.objectWillChange
            .sink { objectWillChangeCount += 1 }
            .store(in: &cancellables)

        manager.$isAccessibilityTrusted
            .dropFirst()
            .sink { publishedValues.append($0) }
            .store(in: &cancellables)

        XCTAssertFalse(manager.isAccessibilityTrusted)

        for _ in 0..<5 {
            manager.refresh()
        }
        XCTAssertEqual(objectWillChangeCount, 0)
        XCTAssertTrue(publishedValues.isEmpty)

        trusted = true
        manager.refresh()
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertEqual(objectWillChangeCount, 1)
        XCTAssertEqual(publishedValues, [true])

        for _ in 0..<5 {
            manager.refresh()
        }
        XCTAssertEqual(objectWillChangeCount, 1)
        XCTAssertEqual(publishedValues, [true])

        trusted = false
        manager.refresh()
        XCTAssertFalse(manager.isAccessibilityTrusted)
        XCTAssertEqual(objectWillChangeCount, 2)
        XCTAssertEqual(publishedValues, [true, false])
    }

    @MainActor
    func testRequestAccessibilityPromptGuardsUnchangedTrust() {
        var trusted = false
        var promptTrusted = false
        let notificationCenter = NotificationCenter()
        let manager = PermissionsManager(
            trustProvider: { trusted },
            promptTrustProvider: { promptTrusted },
            notificationCenter: notificationCenter
        )

        var objectWillChangeCount = 0
        let cancellable = manager.objectWillChange.sink {
            objectWillChangeCount += 1
        }
        defer { cancellable.cancel() }

        manager.requestAccessibilityPrompt()
        XCTAssertFalse(manager.isAccessibilityTrusted)
        XCTAssertEqual(objectWillChangeCount, 0)

        promptTrusted = true
        trusted = true
        manager.requestAccessibilityPrompt()
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertEqual(objectWillChangeCount, 1)

        manager.requestAccessibilityPrompt()
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertEqual(objectWillChangeCount, 1)
    }

    @MainActor
    func testStartMonitoringStopsPollingTimerOnceTrustedAndSkipsTimerWhenAlreadyTrusted() async {
        var trusted = false
        var pollCount = 0
        let notificationCenter = NotificationCenter()
        let manager = PermissionsManager(
            trustProvider: {
                pollCount += 1
                return trusted
            },
            notificationCenter: notificationCenter
        )

        var objectWillChangeCount = 0
        let cancellable = manager.objectWillChange.sink {
            objectWillChangeCount += 1
        }
        defer {
            cancellable.cancel()
            manager.stopMonitoring()
        }

        manager.startMonitoring(interval: 0.02)
        XCTAssertTrue(manager.isPollingTimerActive)
        XCTAssertTrue(manager.hasDidBecomeActiveObserver)

        let baselinePolls = pollCount
        let polledWhileUntrusted = await waitUntil { pollCount >= baselinePolls + 2 }
        XCTAssertTrue(polledWhileUntrusted, "Expected polling timer to tick while untrusted")
        XCTAssertEqual(objectWillChangeCount, 0)
        XCTAssertTrue(manager.isPollingTimerActive)

        trusted = true
        let becameTrusted = await waitUntil { manager.isAccessibilityTrusted }
        XCTAssertTrue(becameTrusted, "Expected polling timer to detect granted trust")
        XCTAssertEqual(objectWillChangeCount, 1)
        XCTAssertFalse(manager.isPollingTimerActive, "Expected repeating timer to stop once trusted")

        let pollCountAfterTrusted = pollCount
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(pollCount, pollCountAfterTrusted, "Expected no idle timer polls after trust is granted")

        let alreadyTrustedManager = PermissionsManager(
            trustProvider: { true },
            notificationCenter: NotificationCenter()
        )
        defer { alreadyTrustedManager.stopMonitoring() }
        alreadyTrustedManager.startMonitoring(interval: 0.02)
        XCTAssertTrue(alreadyTrustedManager.isAccessibilityTrusted)
        XCTAssertFalse(alreadyTrustedManager.isPollingTimerActive)
        XCTAssertTrue(alreadyTrustedManager.hasDidBecomeActiveObserver)
    }

    @MainActor
    func testDidBecomeActiveRechecksTrustAndRestartsPollingOnRevocation() async {
        var trusted = true
        let notificationCenter = NotificationCenter()
        let manager = PermissionsManager(
            trustProvider: { trusted },
            notificationCenter: notificationCenter
        )

        var objectWillChangeCount = 0
        let cancellable = manager.objectWillChange.sink {
            objectWillChangeCount += 1
        }
        defer {
            cancellable.cancel()
            manager.stopMonitoring()
        }

        manager.startMonitoring(interval: 0.02)
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertFalse(manager.isPollingTimerActive)

        // Becoming active while still trusted emits nothing and keeps timer stopped
        notificationCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertFalse(manager.isPollingTimerActive)
        XCTAssertEqual(objectWillChangeCount, 0)

        // Revoking trust and returning to the app updates state and restarts polling
        trusted = false
        notificationCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertFalse(manager.isAccessibilityTrusted)
        XCTAssertTrue(manager.isPollingTimerActive)
        XCTAssertEqual(objectWillChangeCount, 1)

        // Re-granting trust is picked up by the restarted timer, which then stops again
        trusted = true
        let regranted = await waitUntil { manager.isAccessibilityTrusted }
        XCTAssertTrue(regranted, "Expected restarted polling timer to detect re-granted trust")
        XCTAssertFalse(manager.isPollingTimerActive)
        XCTAssertEqual(objectWillChangeCount, 2)

        // stopMonitoring removes the didBecomeActive observer
        manager.stopMonitoring()
        XCTAssertFalse(manager.hasDidBecomeActiveObserver)
        trusted = false
        notificationCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertFalse(manager.isPollingTimerActive)
    }

    @MainActor
    func testDeinitStopsTimerAndRemovesDidBecomeActiveObserver() async {
        var pollCount = 0
        let notificationCenter = NotificationCenter()

        var manager: PermissionsManager? = PermissionsManager(
            trustProvider: {
                pollCount += 1
                return false
            },
            notificationCenter: notificationCenter
        )
        manager?.startMonitoring(interval: 0.02)
        XCTAssertEqual(manager?.isPollingTimerActive, true)
        XCTAssertEqual(manager?.hasDidBecomeActiveObserver, true)

        manager = nil
        let countAfterDeinit = pollCount

        notificationCenter.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(
            pollCount, countAfterDeinit, "Expected deinit to invalidate timer and remove notification observer")
    }

    @MainActor
    func testRequestAccessibilityPromptFallsBackToSystemSettingsOnRepeatClick() {
        var trusted = false
        var promptCallCount = 0
        var openSettingsCount = 0
        let notificationCenter = NotificationCenter()

        let manager = PermissionsManager(
            trustProvider: { trusted },
            promptTrustProvider: {
                promptCallCount += 1
                return trusted
            },
            openAccessibilitySettingsHandler: {
                openSettingsCount += 1
            },
            notificationCenter: notificationCenter
        )

        // First click attempts the system prompt and does not open System Settings.
        manager.requestAccessibilityPrompt()
        XCTAssertEqual(promptCallCount, 1)
        XCTAssertEqual(openSettingsCount, 0)
        XCTAssertFalse(manager.isAccessibilityTrusted)

        // Repeat clicks while still untrusted fall back to opening Accessibility Settings.
        manager.requestAccessibilityPrompt()
        XCTAssertEqual(promptCallCount, 1)
        XCTAssertEqual(openSettingsCount, 1)
        XCTAssertFalse(manager.isAccessibilityTrusted)

        manager.requestAccessibilityPrompt()
        XCTAssertEqual(promptCallCount, 1)
        XCTAssertEqual(openSettingsCount, 2)

        // Once trust is granted, clicking detects the trusted state without opening Settings.
        trusted = true
        manager.requestAccessibilityPrompt()
        XCTAssertTrue(manager.isAccessibilityTrusted)
        XCTAssertEqual(openSettingsCount, 2)

        // If trust is later revoked, prompt once before falling back to Settings again.
        trusted = false
        manager.refresh()
        XCTAssertFalse(manager.isAccessibilityTrusted)

        manager.requestAccessibilityPrompt()
        XCTAssertEqual(promptCallCount, 2)
        XCTAssertEqual(openSettingsCount, 2)

        manager.requestAccessibilityPrompt()
        XCTAssertEqual(promptCallCount, 2)
        XCTAssertEqual(openSettingsCount, 3)
    }

    func testAutomationStatusMappingFromOSStatuses() {
        XCTAssertEqual(
            PermissionsManager.automationStatus(fromOSStatuses: [OSStatus(noErr)]),
            .granted
        )
        XCTAssertEqual(
            PermissionsManager.automationStatus(
                fromOSStatuses: [OSStatus(noErr), OSStatus(errAEEventNotPermitted)]
            ),
            .denied
        )
        XCTAssertEqual(
            PermissionsManager.automationStatus(
                fromOSStatuses: [OSStatus(errAEEventWouldRequireUserConsent)]
            ),
            .notDetermined
        )
        XCTAssertEqual(
            PermissionsManager.automationStatus(fromOSStatuses: [OSStatus(procNotFound)]),
            .unknown
        )
        XCTAssertEqual(
            PermissionsManager.automationStatus(fromOSStatuses: []),
            .unknown
        )
    }

    @MainActor
    func testRefreshAutomationStatusPublishesTransitionsFromBackgroundQueue() async {
        let currentStatus = PermissionsTestBox<AutomationPermissionStatus>(.denied)
        let observedBackgroundExecution = PermissionsTestBox(false)

        let checkQueue = DispatchQueue(label: "app.keyloo.tests.permissions.automation")
        let manager = PermissionsManager(
            trustProvider: { true },
            automationStatusProvider: {
                if !Thread.isMainThread {
                    observedBackgroundExecution.withLock { $0 = true }
                }
                return currentStatus.withLock { $0 }
            },
            automationCheckQueue: checkQueue,
            notificationCenter: NotificationCenter()
        )

        let becameDenied = await waitUntil { manager.automationStatus == .denied }
        XCTAssertTrue(becameDenied)
        XCTAssertEqual(manager.isAutomationGranted, false)
        XCTAssertTrue(
            observedBackgroundExecution.withLock { $0 },
            "Expected automation status check to execute off the main thread"
        )

        var changeCount = 0
        let cancellable = manager.objectWillChange.sink { changeCount += 1 }
        defer { cancellable.cancel() }

        // Refreshing with unchanged status must not emit duplicate objectWillChange.
        manager.refreshAutomationStatus()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(changeCount, 0)

        // Transitioning to .granted publishes once and flips isAutomationGranted to true.
        currentStatus.withLock { $0 = .granted }

        manager.refreshAutomationStatus()
        let becameGranted = await waitUntil { manager.automationStatus == .granted }
        XCTAssertTrue(becameGranted)
        XCTAssertEqual(manager.isAutomationGranted, true)
        XCTAssertEqual(changeCount, 1)

        // Transitioning to .notDetermined maps isAutomationGranted to nil.
        currentStatus.withLock { $0 = .notDetermined }

        manager.refreshAutomationStatus()
        let becameNotDetermined = await waitUntil { manager.automationStatus == .notDetermined }
        XCTAssertTrue(becameNotDetermined)
        XCTAssertNil(manager.isAutomationGranted)
        XCTAssertEqual(changeCount, 2)
    }

    func testAutomationPermissionStatusMapsToPermissionCardStatus() {
        let granted = PermissionCardStatus.forAutomationStatus(.granted)
        XCTAssertEqual(granted, .granted)
        XCTAssertEqual(granted.iconName, "checkmark.shield.fill")
        XCTAssertEqual(granted.badgeTitle, "Granted")
        XCTAssertEqual(granted.badgeTone, .success)

        let denied = PermissionCardStatus.forAutomationStatus(.denied)
        XCTAssertEqual(denied, .denied)
        XCTAssertEqual(denied.iconName, "exclamationmark.shield.fill")
        XCTAssertEqual(denied.badgeTitle, "Denied")
        XCTAssertEqual(denied.badgeTone, .destructive)

        let notDetermined = PermissionCardStatus.forAutomationStatus(.notDetermined)
        XCTAssertEqual(notDetermined, .perApp)
        XCTAssertEqual(notDetermined.iconName, "shield")
        XCTAssertEqual(notDetermined.badgeTitle, "Per-App")
        XCTAssertEqual(notDetermined.badgeTone, .accent)

        let unknown = PermissionCardStatus.forAutomationStatus(.unknown)
        XCTAssertEqual(unknown, .perApp)
        XCTAssertEqual(unknown.badgeTitle, "Per-App")
        XCTAssertEqual(unknown.badgeTone, .accent)
    }

    func testStatusBarIconStatePrecedence() {
        // Recording takes highest precedence, even when running or untrusted.
        let recordingUntrusted = StatusBarIconState.resolve(
            isRecording: true,
            isRunning: true,
            isAccessibilityTrusted: false
        )
        XCTAssertEqual(recordingUntrusted, .recording)
        XCTAssertEqual(recordingUntrusted.symbolName, "record.circle.fill")
        XCTAssertFalse(recordingUntrusted.isTemplate)

        // Running takes precedence over untrusted warning.
        let runningUntrusted = StatusBarIconState.resolve(
            isRecording: false,
            isRunning: true,
            isAccessibilityTrusted: false
        )
        XCTAssertEqual(runningUntrusted, .running)
        XCTAssertEqual(runningUntrusted.symbolName, "play.circle.fill")
        XCTAssertTrue(runningUntrusted.isTemplate)

        // Idle + untrusted shows Accessibility warning icon.
        let idleUntrusted = StatusBarIconState.resolve(
            isRecording: false,
            isRunning: false,
            isAccessibilityTrusted: false
        )
        XCTAssertEqual(idleUntrusted, .accessibilityWarning)
        XCTAssertEqual(idleUntrusted.symbolName, "exclamationmark.triangle.fill")
        XCTAssertFalse(idleUntrusted.isTemplate)

        // Idle + trusted shows normal idle icon.
        let idleTrusted = StatusBarIconState.resolve(
            isRecording: false,
            isRunning: false,
            isAccessibilityTrusted: true
        )
        XCTAssertEqual(idleTrusted, .idle)
        XCTAssertEqual(idleTrusted.symbolName, "command.square.fill")
        XCTAssertTrue(idleTrusted.isTemplate)
    }

    @MainActor
    func testAppStateEmitsStatusIconStateChangedOnAccessibilityTrustTransitions() throws {
        var trusted = false
        let manager = PermissionsManager(
            trustProvider: { trusted },
            notificationCenter: NotificationCenter()
        )

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-permissions-appstate-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)
        try persistence.save([])

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            permissions: manager
        )
        defer {
            manager.stopMonitoring()
            appState.eventMonitor.stop()
        }
        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            try? FileManager.default.removeItem(at: tempDir)
        }

        var statusIconUpdates = 0
        appState.onStatusIconStateChanged = {
            statusIconUpdates += 1
        }

        // Unchanged trust should not emit a status icon update.
        manager.refresh()
        XCTAssertEqual(statusIconUpdates, 0)

        // Transitioning false -> true emits onStatusIconStateChanged.
        trusted = true
        manager.refresh()
        XCTAssertEqual(statusIconUpdates, 1)

        // Repeated refresh while still trusted does not emit duplicate updates.
        manager.refresh()
        XCTAssertEqual(statusIconUpdates, 1)

        // Transitioning true -> false emits onStatusIconStateChanged.
        trusted = false
        manager.refresh()
        XCTAssertEqual(statusIconUpdates, 2)
    }
}
