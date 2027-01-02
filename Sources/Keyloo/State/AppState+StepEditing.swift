import Foundation
import KeylooCore

extension AppState {
    public func addAction(_ kind: MacroActionKind, to macroID: UUID) {
        mutateActions(in: macroID) { actions in
            actions.append(MacroAction(kind: kind))
        }
    }

    public func updateAction(_ action: MacroAction, in macroID: UUID, coalescingKey: String? = nil) {
        mutateSingleAction(id: action.id, in: macroID, coalescingKey: coalescingKey) { current in
            current = action
        }
    }

    public func deleteAction(id actionID: UUID, from macroID: UUID) {
        let deletedAction = macros.first(where: { $0.id == macroID })?.actions.first(where: { $0.id == actionID })
        guard let deletedAction else { return }
        mutateActions(in: macroID) { actions in
            actions.removeAll { $0.id == actionID }
        }
        if focusedActionID == actionID { focusedActionID = nil }
        showToast("Deleted step \"\(deletedAction.summary)\"", actionTitle: "Undo") { [weak self] in
            self?.performUndo(showConfirmationToast: false, preferredSelectionID: macroID)
        }
    }

    public func canMoveAction(id actionID: UUID, in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let macroIndex = macros.firstIndex(where: { $0.id == macroID }),
            let currentIndex = macros[macroIndex].actions.firstIndex(where: { $0.id == actionID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        return targetIndex >= 0 && targetIndex < macros[macroIndex].actions.count
    }

    @discardableResult
    public func moveAction(id actionID: UUID, in macroID: UUID, offset: Int) -> Bool {
        guard offset != 0,
            let macroIndex = macros.firstIndex(where: { $0.id == macroID }),
            let currentIndex = macros[macroIndex].actions.firstIndex(where: { $0.id == actionID })
        else {
            return false
        }
        let targetIndex = currentIndex + offset
        guard targetIndex >= 0 && targetIndex < macros[macroIndex].actions.count else {
            return false
        }
        let destination = offset > 0 ? targetIndex + 1 : targetIndex
        moveActions(in: macroID, from: IndexSet(integer: currentIndex), to: destination)
        return true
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
}
