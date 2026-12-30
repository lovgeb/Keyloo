# Keyloo

A fast, native macOS macro & keyboard-shortcut automation app built in SwiftUI and AppKit. Keyloo's architecture was designed from a clean-room study of `/Applications/Setapp/Keysmith.app` using `rea` (see [docs/keysmith-rea-study.md](docs/keysmith-rea-study.md)).

## Features

- **Native Macro Editor** — Create, edit, reorder, duplicate, undo/redo, search, and run macros with 15 action types:
  - Press Key, Type Text, Paste Text (custom text or current clipboard while restoring your prior clipboard)
  - Click Element / Window-relative / Screen-relative (with corner anchors and one-shot UI re-picking)
  - Click Menu Item, Click Menu Bar Item, Click Dock Item, Activate App, Open URL
  - Insert Date (customizable token builder with live preview & presets)
  - Wait, Pause for User (Cyborg Wait with floating HUD prompt)
  - Run AppleScript (with inline syntax compilation), Run Apple Shortcut (`/usr/bin/shortcuts`), Run Another Macro (with recursion cycle detection)
- **Live Recording & Event Reduction** — Records global keystrokes, clicks, menus, Dock icons, and app switches via `CGEvent` + Accessibility APIs, and deterministically coalesces printable text, edits in place on Backspace, turns `⌘V` into Paste, collapses multi-clicks, and deduplicates app switches.
- **Scoped Global Shortcuts & Conflict Detection** — Assign hotkeys scoped to **Everywhere**, a specific **App**, or a **Website** (in Safari, Chrome, Arc, Brave, or Edge). Live validation warns on missing modifiers, duplicate bindings, and collisions with Keyloo's global hotkeys.
- **Quick Launcher** — Spotlight-style floating panel (`⌥⌘Space` by default) with fuzzy search by name or hotkey, boosting macros scoped to the currently active app or website.
- **Floating HUD & Safety Aborts** — Compact non-activating HUD during recording, playback, and Cyborg Wait. Abort any running macro immediately with **double-tap Escape** or a rapid horizontal **mouse wiggle**.
- **Portability & Automation** — Export/import `.keyloo` bundles (remapping UUIDs while preserving nested `executeMacro` links and flagging missing apps/conflicts) and trigger macros via `keyloo://run-macro/<uuid-or-name>?repeat=N`.

## Build, Test & Package

Requires macOS 13+ and Xcode / Swift 5.9+.

```bash
# Build debug
make build

# Run unit & integration tests
make test

# Build Release, generate AppIcon.icns, package & ad-hoc sign .build/Keyloo.app
make bundle

# Launch the packaged app
make run
```

## Permissions

- **Accessibility** (`System Settings → Privacy & Security → Accessibility`): required for recording keyboard/mouse events, global hotkeys, and simulating input or clicking Accessibility elements.
- **Automation** (`System Settings → Privacy & Security → Automation`): requested by macOS when running AppleScript steps or checking active browser tabs for website-scoped hotkeys.

Keyloo works offline with zero telemetry, zero accounts, and zero third-party dependencies.
