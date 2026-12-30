# Keysmith Architecture Study (via `rea`)

This document summarizes the clean-room architectural findings gathered from `/Applications/Setapp/Keysmith.app` (version `1.18.7`, build `100`, bundle ID `app.keysmith.Keysmith-setapp`) using `rea@7.0.0`, and maps them onto the design of **Keyloo**.

No binaries, source code, icons, images, or web assets were copied from Keysmith. All Keyloo code is a fresh, native Swift implementation.

## 1. Environment & `rea` Commands Used

Because the default `node` on `PATH` was `v22.22.2` while `rea@7.0.0` requires Node.js `>=22.23.4` / `>=24.22.1` / `>=26.12.1`, we ran `rea` with Homebrew Node `v26.15.1`:

```bash
PATH="/opt/homebrew/bin:$PATH" rea inspect-artifact /Applications/Setapp/Keysmith.app
PATH="/opt/homebrew/bin:$PATH" rea inspect-plist /Applications/Setapp/Keysmith.app/Contents/Info.plist
PATH="/opt/homebrew/bin:$PATH" rea inspect-macho /Applications/Setapp/Keysmith.app/Contents/MacOS/Keysmith
PATH="/opt/homebrew/bin:$PATH" rea inspect-native-dispatch-metadata /Applications/Setapp/Keysmith.app/Contents/MacOS/Keysmith --max-records 5000 --json
PATH="/opt/homebrew/bin:$PATH" rea decode-interface-builder /Applications/Setapp/Keysmith.app/Contents/Resources/Base.lproj/Main.storyboardc --json
PATH="/opt/homebrew/bin:$PATH" rea analyze-javascript-application /Applications/Setapp/Keysmith.app/Contents/Resources/macro-detail-web-view/dist --semantic-analysis structure-only
```

### Notable Limitations Observed
- `rea analyze` (with Ghidra `12.2`) rejects universal Mach-O binaries (`x86_64` + `arm64`); thinning to `arm64` via `lipo -thin arm64` lets Ghidra start, though full auto-analysis exceeded 60s on the 3.45 MB Swift binary.
- `rea inspect-asset-catalog` rejected `Assets.car` as unsupported format.
- `rea inspect-native-dispatch-metadata`, `rea decode-interface-builder`, `rea inspect-plist`, and `rea analyze-javascript-application` provided complete, high-signal structural metadata.

## 2. Key Structural Findings

| Area | Observation from `rea` |
| --- | --- |
| Binary | Universal Mach-O (`x86_64` + `arm64`), Swift + AppKit + SwiftUI (`LSMinimumSystemVersion: 10.15`, `LSUIElement: true`) |
| Embedded frameworks | `AXSwift`, `Alamofire`, `Amplitude`, `GCDWebServer`, `LetsMove`, `OpenQuickly`, `PromiseKit`, `Sauce`, `Sentry`, `Sparkle`, `SwiftSVG`, `Zip` |
| Dispatch metadata | `260` ObjC classes (`210` in `Keysmith` module), `691` ivars, `481` Swift protocol conformances (`131` distinct conforming types) |
| Source module hints | 31 recovered Swift file names including `Action.swift`, `EventReducer.swift`, `Macro.swift`, `MacroRunner.swift`, `GlobalShortcutRecognizer.swift`, `Accessibility.swift`, `ClickTargetStrategy.swift`, `DateFormat.swift`, `Store.swift`, `PreferencesViewWindowController.swift`, `RepeatMacroWindowController.swift` |
| Main Storyboard | `311` graph nodes; key actions: record, run, repeat, duplicate, delete, move up/down, filter, quick launch, edit hotkey, add click/keystroke/text/paste/date/wait/cyborg wait/AppleScript/Apple Shortcut/run macro, copy macro URI, export macro/all |
| Macro Detail WebView | React 17 + Webpack 5 bundle communicating via `window.webkit.messageHandlers.messageHandler.postMessage(...)` and `window.onMessageFromApp` |
| WebView Color Tokens | Clean light aesthetic anchored by brand blue `#2F7FED`, hover `#2A72D5`, pressed `#2667C0`, highlight `#D5E5FB`, green `#6FCF97`, red `#EB5757`, neutral surfaces `#FFFFFF` / `#F2F2F2` |
| Browser Bridge | `host.py` Chrome/Firefox Native Messaging host relaying length-prefixed stdin JSON to `http://127.0.0.1:6408` and exposing a random local HTTP port (`6500–6799` / `6900–7199`) |
| URL & Document Types | `keysmith://run-macro/...` URL scheme and `.keysmith` exported UTI (`app.keysmith.keysmith-shortcuts`) |

## 3. Core Architectural Pillars Mapped to Keyloo

