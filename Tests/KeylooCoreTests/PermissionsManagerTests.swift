import AppKit
import Combine
import Foundation
import XCTest

@testable import KeylooEngine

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
}
