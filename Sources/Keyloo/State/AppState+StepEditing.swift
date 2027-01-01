import Foundation
import KeylooCore

extension AppState {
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
