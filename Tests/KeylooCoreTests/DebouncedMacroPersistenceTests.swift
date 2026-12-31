import Foundation
import KeylooCore
import XCTest

private final class WriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _writeCount = 0
    private var _activeWrites = 0
    private var _maxConcurrentWrites = 0
    private var _ranOnMainThread: [Bool] = []
    private var _writtenNames: [String] = []
    private var _results: [Bool] = []

    var writeCount: Int {
        lock.withLock { _writeCount }
    }

    var maxConcurrentWrites: Int {
        lock.withLock { _maxConcurrentWrites }
    }

    var ranOnMainThread: [Bool] {
        lock.withLock { _ranOnMainThread }
    }

    var writtenNames: [String] {
        lock.withLock { _writtenNames }
    }

    var results: [Bool] {
        lock.withLock { _results }
    }

    func beginWrite(firstMacroName: String, isMainThread: Bool) -> Int {
        lock.withLock {
            _writeCount += 1
            _activeWrites += 1
            _maxConcurrentWrites = max(_maxConcurrentWrites, _activeWrites)
            _ranOnMainThread.append(isMainThread)
            _writtenNames.append(firstMacroName)
            return _writeCount
        }
    }

    func endWrite() {
        lock.withLock {
            _activeWrites -= 1
        }
    }

    func recordResult(_ result: Result<Void, Error>) {
        lock.withLock {
            switch result {
            case .success:
                _results.append(true)
            case .failure:
                _results.append(false)
            }
        }
    }
}

private enum SimulatedPersistenceError: Error {
    case diskFull
}

private final class ErrorToggle: @unchecked Sendable {
    private let lock = NSLock()
    private var _shouldFail: Bool

    init(shouldFail: Bool) {
        self._shouldFail = shouldFail
    }

    var shouldFail: Bool {
        get { lock.withLock { _shouldFail } }
        set { lock.withLock { _shouldFail = newValue } }
    }
}

final class DebouncedMacroPersistenceTests: XCTestCase {
    func testRapidEditsCoalesceAndRunOffMainThread() throws {
        XCTAssertTrue(Thread.isMainThread)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-debounce-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)
        let recorder = WriteRecorder()
        let expectedFinalName = "Macro \(String(repeating: "x", count: 50))"
        let savedExpectation = expectation(description: "Coalesced background save completes")
        savedExpectation.assertForOverFulfill = false

        let writer = DebouncedMacroPersistence(
            debounceInterval: 0.2,
            queueLabel: "com.keyloo.test.coalesce",
            saveHandler: { macros in
                let name = macros.first?.name ?? ""
                _ = recorder.beginWrite(
                    firstMacroName: name,
                    isMainThread: Thread.isMainThread
                )
                defer { recorder.endWrite() }
                try store.save(macros)
                if name == expectedFinalName {
                    savedExpectation.fulfill()
                }
            },
            onSaveResult: { result in
                recorder.recordResult(result)
            }
        )

        var macro = Macro(
            name: "",
            actions: [MacroAction(kind: .typedText(text: ""))]
        )

        for step in 1...50 {
            macro.name = "Macro \(String(repeating: "x", count: step))"
            macro.actions[0].kind = .typedText(text: "Payload \(step)")
            writer.scheduleSave([macro])
        }

        // Zero synchronous writes should have happened on the main thread during the 50 keystrokes.
        XCTAssertEqual(recorder.writeCount, 0)
        XCTAssertTrue(writer.hasPendingSave)

        wait(for: [savedExpectation], timeout: 2.0)

        XCTAssertGreaterThanOrEqual(recorder.writeCount, 1)
        XCTAssertLessThanOrEqual(recorder.writeCount, 2)
        XCTAssertFalse(writer.hasPendingSave)
        XCTAssertTrue(recorder.ranOnMainThread.allSatisfy { !$0 })

