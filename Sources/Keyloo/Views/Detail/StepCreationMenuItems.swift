import Foundation
import KeylooCore
import SwiftUI

@MainActor
public struct StepCreationMenuItems: View {
    public let defaultShortcutName: String
    public let firstOtherMacroID: UUID?
    private let onRefreshShortcuts: @MainActor () -> Void
    private let onMissingOtherMacro: @MainActor () -> Void
    private let onSelectKind: @MainActor (MacroActionKind) -> Void

    public init(
        defaultShortcutName: String,
        firstOtherMacroID: UUID?,
        onRefreshShortcuts: @escaping @MainActor () -> Void,
        onMissingOtherMacro: @escaping @MainActor () -> Void,
        onSelectKind: @escaping @MainActor (MacroActionKind) -> Void
    ) {
        self.defaultShortcutName = defaultShortcutName
        self.firstOtherMacroID = firstOtherMacroID
        self.onRefreshShortcuts = onRefreshShortcuts
        self.onMissingOtherMacro = onMissingOtherMacro
        self.onSelectKind = onSelectKind
    }

    public var body: some View {
        Section("Input") {
            Button("Press Key") {
                onSelectKind(.systemKeystroke(Keystroke(key: .return, modifiers: [])))
            }
            Button("Type Text") {
                onSelectKind(.typedText(text: ""))
            }
            Button("Paste Text") {
                onSelectKind(.pasteText(text: "", strategy: .customText))
            }
            Button("Insert Date") {
                onSelectKind(.insertDate(format: .isoDate))
            }
        }
        Section("Mouse & Menus") {
            Button("Click Element / Coordinate") {
                onSelectKind(
                    .systemClick(
                        button: .left,
                        clickCount: 1,
                        modifiers: [],
                        strategy: .screenRelative,
                        elementTarget: nil,
                        windowRelative: ClickCoordinateDefaults.windowRelative,
                        screenPoint: ClickCoordinateDefaults.screenPoint,
                        originalWindowSize: nil
                    )
                )
            }
            Button("Click Menu Item") {
                onSelectKind(.menuItemClick(menuPath: ["File", "New Window"]))
            }
            Button("Click Menu Bar Item") {
                onSelectKind(.menuBarItemSelect(itemTitle: "", menuPath: []))
            }
            Button("Click Dock Item") {
                onSelectKind(.dockItemClick(itemName: "Finder", targetBundleID: "com.apple.finder"))
            }
        }
        Section("Flow & Automation") {
            Button("Wait") {
                onSelectKind(.manualWait(seconds: 1.0))
            }
            Button("Pause for User (Cyborg Wait)") {
                onSelectKind(
                    .cyborgWait(prompt: "Finish this step, then press Return", continueOnEnter: true)
                )
            }
            Button("Activate App") {
                let app = AppReference(bundleID: "com.apple.finder", name: "Finder")
                onSelectKind(.activateApp(app: app, windowTitle: nil))
            }
            Button("Open URL") {
                onSelectKind(.openURL(urlString: "https://example.com", browserBundleID: nil))
            }
        }
        Section("Scripts & Sub-Macros") {
            Button("Run Shell Script") {
                onSelectKind(
                    .executeShellScript(
                        script: "echo \"Hello from Keyloo\"",
                        shell: .zsh,
                        timeoutSeconds: MacroLimits.defaultShellTimeoutSeconds,
                        outputMode: .ignore,
                        trimTrailingNewline: true
                    )
                )
            }
            Button("Run AppleScript") {
                onSelectKind(
                    .executeAppleScript(script: "display notification \"Hello!\" with title \"Keyloo\"")
                )
            }
            Button("Run Apple Shortcut") {
                onRefreshShortcuts()
                onSelectKind(.executeAppleShortcut(shortcutName: defaultShortcutName))
            }
            Button("Run Another Macro") {
                if let otherID = firstOtherMacroID {
                    onSelectKind(.executeMacro(macroID: otherID))
                } else {
                    onMissingOtherMacro()
                }
            }
        }
    }
}
