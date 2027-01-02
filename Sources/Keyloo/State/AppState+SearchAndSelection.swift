import Foundation
import KeylooCore

@MainActor
extension AppState {
    public func selectMacroEnsuringVisibility(_ macroID: UUID) {
        if searchStore.isSearchActive {
            let matchesCurrentFilter =
                macros.first(where: { $0.id == macroID }).map { searchStore.matches($0) } ?? false
            if !matchesCurrentFilter {
                searchStore.clearSearch()
            }
        }
        selectedMacroID = macroID
    }

    @discardableResult
    public func syncSelectionToFilteredMacros() -> UUID? {
        guard searchStore.isSearchActive else {
            return selectedMacroID
        }
        let filtered = searchStore.filteredMacros(from: macros)
        if let currentID = selectedMacroID, filtered.contains(where: { $0.id == currentID }) {
            return currentID
        }
        if let firstVisible = filtered.first {
            selectedMacroID = firstVisible.id
            return firstVisible.id
        }
        return nil
    }

    public func focusSidebarSearch() {
        onShowMainWindow?()
        searchStore.requestSearchFocus()
    }
}
