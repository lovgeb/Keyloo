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
- **Packaging**: Local `make bundle` builds `AppIcon.icns`, compiles the host-architecture Release binary (`swift build -c release -j 4`), optionally stamps `RELEASE_VERSION` / `RELEASE_BUILD` into `Info.plist`, validates `Resources/Info.plist` and `Resources/Keyloo.entitlements` with `plutil -lint`, and signs `.build/Keyloo.app` with Hardened Runtime (`--options runtime`) and `Resources/Keyloo.entitlements` (ad-hoc by default via `CODESIGN_IDENTITY=-`, adding `--timestamp` for Developer ID identities). `make release-archive` enables `BUILD_UNIVERSAL=1` to build a universal (`arm64` + `x86_64`) Release binary and verifies both Mach-O slices with `lipo -archs`.

## Required Checks Before Commit / PR

Install version-controlled git hooks once per clone (`.githooks/pre-commit` enforces shell syntax, ShellCheck when installed, plist validation, and staged SwiftLint + Apple `swift format` checks; `.githooks/pre-push` runs `make check`):

```bash
make install-hooks
```

Run all required local checks sequentially with `make check` (or individually for parity with the parallel `shell-check`, `swift-lint`, and `build-and-test` CI jobs):

```bash
make lint                                        # runs SwiftLint, strict swift format, shell checks, and plist validation (macOS: `brew install swiftlint`)
make format                                      # formats Sources, Tests, scripts, and Package.swift in place using .swift-format
bash -n scripts/*.sh .githooks/*
shellcheck -S warning scripts/*.sh .githooks/*   # or `make lint-shell` (macOS: `brew install shellcheck`)
plutil -lint Resources/Info.plist Resources/Keyloo.entitlements
swift build -j 4
swift test -j 4
make bundle
```

Shortcut targets:
- `make lint` — runs `make lint-swift` (`swiftlint lint --strict`, `swift format lint --strict --recursive Sources Tests scripts Package.swift`, and non-mutating formatting diff verification), shell syntax checks, ShellCheck (when installed), and plist validation (`plutil -lint` on macOS, `python3` `plistlib` on Linux).
- `make lint-swift` — runs strict SwiftLint and Apple `swift format` lint + formatting diff checks across `Sources`, `Tests`, `scripts`, and `Package.swift`.
- `make format` — formats `Sources`, `Tests`, `scripts`, and `Package.swift` in place using `.swift-format` (run before committing for local formatting parity with CI).
- `make lint-shell` — runs `bash -n` and strict `shellcheck -S warning` on `scripts/*.sh` and `.githooks/*`.
- `make check` — runs `lint`, `build`, `test`, and `bundle` sequentially (invoked by `.githooks/pre-push`).

Linux-compatible plist validation (also run in the `shell-check` CI job):

```bash
python3 -c 'import plistlib, sys; [plistlib.load(open(p, "rb")) for p in sys.argv[1:]]' Resources/Info.plist Resources/Keyloo.entitlements
```

### Release Packaging & Pre-Tag Checks

Before pushing a semantic version tag (`vX.Y.Z` or prerelease `vX.Y.Z-rc.1`; strict SemVer validation in `scripts/validate.sh semver` rejects malformed 4-part versions like `1.0.0.1`), verify `make check` and test universal release archive + checksum generation locally:

```bash
RELEASE_VERSION=1.0.0 RELEASE_BUILD=1 make release-archive
lipo -archs .build/Keyloo.app/Contents/MacOS/Keyloo
```

This creates `.build/release/Keyloo-<version>-macos-universal.zip` and `.build/release/SHA256SUMS.txt`, verifies both `arm64` and `x86_64` slices via `scripts/validate.sh bundle --universal`, and verifies the SHA-256 digest. In `.github/workflows/release.yml`, hyphenated versions (e.g. `v1.0.0-rc.1`) are automatically published as GitHub prereleases (`--prerelease`).

## Git Remote & Stitch Loop Workflow

- Remote `origin` points to `git@github-lovgeb:lovgeb/Keyloo.git` (public repo under `lovgeb`).
- Pull Requests from Stitch Loop are verified locally in an isolated worktree using `make check` before merging into `main` (never wait on congested hosted macOS runners to block local verification).
- Hosted CI (`.github/workflows/ci.yml`) and Release (`.github/workflows/release.yml`) workflows default to `macos-15-intel` (`x86_64`) to avoid `macOS arm64` runner capacity constraints, while Release cross-compiles a universal (`arm64` + `x86_64`) binary on the runner. Maintainers can still override the runner label (e.g. `macos-15` or `macos-14`) via the `vars.MACOS_RUNNER` repository variable or the `workflow_dispatch` `macos_runner` input.
- Preserve PR commit SHAs with `git merge --no-ff` when integrating verified PRs.
- Push to `origin` (`main`) only after local verification passes (and in unattended Stitch Loop nightly cycles, only after explicit human approval).
