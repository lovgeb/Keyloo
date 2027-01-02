import AppKit
import Foundation
import Keyloo
import KeylooCore
import KeylooEngine
import XCTest

private final class TestSecretStore: URLTriggerSecretStore {
    var secret: String?

    init(secret: String? = nil) {
        self.secret = secret
    }

    func loadSecret() throws -> String? { secret }
    func saveSecret(_ secret: String) throws { self.secret = secret }
}

private final class RecordingActionExecutor: MacroActionExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var executed: [MacroActionKind] = []

    func execute(action: MacroAction, in macro: Macro, isAborted: @Sendable () -> Bool) async throws {
        if isAborted() { throw MacroRunnerError.aborted }
        lock.withLock {
            executed.append(action.kind)
        }
    }

    func snapshot() -> [MacroActionKind] {
        lock.withLock { executed }
    }
}

final class KeysmithAndBackupRestoreTests: XCTestCase {
    // MARK: - Keysmith Import Adapter Tests

    func testKeysmithAdapterDecodesSupportedActionsShortcutsScopesAndUnsupportedWarnings() throws {
        let childID = UUID()
        let json = """
            {
              "macros": [
                {
                  "id": "\(childID.uuidString)",
                  "name": "Quick Helper",
                  "repeatCount": 2500,
                  "keyboardShortcut": {
                    "key": "k",
                    "modifiers": ["command", "option"]
                  },
                  "keyboardShortcutScope": {
                    "type": "app",
                    "bundleIdentifier": "com.apple.Notes",
                    "appName": "Notes"
                  },
                  "actions": [
                    { "type": "typedText", "text": "Hello from Keysmith" },
                    { "type": "wait", "seconds": 99999 },
                    { "type": "insertDate", "preset": "isoDate" },
                    { "type": "browserClick", "selector": "#submit" }
                  ]
                },
                {
                  "name": "Parent Workflow",
                  "keyboardShortcut": {
                    "keyCode": 36,
                    "modifiers": ["cmd", "shift"]
                  },
                  "keyboardShortcutScope": {
                    "type": "website",
                    "host": "https://www.GitHub.com/lovgeb/Keyloo"
                  },
                  "actions": [
                    { "type": "activateApp", "bundleIdentifier": "com.apple.Safari", "name": "Safari" },
                    { "type": "executeMacro", "macroID": "\(childID.uuidString)" },
                    { "type": "openURL", "url": "https://example.com", "browserBundleID": "com.apple.Safari" },
                    { "type": "appleScript", "script": "beep" },
                    { "type": "appleShortcut", "shortcutName": "Daily Brief" },
                    { "type": "chromeExtensionAction", "command": "focusTab" }
                  ]
                }
              ]
            }
            """

        let result = try KeysmithImportAdapter.decode(data: Data(json.utf8))
        XCTAssertEqual(result.bundle.macros.count, 2)
        XCTAssertEqual(result.unsupportedActionWarnings.count, 2)

        let helper = result.bundle.macros[0]
        XCTAssertEqual(helper.id, childID)
        XCTAssertEqual(helper.name, "Quick Helper")
        XCTAssertEqual(helper.repeatCount, MacroLimits.maxRepeatCount)
        XCTAssertEqual(helper.keyboardShortcut, Keystroke(key: .k, modifiers: [.command, .option]))
        XCTAssertEqual(helper.keyboardShortcutScope, .app(bundleID: "com.apple.Notes", appName: "Notes"))
        XCTAssertFalse(helper.allowURLTrigger)
        XCTAssertEqual(helper.actions.count, 3)
        XCTAssertEqual(helper.actions[0].kind, .typedText(text: "Hello from Keysmith"))
        XCTAssertEqual(helper.actions[1].kind, .manualWait(seconds: MacroLimits.maxWaitSeconds))
        XCTAssertEqual(helper.actions[2].kind, .insertDate(format: .isoDate))

        let parent = result.bundle.macros[1]
        XCTAssertEqual(parent.keyboardShortcut, Keystroke(key: .return, modifiers: [.command, .shift]))
        XCTAssertEqual(parent.keyboardShortcutScope, .website(host: "github.com"))
        XCTAssertEqual(parent.actions.count, 5)
        XCTAssertEqual(
            parent.actions[0].kind,
            .activateApp(app: AppReference(bundleID: "com.apple.Safari", name: "Safari"), windowTitle: nil)
        )
        XCTAssertEqual(parent.actions[1].kind, .executeMacro(macroID: childID))

        let warningTypes = Set(result.unsupportedActionWarnings.map(\.actionType))
        XCTAssertTrue(warningTypes.contains("browserClick"))
        XCTAssertTrue(warningTypes.contains("chromeExtensionAction"))

        // Passing the decoded Keysmith bundle through MacroImporter preserves security guardrails
        let plan = MacroImporter.prepareImport(
            bundle: result.bundle,
            existingMacros: [],
            installedBundleIDs: ["com.apple.Safari"],
            allowedBrowserBundleIDs: ["com.apple.Safari"],
            mode: .importAsCopies,
            sourceFormat: .keysmith,
            unsupportedActionWarnings: result.unsupportedActionWarnings
        )
        XCTAssertEqual(plan.sourceFormat, .keysmith)
        XCTAssertEqual(plan.unsupportedActionWarnings.count, 2)
        XCTAssertTrue(plan.hasHighRiskActions)
        XCTAssertTrue(plan.securityWarnings.contains { $0.kind == .appleScript })
        XCTAssertTrue(plan.securityWarnings.contains { $0.kind == .appleShortcut })
        XCTAssertTrue(plan.securityWarnings.contains { $0.kind == .openURL })
        // Parent runs AppleScript + Apple Shortcut -> hotkey stripped
        XCTAssertNil(plan.importedMacros[1].keyboardShortcut)
        // Safe helper keeps its hotkey
        XCTAssertEqual(plan.importedMacros[0].keyboardShortcut, Keystroke(key: .k, modifiers: [.command, .option]))
    }

