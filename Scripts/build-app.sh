#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build"
APP_DIR="$BUILD_DIR/DeskDaemon.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/module-cache"
export SWIFTPM_CACHE_PATH="$BUILD_DIR/swiftpm-cache"

cd "$ROOT_DIR"

swift build --disable-sandbox -c release --product DeskDaemon

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$BUILD_DIR/release/DeskDaemon" "$MACOS_DIR/DeskDaemon"
cp "$ROOT_DIR/Sources/DeskDaemonApp/Info.plist" "$CONTENTS_DIR/Info.plist"

xattr -cr "$APP_DIR" 2>/dev/null || true
find "$APP_DIR" -exec xattr -c {} \; 2>/dev/null || true
find "$APP_DIR" -exec xattr -d com.apple.FinderInfo {} \; 2>/dev/null || true
find "$APP_DIR" -exec xattr -d com.apple.fileprovider.fpfs#P {} \; 2>/dev/null || true
find "$APP_DIR" -exec xattr -d com.apple.provenance {} \; 2>/dev/null || true

SIGN_IDENTITY="${DESKDAEMON_CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  if /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -q "DeskDaemon Local Developer"; then
    SIGN_IDENTITY="DeskDaemon Local Developer"
  else
    SIGN_IDENTITY="-"
  fi
fi

/usr/bin/codesign --force --sign "$SIGN_IDENTITY" "$APP_DIR"

echo "$APP_DIR"
