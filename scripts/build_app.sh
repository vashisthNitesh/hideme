#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "Building HideMe (release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/HideMe"
APP_DIR="$ROOT_DIR/build/HideMe.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/HideMe"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F '"' '/Apple Development|Developer ID Application/{print $2; exit}')"
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
fi

echo "Signing HideMe.app (identity: $SIGN_IDENTITY)..."
xattr -cr "$APP_DIR"
codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements "$ROOT_DIR/Resources/HideMe.entitlements" "$APP_DIR"

echo "Done: $APP_DIR"
