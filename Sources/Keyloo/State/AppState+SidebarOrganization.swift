import Foundation
import KeylooCore

extension AppState {
    /// Returns the ordered macro IDs belonging to the same visual sidebar section as `macroID`
    /// under the current `groupingMode`, preserving `macros` manual order.
    public func reorderableSectionMacroIDs(containing macroID: UUID) -> [UUID]? {
        guard let target = macros.first(where: { $0.id == macroID }) else {
            return nil
        }
        if target.isPinned {
            return macros.filter(\.isPinned).map(\.id)
        }
        switch searchStore.groupingMode {
        case .flat:
            return macros.filter { !$0.isPinned }.map(\.id)
        case .byScope:
            let targetSectionID = Self.scopeSectionID(for: target.keyboardShortcutScope)
            return macros.filter { macro in
                !macro.isPinned && Self.scopeSectionID(for: macro.keyboardShortcutScope) == targetSectionID
            }
            .map(\.id)
        }
    }

    /// Reorders macros within a single visual sidebar section by replacing only the array slots
    /// currently occupied by `sectionMacroIDs`, leaving macros in all other sections untouched.
    public func moveMacros(inSectionMacroIDs sectionMacroIDs: [UUID], from source: IndexSet, to destination: Int) {
        guard searchStore.canManuallyReorderMacros, !sectionMacroIDs.isEmpty else {
            return
        }

        var reorderedSectionIDs = sectionMacroIDs
        reorderedSectionIDs.move(fromOffsets: source, toOffset: destination)
        guard reorderedSectionIDs != sectionMacroIDs else {
            return
        }

        let previous = macros
        let indexByID = Dictionary(uniqueKeysWithValues: previous.enumerated().map { ($0.element.id, $0.offset) })
        let slotIndices = sectionMacroIDs.compactMap { indexByID[$0] }
        guard slotIndices.count == sectionMacroIDs.count else {
            return
        }

        var next = previous
        for (offset, movedID) in reorderedSectionIDs.enumerated() {
            guard let sourceIndex = indexByID[movedID] else {
                return
            }
            next[slotIndices[offset]] = previous[sourceIndex]
        }

        let orderChanged = zip(previous, next).contains { $0.id != $1.id }
        guard orderChanged else {
            return
        }

        let movedShortcutBearingMacro = source.contains { idx in
            guard idx < sectionMacroIDs.count,
                let previousIndex = indexByID[sectionMacroIDs[idx]]
            else {
                return false
            }
            return previous[previousIndex].keyboardShortcut != nil
        }

        undoRedo.recordUnchecked(previousState: previous)
        macros = next
        if movedShortcutBearingMacro {
            libraryStore.incrementShortcutRevision()
        }
        persistMacros(syncMacroHotkeys: movedShortcutBearingMacro)
    }

    private static func scopeSectionID(for scope: ShortcutScope) -> String {
        switch scope {
        case .global:
            return MacroSidebarSection.globalID
        case .app(let bundleID, _):
            return MacroSidebarSection.appSectionID(bundleID: bundleID)
        case .website:
            return MacroSidebarSection.websiteID
        }
    }
}