    func testKeysmithAdapterEnforcesSizeAndMacroCountLimits() throws {
        let oversized = Data(repeating: 0x20, count: MacroLimits.maxBundleFileSizeBytes + 1)
        XCTAssertThrowsError(try KeysmithImportAdapter.decode(data: oversized)) { error in
            guard case MacroStoreError.bundleTooLarge = error else {
                XCTFail("Expected bundleTooLarge, got \(error)")
                return
            }
        }

        let tooManyArray = (0..<(MacroLimits.maxMacrosPerBundle + 1))
            .map { "{\"name\":\"M\($0)\",\"actions\":[]}" }
            .joined(separator: ",")
        let tooManyData = Data("{\"macros\":[\(tooManyArray)]}".utf8)
        XCTAssertThrowsError(try KeysmithImportAdapter.decode(data: tooManyData)) { error in
            guard case MacroStoreError.tooManyMacrosInBundle = error else {
                XCTFail("Expected tooManyMacrosInBundle, got \(error)")
                return
            }
        }
    }

    func testLoadImportBundleSupportsKeysmithAndKeylooFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-import-formats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = MacroStorePersistence(fileURL: tempDir.appendingPathComponent("macros.json"))

        let keysmithURL = tempDir.appendingPathComponent("library.keysmith")
        let keysmithJSON = """
            {
              "name": "Single Keysmith Macro",
              "actions": [
                { "type": "typedText", "text": "migrated" },
                { "type": "unsupportedWebStep" }
              ]
            }
            """
        try Data(keysmithJSON.utf8).write(to: keysmithURL)

        let loadedKeysmith = try store.loadImportBundle(from: keysmithURL)
        XCTAssertEqual(loadedKeysmith.sourceFormat, .keysmith)
        XCTAssertEqual(loadedKeysmith.bundle.macros.count, 1)
        XCTAssertEqual(loadedKeysmith.bundle.macros[0].name, "Single Keysmith Macro")
        XCTAssertEqual(loadedKeysmith.unsupportedActionWarnings.count, 1)

