import Foundation
import KeylooEngine

@MainActor
extension AppState {
    public func refreshShortcutsList() {
        Task {
            let names = await AppleShortcutsService.listShortcuts()
            self.availableShortcuts = names
        }
    }
}
