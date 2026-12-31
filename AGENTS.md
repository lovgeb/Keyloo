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
- **Packaging**: Release packaging builds `AppIcon.icns`, compiles the Release binary (`swift build -c release -j 4`), optionally stamps `RELEASE_VERSION` / `RELEASE_BUILD` into `Info.plist`, validates `Resources/Info.plist` and `Resources/Keyloo.entitlements` with `plutil -lint`, and signs `.build/Keyloo.app` with Hardened Runtime (`--options runtime`) and `Resources/Keyloo.entitlements` (ad-hoc by default via `CODESIGN_IDENTITY=-`, adding `--timestamp` for Developer ID identities).

## Required Checks Before Commit / PR

Install version-controlled git hooks once per clone:

```bash
make install-hooks
```

Run all required local checks sequentially with `make check` (or individually):

```bash
bash -n scripts/*.sh .githooks/*
shellcheck -S warning scripts/*.sh .githooks/*   # or `make lint-shell` (macOS: `brew install shellcheck`)
plutil -lint Resources/Info.plist Resources/Keyloo.entitlements
swift build -j 4
swift test -j 4
make bundle
```

Shortcut targets:
- `make lint` — runs shell syntax checks, ShellCheck (when installed), and plist validation (`plutil -lint` on macOS, `python3` `plistlib` on Linux).
- `make lint-shell` — runs `bash -n` and strict `shellcheck -S warning` on `scripts/*.sh` and `.githooks/*`.
- `make check` — runs `lint`, `build`, `test`, and `bundle` sequentially (invoked by `.githooks/pre-push`).

Linux-compatible plist validation (also run in the `shell-check` CI job):

```bash
python3 -c 'import plistlib, sys; [plistlib.load(open(p, "rb")) for p in sys.argv[1:]]' Resources/Info.plist Resources/Keyloo.entitlements
```

### Release Packaging & Pre-Tag Checks

Before pushing a semantic version tag (`v*.*.*`), verify `make check` and test release archive + checksum generation locally:

```bash
RELEASE_VERSION=1.0.0 RELEASE_BUILD=1 make release-archive
```

This creates `.build/release/Keyloo-<version>-macos-<arch>.zip` and `.build/release/SHA256SUMS.txt` and verifies the SHA-256 digest.

## Git Remote & Stitch Loop Workflow

- Remote `origin` points to `git@github-lovgeb:lovgeb/Keyloo.git` (public repo under `lovgeb`).
- Pull Requests from Stitch Loop are verified locally in an isolated worktree using the checks above before merging into `main` (never wait on congested hosted macOS runners to block local verification).
- When hosted macOS runners are congested, maintainers can trigger `.github/workflows/ci.yml` manually via `workflow_dispatch` with an optional `macos_runner` override (or configure repository variable `vars.MACOS_RUNNER`).
- Preserve PR commit SHAs with `git merge --no-ff` when integrating verified PRs.
- Push to `origin` (`main`) only after local verification passes (and in unattended Stitch Loop nightly cycles, only after explicit human approval).
