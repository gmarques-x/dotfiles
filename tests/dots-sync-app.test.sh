#!/usr/bin/env bash
# Test suite for macos/DotsSync (Info.plist validation everywhere; Swift unit/Git
# tests + isolated bundle build/install check on macOS with swiftc).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO/macos/DotsSync"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

# 1. Validate Info.plist on all platforms (macOS & Linux CI)
python3 -B - "$APP_DIR/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    p = plistlib.load(f)
assert p["CFBundleExecutable"] == "DotsSync", p
assert p["CFBundleIconFile"] == "DotsSync.icns", p
assert p["CFBundleIdentifier"] == "com.gmarques.dots-sync", p
assert p["CFBundleName"] == "Dots Sync", p
assert p["LSUIElement"] is True, p
PY

# 2. Swift unit + Git integration tests & isolated bundle install (macOS + swiftc only)
if [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
  mkdir -p "$ROOT/modules" "$ROOT/Apps"
  swiftc \
    -module-cache-path "$ROOT/modules" \
    "$APP_DIR/Sources/RepoSyncEngine.swift" \
    "$APP_DIR/Tests/main.swift" \
    -o "$ROOT/dots-sync-tests"
  "$ROOT/dots-sync-tests"

  out1="$(bash "$APP_DIR/install.sh" --apps-dir "$ROOT/Apps")"
  grep -qF "Installed $ROOT/Apps/Dots Sync.app" <<<"$out1"
  [ -s "$ROOT/Apps/Dots Sync.app/Contents/Resources/DotsSync.icns" ]
  /usr/bin/codesign --verify --strict "$ROOT/Apps/Dots Sync.app"

  out2="$(bash "$APP_DIR/install.sh" --apps-dir "$ROOT/Apps")"
  grep -qF "Up to date: $ROOT/Apps/Dots Sync.app" <<<"$out2"

  echo "all dots-sync-app tests passed (macOS Swift + bundle verified)"
else
  echo "dots-sync-app plist check passed (Swift build skipped on non-macOS)"
fi