        let keylooURL = tempDir.appendingPathComponent("backup.keyloo")
        let keylooMacro = Macro(name: "Native Backup", actions: [MacroAction(kind: .typedText(text: "ok"))])
        try store.exportBundle(MacroExportBundle(macros: [keylooMacro]), to: keylooURL)

        let loadedKeyloo = try store.loadImportBundle(from: keylooURL)
        XCTAssertEqual(loadedKeyloo.sourceFormat, .keyloo)
        XCTAssertEqual(loadedKeyloo.bundle.macros, [keylooMacro])
        XCTAssertTrue(loadedKeyloo.unsupportedActionWarnings.isEmpty)
    }

    // MARK: - ID-Safe Restore, Duplicate Resolution, and Hotkey Revalidation Tests

    func testRestoreBackupPreservesIDsNestedReferencesAndRevalidatesReplacedHotkeys() {
        let childID = UUID()
        let parentID = UUID()
        let unrelatedID = UUID()

        let sharedHotkey = Keystroke(key: .b, modifiers: [.control, .option, .command])
        let parentHotkey = Keystroke(key: .p, modifiers: [.control, .option, .command])
        let unrelatedHotkey = Keystroke(key: .u, modifiers: [.control, .option, .command])

        let existingChild = Macro(
            id: childID,
            name: "Backup Child",
            actions: [MacroAction(kind: .typedText(text: "old"))],
            keyboardShortcut: sharedHotkey,
            keyboardShortcutScope: .global
        )
        let existingUnrelated = Macro(
            id: unrelatedID,
            name: "Unrelated Local",
            actions: [MacroAction(kind: .typedText(text: "stay"))],
            keyboardShortcut: unrelatedHotkey,
            keyboardShortcutScope: .global
        )

        let backupChild = Macro(
            id: childID,
            name: "Backup Child",
            actions: [MacroAction(kind: .typedText(text: "restored"))],
            keyboardShortcut: sharedHotkey,
            keyboardShortcutScope: .global,
            allowURLTrigger: true
        )
        let backupParent = Macro(
            id: parentID,
            name: "Backup Parent",
            actions: [MacroAction(kind: .executeMacro(macroID: childID))],
            keyboardShortcut: parentHotkey,
            keyboardShortcutScope: .global,
            allowURLTrigger: true
        )

        // Default restoreBackup: replaces matching existingChild, preserves both UUIDs,
        // keeps hotkeys without self-conflict, and keeps allowURLTrigger FALSE unless explicitly opted in.
        let defaultRestorePlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [backupParent, backupChild]),
            existingMacros: [existingChild, existingUnrelated],
            installedBundleIDs: [],
            mode: .restoreBackup,
            sourceFormat: .keyloo,
            restoreURLTriggerFlags: false
        )

        XCTAssertEqual(defaultRestorePlan.mode, .restoreBackup)
        XCTAssertEqual(defaultRestorePlan.duplicateCount, 1)
        XCTAssertEqual(defaultRestorePlan.replaceCount, 1)
        XCTAssertEqual(defaultRestorePlan.restorableURLTriggerCount, 2)
        XCTAssertTrue(defaultRestorePlan.hotkeyConflicts.isEmpty, "Replaced macro must not trigger a self-conflict")
        XCTAssertTrue(defaultRestorePlan.strippedHotkeys.isEmpty)

        let restoredParent = defaultRestorePlan.importedMacros[0]
        let restoredChild = defaultRestorePlan.importedMacros[1]
        XCTAssertEqual(restoredParent.id, parentID)
        XCTAssertEqual(restoredChild.id, childID)
        XCTAssertEqual(restoredParent.keyboardShortcut, parentHotkey)
        XCTAssertEqual(restoredChild.keyboardShortcut, sharedHotkey)
        XCTAssertFalse(restoredParent.allowURLTrigger)
        XCTAssertFalse(restoredChild.allowURLTrigger)
        XCTAssertEqual(restoredParent.actions[0].kind, .executeMacro(macroID: childID))

        // Opt-in restoreURLTriggerFlags restores allowURLTrigger on macros that had it enabled in the backup
        let optInPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [backupParent, backupChild]),
            existingMacros: [existingChild, existingUnrelated],
            installedBundleIDs: [],
            mode: .restoreBackup,
            sourceFormat: .keyloo,
            restoreURLTriggerFlags: true
        )
        XCTAssertTrue(optInPlan.restoreURLTriggerFlags)
        XCTAssertTrue(optInPlan.importedMacros[0].allowURLTrigger)
        XCTAssertTrue(optInPlan.importedMacros[1].allowURLTrigger)

        let merged = MacroImporter.applyImportPlan(optInPlan, to: [existingChild, existingUnrelated])
        XCTAssertEqual(merged.count, 3)
        let mergedChild = merged.first { $0.id == childID }
        XCTAssertEqual(mergedChild?.actions.first?.kind, .typedText(text: "restored"))
        XCTAssertEqual(mergedChild?.keyboardShortcut, sharedHotkey)
        XCTAssertEqual(mergedChild?.allowURLTrigger, true)
        XCTAssertTrue(merged.contains { $0.id == parentID })
        XCTAssertTrue(merged.contains { $0.id == unrelatedID })
    }

    func testDuplicateDetectionByNameAndActionCountSupportsSkipReplaceAndKeepBoth() {
        let existingID = UUID()
        let existing = Macro(
            id: existingID,
            name: "Daily Standup",
            actions: [MacroAction(kind: .typedText(text: "v1"))],
            keyboardShortcut: Keystroke(key: .s, modifiers: [.control, .option, .command])
        )
        let incomingSameName = Macro(
            id: UUID(),
            name: "  daily standup ",
            actions: [MacroAction(kind: .typedText(text: "v2"))],
            keyboardShortcut: Keystroke(key: .s, modifiers: [.control, .option, .command])
        )

        // 1. Skip
        let skipPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [incomingSameName]),
            existingMacros: [existing],
            installedBundleIDs: [],
            mode: .restoreBackup,
            duplicateResolutions: [0: .skip]
        )
        XCTAssertEqual(skipPlan.items[0].duplicateMatch?.reason, .matchingNameAndActionCount)
        XCTAssertEqual(skipPlan.items[0].resolution, .skip)
        XCTAssertEqual(skipPlan.activeImportCount, 0)
        XCTAssertEqual(skipPlan.skipCount, 1)
        XCTAssertEqual(MacroImporter.applyImportPlan(skipPlan, to: [existing]), [existing])

        // 2. Replace Existing
        let replacePlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [incomingSameName]),
            existingMacros: [existing],
            installedBundleIDs: [],
            mode: .restoreBackup,
            duplicateResolutions: [0: .replaceExisting]
        )
        XCTAssertEqual(replacePlan.replaceCount, 1)
        XCTAssertTrue(replacePlan.hotkeyConflicts.isEmpty)
        let replacedResult = MacroImporter.applyImportPlan(replacePlan, to: [existing])
        XCTAssertEqual(replacedResult.count, 1)
        XCTAssertEqual(replacedResult[0].id, incomingSameName.id)
        XCTAssertEqual(replacedResult[0].actions[0].kind, .typedText(text: "v2"))
        XCTAssertEqual(
            replacedResult[0].keyboardShortcut,
            Keystroke(key: .s, modifiers: [.control, .option, .command])
        )

        // 3. Keep Both -> assigns fresh UUID and strips duplicate hotkey against surviving existing macro
        let keepBothPlan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [incomingSameName]),
            existingMacros: [existing],
            installedBundleIDs: [],
            mode: .restoreBackup,
            duplicateResolutions: [0: .keepBoth]
        )
        XCTAssertEqual(keepBothPlan.activeImportCount, 1)
        XCTAssertEqual(keepBothPlan.hotkeyConflicts.count, 1)
        XCTAssertNil(keepBothPlan.importedMacros[0].keyboardShortcut)
        let keptBothResult = MacroImporter.applyImportPlan(keepBothPlan, to: [existing])
        XCTAssertEqual(keptBothResult.count, 2)
        XCTAssertEqual(Set(keptBothResult.map(\.id)).count, 2)
    }

    func testDuplicateDetectionPrecedenceNormalizationAndEmptyNames() {
        let duplicateID = UUID()
        let firstNameID = UUID()
        let secondNameID = UUID()
        let differentCountID = UUID()
        let overlapNameID = UUID()
        let overlapTargetID = UUID()

        let existingMacros = [
            Macro(
                id: duplicateID,
                name: "First Duplicate UUID",
                actions: [MacroAction(kind: .typedText(text: "first-uuid"))]
            ),
            Macro(
                id: duplicateID,
                name: "Second Duplicate UUID",
                actions: [MacroAction(kind: .typedText(text: "second-uuid"))]
            ),
            Macro(
                id: overlapNameID,
                name: "Overlap Name",
                actions: [MacroAction(kind: .typedText(text: "overlap-name"))]
            ),
            Macro(
                id: overlapTargetID,
                name: "Unrelated Name",
                actions: [
                    MacroAction(kind: .typedText(text: "a")),
                    MacroAction(kind: .typedText(text: "b"))
                ]
            ),
            Macro(
                id: firstNameID,
                name: "  \tCafé Standup\n ",
                actions: [
                    MacroAction(kind: .typedText(text: "step-1")),
                    MacroAction(kind: .typedText(text: "step-2"))
                ]
            ),
            Macro(
                id: secondNameID,
                name: "CAFÉ STANDUP",
                actions: [
                    MacroAction(kind: .typedText(text: "other-1")),
                    MacroAction(kind: .typedText(text: "other-2"))
                ]
            ),
            Macro(
                id: differentCountID,
                name: "café standup",
                actions: [MacroAction(kind: .typedText(text: "single"))]
            ),
            Macro(
                id: UUID(),
                name: "",
                actions: [MacroAction(kind: .typedText(text: "empty"))]
            ),
            Macro(
                id: UUID(),
                name: "   \t\n  ",
                actions: [MacroAction(kind: .typedText(text: "whitespace"))]
            )
        ]

        let incomingMacros = [
            // 0: Matches first existing macro with duplicateID
            Macro(
                id: duplicateID,
                name: "Incoming Same UUID",
                actions: []
            ),
            // 1: ID match takes precedence over earlier name-and-action-count match
            Macro(
                id: overlapTargetID,
                name: "Overlap Name",
                actions: [MacroAction(kind: .typedText(text: "overlap"))]
            ),
            // 2: Matches first existing macro with trimmed/case-folded name and 2 actions
            Macro(
                id: UUID(),
                name: "\n  café standup\t",
                actions: [
                    MacroAction(kind: .typedText(text: "x")),
                    MacroAction(kind: .typedText(text: "y"))
                ]
            ),
            // 3: Same folded name with 1 action matches differentCountID
            Macro(
                id: UUID(),
                name: "CAFÉ STANDUP",
                actions: [MacroAction(kind: .typedText(text: "z"))]
            ),
            // 4: Empty name never matches by name-and-action-count
            Macro(
                id: UUID(),
                name: "",
                actions: [MacroAction(kind: .typedText(text: "new-empty"))]
            ),
            // 5: Whitespace-only name never matches by name-and-action-count
            Macro(
                id: UUID(),
                name: " \n\t ",
                actions: [MacroAction(kind: .typedText(text: "new-ws"))]
            )
        ]

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: incomingMacros),
            existingMacros: existingMacros,
            installedBundleIDs: [],
            mode: .restoreBackup
        )

        XCTAssertEqual(plan.items.count, 6)
        XCTAssertEqual(
            plan.items[0].duplicateMatch,
            MacroImportDuplicateMatch(
                existingMacroID: duplicateID,
                existingMacroName: "First Duplicate UUID",
                reason: .matchingID
            )
        )
        XCTAssertEqual(
            plan.items[1].duplicateMatch,
            MacroImportDuplicateMatch(
                existingMacroID: overlapTargetID,
                existingMacroName: "Unrelated Name",
                reason: .matchingID
            )
        )
        XCTAssertEqual(
            plan.items[2].duplicateMatch,
            MacroImportDuplicateMatch(
                existingMacroID: firstNameID,
                existingMacroName: "  \tCafé Standup\n ",
                reason: .matchingNameAndActionCount
            )
        )
        XCTAssertEqual(
            plan.items[3].duplicateMatch,
            MacroImportDuplicateMatch(
                existingMacroID: differentCountID,
                existingMacroName: "café standup",
                reason: .matchingNameAndActionCount
            )
        )
        XCTAssertNil(plan.items[4].duplicateMatch)
        XCTAssertNil(plan.items[5].duplicateMatch)
    }

    func testApplyImportPlanMultiItemReplacementsAndIDUpdates() {
        let id0 = UUID()
        let id1 = UUID()
        let id2 = UUID()
        let reassignedID = UUID()
        let finalID = UUID()
        let addedID = UUID()

        let existing0 = Macro(
            id: id0,
            name: "Alpha",
            actions: [MacroAction(kind: .typedText(text: "old-0"))]
        )
        let existing1 = Macro(
            id: id1,
            name: "Beta",
            actions: [MacroAction(kind: .typedText(text: "old-1"))]
        )
        let existing2 = Macro(
            id: id2,
            name: "Gamma",
            actions: [MacroAction(kind: .typedText(text: "old-2"))]
        )

        let incomingReplace0 = Macro(
            id: reassignedID,
            name: "  alpha ",
            actions: [MacroAction(kind: .typedText(text: "new-0"))]
        )
        let incomingSkip1 = Macro(
            id: id1,
            name: "Beta",
            actions: [MacroAction(kind: .typedText(text: "skipped-1"))]
        )
        let incomingReplace2 = Macro(
            id: id2,
            name: "Gamma Updated",
            actions: [MacroAction(kind: .typedText(text: "new-2"))]
        )
        let incomingAdded = Macro(
            id: addedID,
            name: "Delta",
            actions: [MacroAction(kind: .typedText(text: "added"))]
        )

        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [incomingReplace2, incomingReplace0, incomingSkip1, incomingAdded]),
            existingMacros: [existing0, existing1, existing2],
            installedBundleIDs: [],
            mode: .restoreBackup,
            duplicateResolutions: [2: .skip]
        )

        let merged = MacroImporter.applyImportPlan(plan, to: [existing0, existing1, existing2])
        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(merged[0].id, addedID)
        XCTAssertEqual(merged[1].id, reassignedID)
        XCTAssertEqual(merged[1].actions.first?.kind, .typedText(text: "new-0"))
        XCTAssertEqual(merged[2].id, id1)
        XCTAssertEqual(merged[2].actions.first?.kind, .typedText(text: "old-1"))
        XCTAssertEqual(merged[3].id, id2)
        XCTAssertEqual(merged[3].actions.first?.kind, .typedText(text: "new-2"))

        // Chained replacements where the second item targets the UUID introduced by the first replacement
        let step1Macro = Macro(
            id: reassignedID,
            name: "Step 1",
            actions: [MacroAction(kind: .typedText(text: "step-1"))]
        )
        let step2Macro = Macro(
            id: finalID,
            name: "Step 2",
            actions: [MacroAction(kind: .typedText(text: "step-2"))]
        )
        let chainedPlan = MacroImportPlan(
            importedMacros: [step1Macro, step2Macro],
            idMapping: [:],
            hotkeyConflicts: [],
            missingAppBundleIDs: [],
            items: [
                MacroImportItem(
                    index: 0,
                    originalMacroID: reassignedID,
                    macro: step1Macro,
                    duplicateMatch: MacroImportDuplicateMatch(
                        existingMacroID: id0,
                        existingMacroName: "Alpha",
                        reason: .matchingNameAndActionCount
                    ),
                    resolution: .replaceExisting
                ),
                MacroImportItem(
                    index: 1,
                    originalMacroID: finalID,
                    macro: step2Macro,
                    duplicateMatch: MacroImportDuplicateMatch(
                        existingMacroID: reassignedID,
                        existingMacroName: "Step 1",
                        reason: .matchingID
                    ),
                    resolution: .replaceExisting
                )
            ]
        )

        let chainedResult = MacroImporter.applyImportPlan(chainedPlan, to: [existing0, existing1])
        XCTAssertEqual(chainedResult.count, 2)
        XCTAssertEqual(chainedResult[0].id, finalID)
        XCTAssertEqual(chainedResult[0].name, "Step 2")
        XCTAssertEqual(chainedResult[1].id, id1)
    }

    // MARK: - End-to-End AppState URL Trigger & Undo Verification

    @MainActor
    func testRestoredBackupPreservesURLTriggerExecutionAndSupportsAtomicUndo() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keyloo-restore-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let storeURL = tempDir.appendingPathComponent("macros.json")
        let persistence = MacroStorePersistence(fileURL: storeURL)

        let originalID = UUID()
        let existingMacro = Macro(
            id: originalID,
            name: "Launcher Trigger",
            actions: [MacroAction(kind: .typedText(text: "before"))],
            allowURLTrigger: false
        )
        try persistence.save([existingMacro])

        let suiteName = "app.keyloo.restore.tests.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let secret = MacroURLParser.generateSecretToken()
        let secretStore = TestSecretStore(secret: secret)
        let pasteboard = NSPasteboard.withUniqueName()
        let executor = RecordingActionExecutor()
        let runner = MacroRunner(executor: executor)

        let appState = AppState(
            persistence: persistence,
            persistenceDebounceInterval: 60.0,
            userDefaults: userDefaults,
            urlTriggerSecretStore: secretStore,
            pasteboard: pasteboard,
            runner: runner
        )
        appState.undoRedo.clear()
        appState.persistenceWriter.cancelPendingSave()
        appState.preferences.enableURLTriggers = true
        appState.preferences.confirmURLTriggers = false

        let writer = appState.persistenceWriter
        addTeardownBlock {
            writer.cancelPendingSave()
            pasteboard.releaseGlobally()
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let backupMacro = Macro(
            id: originalID,
            name: "Launcher Trigger",
            actions: [MacroAction(kind: .typedText(text: "restored-via-backup"))],
            allowURLTrigger: true
        )
        let plan = MacroImporter.prepareImport(
            bundle: MacroExportBundle(macros: [backupMacro]),
            existingMacros: appState.macros,
            installedBundleIDs: [],
            mode: .restoreBackup,
            sourceFormat: .keyloo,
            restoreURLTriggerFlags: true
        )

        appState.pendingImportPlan = plan
        appState.confirmPendingImport(keepSafeHotkeys: true)

        XCTAssertEqual(appState.macros.count, 1)
        XCTAssertEqual(appState.macros[0].id, originalID)
        XCTAssertTrue(appState.macros[0].allowURLTrigger)

        // Existing keyloo://run-macro/<uuid>?token=<secret> URL executes the restored macro
        let triggerURL = MacroURLParser.makeRunURL(for: backupMacro, token: secret)
        appState.handleIncomingURL(triggerURL)

        // Wait briefly for the async MacroRunner task to execute the single mock action
        for _ in 0..<20 {
            if !executor.snapshot().isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(executor.snapshot(), [.typedText(text: "restored-via-backup")])

        // Atomic undo reverts the restored macro back to pre-import state
        XCTAssertTrue(appState.canUndo)
        appState.undo()
        XCTAssertEqual(appState.macros.count, 1)
        XCTAssertEqual(appState.macros[0].actions[0].kind, .typedText(text: "before"))
        XCTAssertFalse(appState.macros[0].allowURLTrigger)
    }
}
