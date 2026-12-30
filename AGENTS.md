# Keyloo Project Rules

## Overview & Architecture

Keyloo is a native macOS macro & keyboard-shortcut automation app (`macOS 13+`, `Swift 5.9+`, zero third-party dependencies).

- `Sources/KeylooCore` — pure Foundation/CoreGraphics models (`KeyCode`, `Keystroke`, `ShortcutScope`, `DateFormatSpec`, `AXElementTarget`, `MacroAction`, `Macro`), `EventReducer`, `QuickLauncherMatcher`, `MacroURLParser`, `MacroStorePersistence`, and `UndoRedoManager`.
- `Sources/KeylooEngine` — macOS runtime adapters (`PermissionsManager`, `EnhancedAXModeManager`, `AXElementInspector`, `SystemEventMonitor`, `GlobalShortcutRecognizer`, `MouseWiggleDetector`, `AppleScriptService`, `AppleShortcutsService`, `MacroRecorder`, and protocol-backed `MacroRunner`).
- `Sources/Keyloo` — native SwiftUI + AppKit application shell, menu bar status item, main editor window, floating HUD, Spotlight-style Quick Launcher, and tabbed Settings.
- `Tests/KeylooCoreTests` — unit & integration tests (deterministic mock `MacroActionExecutor` avoids real CGEvent injection).

## Engineering Guardrails

- **Clean-room rule**: Never copy binaries, source code, icons, images, or web assets from Keysmith or any third-party proprietary app.
- **Zero third-party dependencies**: Keep `Package.swift` free of external packages.
- **Accessibility safety**: `CGEvent.tapCreate` and `AXUIElement` calls must degrade gracefully when `AXIsProcessTrusted()` is `false`.
- **Concurrency & test safety**: Always pass `-j 4` to `swift build` / `swift test`. Do not run parallel Swift builds/tests. Never weaken tests to make a check pass.
- **Packaging**: Release packaging builds `AppIcon.icns`, compiles Release binary, validates `Resources/Info.plist` with `plutil -lint`, and ad-hoc signs `.build/Keyloo.app`.

## Required Checks Before Commit / PR

```bash
bash -n scripts/*.sh
plutil -lint Resources/Info.plist
swift build -j 4
swift test -j 4
make bundle
```

## Git Remote & Stitch Loop Workflow

- Remote `origin` points to `git@github-lovgeb:lovgeb/Keyloo.git` (public repo under `lovgeb`).
- Pull Requests from Stitch Loop are verified locally in an isolated worktree using the checks above before merging into `main` (never wait on congested hosted macOS runners to block local verification).
- Preserve PR commit SHAs with `git merge --no-ff` when integrating verified PRs.
- Push to `origin` (`main`) only after local verification passes (and in unattended Stitch Loop nightly cycles, only after explicit human approval).
