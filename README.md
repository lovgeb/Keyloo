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
# Install local pre-commit (shell, plist, and staged Swift lint/format) and pre-push git hooks
# Requires SwiftLint on macOS: brew install swiftlint
make install-hooks

# Run all lint checks (SwiftLint, strict swift format, shell checks, and plist validation)
make lint

# Run strict SwiftLint and Apple swift format checks only
make lint-swift

# Format Swift files in place using .swift-format
make format

# Strict shell syntax + ShellCheck analysis (install via: brew install shellcheck)
make lint-shell

# Build debug
make build

# Run unit & integration tests
make test

# Build Release, generate AppIcon.icns, package & sign .build/Keyloo.app (Hardened Runtime)
make bundle

# Run all required local checks sequentially (lint, build, test, bundle)
make check

# Build a versioned universal (Apple Silicon + Intel) release zip archive and SHA256SUMS.txt under .build/release/
RELEASE_VERSION=1.0.0 RELEASE_BUILD=1 make release-archive

# Launch the packaged app
make run
```

## Releases & Verification

Prebuilt universal macOS archives (`Keyloo-<version>-macos-universal.zip`, supporting both Apple Silicon and Intel Macs) and `SHA256SUMS.txt` are published on [GitHub Releases](https://github.com/lovgeb/Keyloo/releases) when a semantic version tag (`v*.*.*`) is pushed.

After downloading the release `.zip` and `SHA256SUMS.txt`, verify the archive integrity:

```bash
# Verify SHA-256 checksum
shasum -a 256 -c SHA256SUMS.txt

# Optionally verify GitHub build provenance attestation (requires GitHub CLI `gh`)
gh attestation verify Keyloo-<version>-macos-universal.zip --owner lovgeb
```

> **Gatekeeper notice:** Release builds are ad-hoc signed with macOS Hardened Runtime enabled (not notarized with a paid Apple Developer ID certificate). On first launch, macOS Gatekeeper may display a warning; right-click `Keyloo.app` and select **Open**, or allow it under **System Settings → Privacy & Security**.

## Permissions

- **Accessibility** (`System Settings → Privacy & Security → Accessibility`): required for recording keyboard/mouse events, global hotkeys, and simulating input or clicking Accessibility elements.
- **Automation** (`System Settings → Privacy & Security → Automation`): requested by macOS when running AppleScript steps or checking active browser tabs for website-scoped hotkeys.

Keyloo works offline with zero telemetry, zero accounts, and zero third-party dependencies.
