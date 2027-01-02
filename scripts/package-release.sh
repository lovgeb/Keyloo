#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Keyloo"
BUILD_DIR=".build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
RELEASE_DIR="$BUILD_DIR/release"
BUILD_UNIVERSAL="${BUILD_UNIVERSAL:-1}"

BUILD_UNIVERSAL="$BUILD_UNIVERSAL" bash scripts/package-app.sh

if [[ -n "${RELEASE_VERSION:-}" ]]; then
  RAW_VERSION="$RELEASE_VERSION"
else
  RAW_VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP_DIR/Contents/Info.plist")"
fi

VERSION="$(bash scripts/validate.sh semver "$RAW_VERSION")"

if [[ "$BUILD_UNIVERSAL" == "1" ]]; then
  ARCH="universal"
else
  ARCH="$(uname -m)"
fi
ARCHIVE_NAME="${APP_NAME}-${VERSION}-macos-${ARCH}.zip"
ARCHIVE_PATH="$RELEASE_DIR/$ARCHIVE_NAME"
CHECKSUM_PATH="$RELEASE_DIR/SHA256SUMS.txt"

mkdir -p "$RELEASE_DIR"
rm -f "$ARCHIVE_PATH" "$CHECKSUM_PATH"

echo "==> Creating release archive $ARCHIVE_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ARCHIVE_PATH"

echo "==> Generating and verifying $CHECKSUM_PATH"
(
  cd "$RELEASE_DIR"
  shasum -a 256 "$ARCHIVE_NAME" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)

echo "==> Release artifacts ready in $ROOT_DIR/$RELEASE_DIR"
