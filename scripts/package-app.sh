#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Keyloo"
BUILD_DIR=".build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_PATH="$BUILD_DIR/AppIcon.icns"
ENTITLEMENTS_PATH="Resources/Keyloo.entitlements"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
BUILD_UNIVERSAL="${BUILD_UNIVERSAL:-0}"

if [[ "$BUILD_UNIVERSAL" != "0" && "$BUILD_UNIVERSAL" != "1" ]]; then
  echo "Error: BUILD_UNIVERSAL must be 0 or 1 (got: $BUILD_UNIVERSAL)" >&2
  exit 1
fi

echo "==> Generating AppIcon.icns"
swift scripts/generate-icon.swift "$ICON_PATH"

if [[ "$BUILD_UNIVERSAL" == "1" ]]; then
  echo "==> Building universal Release binary (arm64 + x86_64)"
  swift build -c release --arch arm64 --arch x86_64 -j 4
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
  echo "==> Building Release binary"
  swift build -c release -j 4
  BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: executable not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
cp "Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "Resources/Keyloo.sdef" "$RESOURCES_DIR/Keyloo.sdef"
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "==> Extracting AppIntents metadata"
if ! xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  echo "Error: xcrun appintentsmetadataprocessor not found (full Xcode toolchain required)" >&2
  exit 1
fi
DEV_DIR="$(xcode-select -p)"
TOOLCHAIN_DIR="$DEV_DIR/Toolchains/XcodeDefault.xctoolchain"
SDK_ROOT="$(xcrun --sdk macosx --show-sdk-path)"
HOST_ARCH="$(uname -m)"
TARGET_TRIPLE="${HOST_ARCH}-apple-macosx13.0"
APPINTENTS_SOURCES=()
while IFS= read -r -d '' swift_file; do
  APPINTENTS_SOURCES+=("$swift_file")
done < <(find "Sources/Keyloo" -name '*.swift' -print0 | sort -z)
if [[ ${#APPINTENTS_SOURCES[@]} -eq 0 ]]; then
  echo "Error: no Swift source files found under Sources/Keyloo" >&2
  exit 1
fi
xcrun appintentsmetadataprocessor \
  --output "$RESOURCES_DIR" \
  --toolchain-dir "$TOOLCHAIN_DIR" \
  --module-name "$APP_NAME" \
  --sdk-root "$SDK_ROOT" \
  --platform-family macOS \
  --deployment-target 13.0 \
  --target-triple "$TARGET_TRIPLE" \
  --binary-file "$BIN_PATH" \
  --source-files "${APPINTENTS_SOURCES[@]}"
if [[ ! -d "$RESOURCES_DIR/Metadata.appintents" ]]; then
  echo "Error: Metadata.appintents was not generated in $RESOURCES_DIR" >&2
  exit 1
fi

if [[ -n "${RELEASE_VERSION:-}" ]]; then
  VERSION_CLEAN="$(bash scripts/validate.sh semver "$RELEASE_VERSION")"
  echo "==> Stamping CFBundleShortVersionString=$VERSION_CLEAN"
  plutil -replace CFBundleShortVersionString -string "$VERSION_CLEAN" "$CONTENTS_DIR/Info.plist"
fi

if [[ -n "${RELEASE_BUILD:-}" ]]; then
  if [[ ! "$RELEASE_BUILD" =~ ^[0-9A-Za-z._-]+$ ]]; then
    echo "Error: invalid RELEASE_BUILD: $RELEASE_BUILD" >&2
    exit 1
  fi
  echo "==> Stamping CFBundleVersion=$RELEASE_BUILD"
  plutil -replace CFBundleVersion -string "$RELEASE_BUILD" "$CONTENTS_DIR/Info.plist"
fi

echo "==> Validating Info.plist and entitlements"
bash scripts/validate.sh plist "$CONTENTS_DIR/Info.plist" "$ENTITLEMENTS_PATH"

echo "==> Signing $APP_DIR with Hardened Runtime (identity: $CODESIGN_IDENTITY)"
codesign_args=(
  --force
  --options runtime
  --entitlements "$ENTITLEMENTS_PATH"
  --sign "$CODESIGN_IDENTITY"
)
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
  codesign_args+=(--timestamp)
fi
codesign "${codesign_args[@]}" "$APP_DIR"

echo "==> Verifying signature, Hardened Runtime, and entitlements"
if [[ "$BUILD_UNIVERSAL" == "1" ]]; then
  bash scripts/validate.sh bundle --universal "$APP_DIR"
else
  bash scripts/validate.sh bundle "$APP_DIR"
fi

echo "==> Packaged successfully: $ROOT_DIR/$APP_DIR"