1. **Data Model (`Macro` & 15 Action Types)**
   - Keysmith stores macros with `id`, `name`, `actions`, `repeatCount`, `startingAppBundleID`, recording timestamps, `keyboardShortcut`, `keyboardShortcutScope`, `shouldResizeWindowsBeforeActions`, `shouldConvertAllClicksToCoordinate`, and `runLogs`.
   - Keyloo models this cleanly in `KeylooCore` with value-type structs/enums (`Macro`, `MacroAction`, `MacroActionKind`) covering all 15 action types: `systemKeystroke`, `typedText`, `pasteText`, `systemClick`, `menuItemClick`, `menuBarItemSelect`, `dockItemClick`, `activateApp`, `insertDate`, `manualWait`, `cyborgWait`, `executeAppleScript`, `executeAppleShortcut`, `executeMacro`, and `openURL`.

2. **Recording & Event Reduction (`EventReducer`)**
   - Raw OS events (`CGEvent` keystrokes, clicks, modifier changes, clipboard captures, AX metadata, app activations) are deterministically reduced into readable, editable actions:
     - Coalescing consecutive printable keystrokes into `typedText`.
     - Editing `typedText` in place on Backspace.
     - Turning `⌘V` into `pasteText`.
     - Collapsing rapid multi-clicks into a single click with `clickCount` 2 or 3.
     - Recognizing `AXMenuItem` paths, `AXDockItem` clicks, and `AXMenuBarItem` status-bar clicks.
     - Deduplicating consecutive app activations and filtering out Keyloo's own stop-recording interaction.

3. **Accessibility Targeting & Enhanced AX Mode**
   - Click actions support three strategies: `element` (semantic AX target with role, title, description, identifier, ancestor roles, index, and neighbor titles), `windowRelative` (with base corner `topLeft`/`topRight`/`bottomLeft`/`bottomRight` and optional window resize), and `screenRelative`.
   - `EnhancedAXModeManager` sets `AXEnhancedUserInterface` and `AXManualAccessibility` on Electron/Chromium apps when they activate so deep UI hierarchies become inspectable.

4. **Scoped Global Shortcuts & Safety Aborts**
   - `GlobalShortcutRecognizer` evaluates hotkeys with precedence: `.website` > `.app(bundleID)` > `.global`.
   - Conflict validation warns on missing modifiers for printable keys, duplicate hotkeys within the same scope, and collisions with reserved global Keyloo hotkeys.
   - Users can abort any running macro immediately with **double-tap Escape** or a rapid horizontal **mouse wiggle** (`MouseWiggleDetector`).

5. **Interactive Automation (`CyborgWait`), Quick Launcher, and Portability**
   - `cyborgWait` pauses execution mid-macro with an on-screen floating HUD prompt until the user presses Enter or clicks Continue.
   - Quick Launcher provides fuzzy matching across names and hotkeys, boosting macros scoped to the active app or website, and re-activating the previously frontmost app before execution.
   - `.keyloo` export/import bundles use versioned JSON with an ID tracker that remaps UUIDs while preserving internal `executeMacro` references, flagging hotkey conflicts and missing apps.
   - `keyloo://run-macro/<uuid-or-name>?repeat=N` enables triggering macros from scripts, LaunchBar, Raycast, or shortcuts.

## 4. Intentional Modernizations in Keyloo

- **100% Native SwiftUI + AppKit**: Replaces Keysmith's WKWebView + React macro editor with fast, zero-IPC native SwiftUI action cards that support macOS Light/Dark mode seamlessly.
- **No Telemetry / Licensing / External Dependencies**: Zero third-party frameworks (no Amplitude, Sentry, Alamofire, Sparkle, Setapp SDK, or local HTTP server needed for core macOS automation).
- **Clean Module Separation & Testability**:
  - `KeylooCore`: pure Foundation/CoreGraphics models, `EventReducer`, `QuickLauncherMatcher`, `MacroURLParser`, `MacroStorePersistence`, `UndoRedoManager`.
  - `KeylooEngine`: live macOS adapters (`PermissionsManager`, `EnhancedAXModeManager`, `AXElementInspector`, `SystemEventMonitor`, `GlobalShortcutRecognizer`, `MouseWiggleDetector`, `AppleScriptService`, `AppleShortcutsService`, `MacroRecorder`, `MacroRunner`).
  - `Keyloo`: native SwiftUI + AppKit application shell, menu bar extra, floating HUD, Quick Launcher panel, and tabbed Preferences window.
- **Comprehensive Unit Tests**: Protocol-backed `MacroActionExecutor` enables deterministic testing of execution, repeat counts, cycle detection, and Cyborg Wait pause/resume/abort without firing real mouse or keyboard events.
