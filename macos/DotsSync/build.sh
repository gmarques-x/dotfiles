#!/usr/bin/env bash
# Build and ad-hoc codesign Dots Sync.app (macOS 13+ SwiftUI menu bar app).
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Dots Sync.app"
OUT_APP="$APP_DIR/dist/$APP_NAME"
MOD_CACHE="$APP_DIR/.build/modules"

mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources" "$MOD_CACHE"
cp "$APP_DIR/Info.plist" "$OUT_APP/Contents/Info.plist"
cp "$APP_DIR/Assets/DotsSync.icns" "$OUT_APP/Contents/Resources/DotsSync.icns"

ARCH="$(uname -m)"
swiftc \
  -target "${ARCH}-apple-macosx13.0" \
  -module-cache-path "$MOD_CACHE" \
  -O \
  "$APP_DIR"/Sources/*.swift \
  -o "$OUT_APP/Contents/MacOS/DotsSync"

codesign --force --sign - "$OUT_APP"
codesign --verify --strict "$OUT_APP"
printf 'Built %s\n' "$OUT_APP"
