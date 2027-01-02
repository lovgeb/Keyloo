import Foundation
import KeylooCore

extension AppState {
    public var selectedActionIDs: Set<UUID> {
        get { selectionStore.selectedActionIDs }
        set { selectionStore.selectedActionIDs = newValue }
    }

    public func insertAction(_ kind: MacroActionKind, in macroID: UUID, at index: Int) {
        mutateActions(in: macroID) { actions in
            let clampedIndex = max(0, min(index, actions.count))
            actions.insert(MacroAction(kind: kind), at: clampedIndex)
        }
    }

    public func duplicateAction(id actionID: UUID, in macroID: UUID) {
        mutateActions(in: macroID) { actions in
            guard let idx = actions.firstIndex(where: { $0.id == actionID }) else { return }
            var copy = actions[idx]
            copy.id = UUID()
            actions.insert(copy, at: idx + 1)
        }
    }

    public func toggleActionEnabled(id actionID: UUID, in macroID: UUID) {
        mutateSingleAction(id: actionID, in: macroID) { action in
            action.isEnabled.toggle()
        }
    }

    @discardableResult
    public func moveActionUp(id actionID: UUID, in macroID: UUID) -> Bool {
        moveAction(id: actionID, in: macroID, offset: -1)
    }

    @discardableResult
    public func moveActionDown(id actionID: UUID, in macroID: UUID) -> Bool {
        moveAction(id: actionID, in: macroID, offset: 1)
    }

    // MARK: - Selection & Clipboard Capabilities

