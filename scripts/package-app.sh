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

echo "==> Generating AppIcon.icns"
swift scripts/generate-icon.swift "$ICON_PATH"

echo "==> Building Release binary"
swift build -c release -j 4

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: executable not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
cp "Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "==> Validating Info.plist"
plutil -lint "$CONTENTS_DIR/Info.plist"

echo "==> Ad-hoc code signing $APP_DIR"
codesign --force --deep --sign - "$APP_DIR"

echo "==> Verifying signature"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaged successfully: $ROOT_DIR/$APP_DIR"