        let reloaded = try store.load()
        XCTAssertEqual(reloaded, [macro])
    }

    func testOrderingUnderConcurrentSaveTriggersWritesFinalSnapshotLast() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-ordering-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)
        let recorder = WriteRecorder()

        let firstWriteEntered = DispatchSemaphore(value: 0)
        let releaseFirstWrite = DispatchSemaphore(value: 0)
        let finalWriteExpectation = expectation(description: "Final snapshot written last")

        let writer = DebouncedMacroPersistence(
            debounceInterval: 0.03,
            queueLabel: "com.keyloo.test.ordering",
            saveHandler: { macros in
                let name = macros.first?.name ?? ""
                let writeNumber = recorder.beginWrite(
                    firstMacroName: name,
                    isMainThread: Thread.isMainThread
                )
                defer { recorder.endWrite() }

                if writeNumber == 1 {
                    firstWriteEntered.signal()
                    _ = releaseFirstWrite.wait(timeout: .now() + 2.0)
                }

                try store.save(macros)

                if name == "Final Edit" {
                    finalWriteExpectation.fulfill()
                }
            }
        )

        let baseID = UUID()
        writer.scheduleSave([Macro(id: baseID, name: "Edit 0")])

        // Wait until write #1 is actively executing on the background writer queue.
        XCTAssertEqual(firstWriteEntered.wait(timeout: .now() + 2.0), .success)

        // Fire concurrent mutations while write #1 is still in flight.
        let group = DispatchGroup()
        for step in 1...25 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                writer.scheduleSave([Macro(id: baseID, name: "Edit \(step)")])
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 2.0), .success)

        // Submit the definitive final snapshot while write #1 is still blocked.
        writer.scheduleSave([Macro(id: baseID, name: "Final Edit")])

        // Allow write #1 to complete; subsequent writes must execute strictly after it.
        releaseFirstWrite.signal()

        wait(for: [finalWriteExpectation], timeout: 3.0)

        XCTAssertEqual(recorder.maxConcurrentWrites, 1)
        XCTAssertEqual(recorder.writtenNames.first, "Edit 0")
        XCTAssertEqual(recorder.writtenNames.last, "Final Edit")

        let reloaded = try store.load()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.name, "Final Edit")
    }

    func testFlushPersistsPendingDebouncedSaveSynchronouslyBeforeExit() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-flush-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("macros.json")
        let store = MacroStorePersistence(fileURL: storeURL)
        let writer = DebouncedMacroPersistence(
            persistence: store,
            debounceInterval: 5.0,
            queueLabel: "com.keyloo.test.flush"
        )

        let latest = [
            Macro(
                name: "Unsaved Before Quit",
                actions: [MacroAction(kind: .typedText(text: "must survive quit"))]
            )
        ]

        writer.scheduleSave(latest)
        XCTAssertTrue(writer.hasPendingSave)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path))

        // Simulate applicationWillTerminate flushing pending work synchronously.
        let flushResult = writer.flush()
        XCTAssertNotNil(flushResult)
        if case .failure(let error) = flushResult {
            XCTFail("Unexpected flush failure: \(error)")
        }

        XCTAssertFalse(writer.hasPendingSave)
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))
        let reloaded = try store.load()
        XCTAssertEqual(reloaded, latest)
    }

    func testCancelPendingSaveAndErrorReporting() throws {
        let recorder = WriteRecorder()
        let errorToggle = ErrorToggle(shouldFail: true)
        let firstResultExpectation = expectation(description: "Error callback fires")
        let secondResultExpectation = expectation(description: "Success callback fires")

        let writer = DebouncedMacroPersistence(
            debounceInterval: 0.05,
            queueLabel: "com.keyloo.test.errors",
            saveHandler: { macros in
                _ = recorder.beginWrite(
                    firstMacroName: macros.first?.name ?? "",
                    isMainThread: Thread.isMainThread
                )
                defer { recorder.endWrite() }
                if errorToggle.shouldFail {
                    throw SimulatedPersistenceError.diskFull
                }
            },
            onSaveResult: { result in
                recorder.recordResult(result)
                switch result {
                case .failure:
                    firstResultExpectation.fulfill()
                case .success:
                    secondResultExpectation.fulfill()
                }
            }
        )

        // Cancel prevents disk write.
        writer.scheduleSave([Macro(name: "Cancelled")])
        writer.cancelPendingSave()
        XCTAssertFalse(writer.hasPendingSave)
        XCTAssertNil(writer.flush())
        XCTAssertEqual(recorder.writeCount, 0)

        // Failed debounced save surfaces error via callback.
        writer.scheduleSave([Macro(name: "Will Fail")])
        wait(for: [firstResultExpectation], timeout: 2.0)

        // Subsequent immediate save succeeds and reports success.
        errorToggle.shouldFail = false
        let immediateResult = writer.saveImmediately([Macro(name: "Recovered")])
        if case .failure(let error) = immediateResult {
            XCTFail("Expected immediate save to succeed, got \(error)")
        }
        wait(for: [secondResultExpectation], timeout: 2.0)

        XCTAssertEqual(recorder.results, [false, true])
    }

    func testBenchmark50KeystrokesOn100MacroLibraryReducesLatencyAndWrites() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let syncStore = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("sync-macros.json"))
        let debouncedStore = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("debounced-macros.json"))

        let baseMacros: [Macro] = (0..<100).map { index in
            Macro(
                name: "Benchmark Macro \(index)",
                actions: [
                    MacroAction(kind: .typedText(text: "Typing sample payload for macro \(index)")),
                    MacroAction(kind: .pasteText(text: "Clipboard snippet \(index)", strategy: .customText)),
                    MacroAction(kind: .executeAppleScript(script: "return \"macro-\(index)\""))
                ],
                keyboardShortcut: index < 20 ? Keystroke(key: .a, modifiers: [.control, .option, .command]) : nil
            )
        }

        // Before: 50 synchronous writes on the calling (main) thread.
        var syncMacros = baseMacros
        var syncWriteCount = 0
        let syncStart = CFAbsoluteTimeGetCurrent()
        for step in 1...50 {
            syncMacros[0].name = "Edited Macro \(step)"
            syncMacros[0].actions[0].kind = .typedText(text: String(repeating: "a", count: step))
            try syncStore.save(syncMacros)
            syncWriteCount += 1
        }
        let syncElapsed = CFAbsoluteTimeGetCurrent() - syncStart

        // After: 50 debounced saves offloaded to the background writer.
        let recorder = WriteRecorder()
        let expectedFinalName = "Edited Macro 50"
        let savedExpectation = expectation(description: "Debounced benchmark write finishes")
        savedExpectation.assertForOverFulfill = false
        let writer = DebouncedMacroPersistence(
            debounceInterval: 0.15,
            queueLabel: "com.keyloo.test.benchmark",
            saveHandler: { macros in
                let name = macros.first?.name ?? ""
                _ = recorder.beginWrite(
                    firstMacroName: name,
                    isMainThread: Thread.isMainThread
                )
                defer { recorder.endWrite() }
                try debouncedStore.save(macros)
                if name == expectedFinalName {
                    savedExpectation.fulfill()
                }
            },
            onSaveResult: { result in
                recorder.recordResult(result)
            }
        )

        var debouncedMacros = baseMacros
        let debouncedStart = CFAbsoluteTimeGetCurrent()
        for step in 1...50 {
            debouncedMacros[0].name = "Edited Macro \(step)"
            debouncedMacros[0].actions[0].kind = .typedText(text: String(repeating: "a", count: step))
            writer.scheduleSave(debouncedMacros)
        }
        let debouncedMainThreadElapsed = CFAbsoluteTimeGetCurrent() - debouncedStart

        XCTAssertEqual(recorder.writeCount, 0)
        wait(for: [savedExpectation], timeout: 3.0)

        XCTAssertEqual(syncWriteCount, 50)
        XCTAssertGreaterThanOrEqual(recorder.writeCount, 1)
        XCTAssertLessThanOrEqual(recorder.writeCount, 2)
        XCTAssertLessThan(debouncedMainThreadElapsed, syncElapsed)
        XCTAssertEqual(try debouncedStore.load().first?.name, "Edited Macro 50")
    }
}