    public var canCopySelectedActions: Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else { return false }
        return !resolvedSelectedActions(in: macroID).isEmpty
    }

    public var canCutSelectedActions: Bool {
        canCopySelectedActions
    }

    public var canPasteActions: Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else { return false }
        return macros.contains(where: { $0.id == macroID }) && actionClipboard.hasActions
    }

    public var canSelectAllActions: Bool {
        guard !isRecordingHotkey,
            let macroID = selectedMacroID,
            let macro = macros.first(where: { $0.id == macroID })
        else {
            return false
        }
        return !macro.actions.isEmpty
    }

    @discardableResult
    public func selectAllActions() -> Bool {
        guard !isRecordingHotkey,
            let macroID = selectedMacroID,
            let macro = macros.first(where: { $0.id == macroID }),
            !macro.actions.isEmpty
        else {
            return false
        }
        selectionStore.selectedActionIDs = Set(macro.actions.map(\.id))
        return true
    }

    public func clearActionSelection() {
        selectionStore.selectedActionIDs = []
    }

    func pruneActionSelection() {
        guard let macroID = selectedMacroID,
            let macro = macros.first(where: { $0.id == macroID })
        else {
            if !selectionStore.selectedActionIDs.isEmpty {
                selectionStore.selectedActionIDs = []
            }
            if selectionStore.focusedActionID != nil {
                selectionStore.focusedActionID = nil
            }
            return
        }
        let validIDs = Set(macro.actions.map(\.id))
        let pruned = selectionStore.selectedActionIDs.intersection(validIDs)
        if pruned != selectionStore.selectedActionIDs {
            selectionStore.selectedActionIDs = pruned
        }
        if let focusedID = selectionStore.focusedActionID, !validIDs.contains(focusedID) {
            selectionStore.focusedActionID = nil
        }
    }

    func hasSelectedOrFocusedActions(in macroID: UUID) -> Bool {
        !resolvedSelectedActionIDs(in: macroID).isEmpty
    }

    private func resolvedSelectedActionIDs(in macroID: UUID) -> Set<UUID> {
        guard let macro = macros.first(where: { $0.id == macroID }) else { return [] }
        let validIDs = Set(macro.actions.map(\.id))
        let selected = selectionStore.selectedActionIDs.intersection(validIDs)
        if !selected.isEmpty {
            return selected
        }
        if let focusedID = selectionStore.focusedActionID, validIDs.contains(focusedID) {
            return [focusedID]
        }
        return []
    }

    private func resolvedSelectedActions(in macroID: UUID) -> [MacroAction] {
        guard let macro = macros.first(where: { $0.id == macroID }) else { return [] }
        let ids = resolvedSelectedActionIDs(in: macroID)
        guard !ids.isEmpty else { return [] }
        return macro.actions.filter { ids.contains($0.id) }
    }

    // MARK: - Clipboard Copy, Cut, Paste

    @discardableResult
    public func copySelectedActions() -> Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else { return false }
        let actionsToCopy = resolvedSelectedActions(in: macroID)
        guard !actionsToCopy.isEmpty else { return false }
        return copyActionsToClipboard(actionsToCopy)
    }

    @discardableResult
    public func copyAction(id actionID: UUID, in macroID: UUID) -> Bool {
        guard !isRecordingHotkey,
            let action = macros.first(where: { $0.id == macroID })?.actions.first(where: { $0.id == actionID })
        else {
            return false
        }
        return copyActionsToClipboard([action])
    }

    @discardableResult
    private func copyActionsToClipboard(_ actionsToCopy: [MacroAction]) -> Bool {
        guard actionClipboard.writeActions(actionsToCopy) else { return false }
        selectionStore.incrementClipboardRevision()
        let count = actionsToCopy.count
        showToast("Copied \(count) step\(count == 1 ? "" : "s")")
        return true
    }

    @discardableResult
    public func cutSelectedActions() -> Bool {
        guard !isRecordingHotkey, let macroID = selectedMacroID else { return false }
        let actionsToCut = resolvedSelectedActions(in: macroID)
        guard !actionsToCut.isEmpty else { return false }
        return cutActionsToClipboard(actionsToCut, from: macroID)
    }

    @discardableResult
    public func cutAction(id actionID: UUID, in macroID: UUID) -> Bool {
        guard !isRecordingHotkey,
            let action = macros.first(where: { $0.id == macroID })?.actions.first(where: { $0.id == actionID })
        else {
            return false
        }
        return cutActionsToClipboard([action], from: macroID)
    }

    @discardableResult
    private func cutActionsToClipboard(_ actionsToCut: [MacroAction], from macroID: UUID) -> Bool {
        guard actionClipboard.writeActions(actionsToCut) else { return false }
        selectionStore.incrementClipboardRevision()
        let idsToRemove = Set(actionsToCut.map(\.id))
        mutateActions(in: macroID) { actions in
            actions.removeAll { idsToRemove.contains($0.id) }
        }
        selectionStore.selectedActionIDs.subtract(idsToRemove)
        if let focusedID = selectionStore.focusedActionID, idsToRemove.contains(focusedID) {
            selectionStore.focusedActionID = nil
        }
        let count = actionsToCut.count
        showToast("Cut \(count) step\(count == 1 ? "" : "s")", actionTitle: "Undo") { [weak self] in
            self?.performUndo(showConfirmationToast: false, preferredSelectionID: macroID)
        }
        return true
    }

    @discardableResult
    public func pasteActions(into macroID: UUID? = nil, at insertionIndex: Int? = nil) -> Bool {
        guard !isRecordingHotkey,
            let targetMacroID = macroID ?? selectedMacroID,
            let targetMacro = macros.first(where: { $0.id == targetMacroID }),
            let clipboardActions = actionClipboard.readActions(),
            !clipboardActions.isEmpty
        else {
            return false
        }

        var actionsToInsert: [MacroAction] = []
        var skippedRecursiveCount = 0
        for action in clipboardActions {
            if case .executeMacro(let calledMacroID) = action.kind,
                wouldCreateExecuteMacroCycle(from: targetMacroID, calling: calledMacroID)
            {
                skippedRecursiveCount += 1
                continue
            }
            var copy = action
            copy.id = UUID()
            actionsToInsert.append(copy)
        }

        guard !actionsToInsert.isEmpty else {
            showToast("Skipped recursive Run Macro step\(skippedRecursiveCount == 1 ? "" : "s")")
            return false
        }

        let resolvedIndex: Int = {
            if let insertionIndex {
                return max(0, min(insertionIndex, targetMacro.actions.count))
            }
            let selectedIDs = resolvedSelectedActionIDs(in: targetMacroID)
            if let lastSelectedIndex = targetMacro.actions.lastIndex(where: { selectedIDs.contains($0.id) }) {
                return lastSelectedIndex + 1
            }
            return targetMacro.actions.count
        }()

        mutateActions(in: targetMacroID) { actions in
            let clampedIndex = max(0, min(resolvedIndex, actions.count))
            actions.insert(contentsOf: actionsToInsert, at: clampedIndex)
        }

        if selectedMacroID == targetMacroID {
            selectionStore.selectedActionIDs = Set(actionsToInsert.map(\.id))
        }

        let pastedCount = actionsToInsert.count
        if skippedRecursiveCount > 0 {
            showToast(
                "Pasted \(pastedCount) step\(pastedCount == 1 ? "" : "s") "
                    + "(skipped \(skippedRecursiveCount) recursive Run Macro step"
                    + "\(skippedRecursiveCount == 1 ? "" : "s"))"
            )
        } else {
            showToast("Pasted \(pastedCount) step\(pastedCount == 1 ? "" : "s")")
        }
        return true
    }

    private func wouldCreateExecuteMacroCycle(from sourceMacroID: UUID, calling targetID: UUID) -> Bool {
        if targetID == sourceMacroID {
            return true
        }
        let macrosByID = Dictionary(uniqueKeysWithValues: macros.map { ($0.id, $0) })
        var visited: Set<UUID> = []
        var stack: [UUID] = [targetID]
        while let currentID = stack.popLast() {
            if currentID == sourceMacroID {
                return true
            }
            guard visited.insert(currentID).inserted,
                let macro = macrosByID[currentID]
            else {
                continue
            }
            for action in macro.actions {
                if case .executeMacro(let nextID) = action.kind {
                    stack.append(nextID)
                }
            }
        }
        return false
    }

    // MARK: - Atomic Bulk Step Mutations

    public func deleteActions(ids: Set<UUID>, from macroID: UUID) {
        guard !ids.isEmpty,
            let macro = macros.first(where: { $0.id == macroID })
        else {
            return
        }
        let matching = macro.actions.filter { ids.contains($0.id) }
        guard !matching.isEmpty else { return }

        mutateActions(in: macroID) { actions in
            actions.removeAll { ids.contains($0.id) }
        }
        selectionStore.selectedActionIDs.subtract(ids)
        if let focusedID = selectionStore.focusedActionID, ids.contains(focusedID) {
            selectionStore.focusedActionID = nil
        }

        let message =
            matching.count == 1
            ? "Deleted step \"\(matching[0].summary)\""
            : "Deleted \(matching.count) steps"
        showToast(message, actionTitle: "Undo") { [weak self] in
            self?.performUndo(showConfirmationToast: false, preferredSelectionID: macroID)
        }
    }

    public func duplicateActions(ids: Set<UUID>, in macroID: UUID) {
        guard !ids.isEmpty else { return }
        var duplicatedIDs: [UUID] = []
        mutateActions(in: macroID) { actions in
            let matchingIndices = actions.indices.filter { ids.contains(actions[$0].id) }
            guard let lastIndex = matchingIndices.last else { return }
            let copies: [MacroAction] = matchingIndices.map { idx in
                var copy = actions[idx]
                copy.id = UUID()
                return copy
            }
            duplicatedIDs = copies.map(\.id)
            actions.insert(contentsOf: copies, at: lastIndex + 1)
        }
        guard !duplicatedIDs.isEmpty else { return }
        if selectedMacroID == macroID {
            selectionStore.selectedActionIDs = Set(duplicatedIDs)
        }
        let count = duplicatedIDs.count
        showToast("Duplicated \(count) step\(count == 1 ? "" : "s")")
    }

    public func setActionsEnabled(_ isEnabled: Bool, ids: Set<UUID>, in macroID: UUID) {
        guard !ids.isEmpty else { return }
        var changedCount = 0
        mutateActions(in: macroID) { actions in
            for idx in actions.indices where ids.contains(actions[idx].id) {
                if actions[idx].isEnabled != isEnabled {
                    actions[idx].isEnabled = isEnabled
                    changedCount += 1
                }
            }
        }
        guard changedCount > 0 else { return }
        let verb = isEnabled ? "Enabled" : "Disabled"
        showToast("\(verb) \(changedCount) step\(changedCount == 1 ? "" : "s")")
    }

    public func canMoveSelectedActions(in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let macro = macros.first(where: { $0.id == macroID })
        else {
            return false
        }
        let selectedIDs = resolvedSelectedActionIDs(in: macroID)
        let indices = macro.actions.indices.filter { selectedIDs.contains(macro.actions[$0].id) }
        guard let firstIndex = indices.first, let lastIndex = indices.last else {
            return false
        }
        return offset < 0 ? firstIndex > 0 : lastIndex < macro.actions.count - 1
    }

    @discardableResult
    public func moveSelectedActions(in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0, canMoveSelectedActions(in: macroID, offset: offset) else {
            return false
        }
        let selectedIDs = resolvedSelectedActionIDs(in: macroID)
        var movedCount = 0
        mutateActions(in: macroID) { actions in
            let indices = actions.indices.filter { selectedIDs.contains(actions[$0].id) }
            guard !indices.isEmpty else { return }
            movedCount = indices.count
            if offset < 0 {
                for idx in 1..<actions.count
                where selectedIDs.contains(actions[idx].id) && !selectedIDs.contains(actions[idx - 1].id) {
                    actions.swapAt(idx, idx - 1)
                }
            } else {
                for idx in (0..<(actions.count - 1)).reversed()
                where selectedIDs.contains(actions[idx].id) && !selectedIDs.contains(actions[idx + 1].id) {
                    actions.swapAt(idx, idx + 1)
                }
            }
        }
        guard movedCount > 0 else { return false }
        let direction = offset < 0 ? "up" : "down"
        let label = movedCount == 1 ? "step" : "\(movedCount) steps"
        AccessibilityAnnouncer.shared.announce("Moved \(label) \(direction)", priority: .medium)
        return true
    }

    // MARK: - Recording Target Application

    func applyRecordedActions(
        _ result: (actions: [MacroAction], startedAt: Date?, stoppedAt: Date),
        for target: RecordingTarget
    ) -> Bool {
        switch target {
        case .newMacro:
            return false
        case .appendToMacro(let targetID):
            guard macros.contains(where: { $0.id == targetID }) else { return false }
            mutateMacro(id: targetID) { macro in
                macro.actions.append(contentsOf: result.actions)
                macro.startedRecordingAt = result.startedAt
                macro.stoppedRecordingAt = result.stoppedAt
            }
            selectedMacroID = targetID
            lastRecordedMacroID = targetID
            showToast("Added \(result.actions.count) recorded step(s)")
            return true
        case .insertInMacro(let targetID, let insertionIndex):
            guard macros.contains(where: { $0.id == targetID }) else { return false }
            mutateMacro(id: targetID) { macro in
                let clampedIndex = max(0, min(insertionIndex, macro.actions.count))
                macro.actions.insert(contentsOf: result.actions, at: clampedIndex)
                macro.startedRecordingAt = result.startedAt
                macro.stoppedRecordingAt = result.stoppedAt
            }
            selectedMacroID = targetID
            if !result.actions.isEmpty {
                selectionStore.selectedActionIDs = Set(result.actions.map(\.id))
            }
            lastRecordedMacroID = targetID
            showToast("Inserted \(result.actions.count) recorded step(s)")
            return true
        }
    }
}
