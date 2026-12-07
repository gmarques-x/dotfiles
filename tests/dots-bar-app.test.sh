#!/usr/bin/env bash
# Test suite for macos/DotsBar (Info.plist validation everywhere; Swift unit
# tests + isolated bundle build/install check on macOS with swiftc).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO/macos/DotsBar"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

# 1. Validate Info.plist on all platforms (macOS & Linux CI)
python3 -B - "$APP_DIR/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    p = plistlib.load(f)
assert p["CFBundleExecutable"] == "DotsBar", p
assert p["CFBundleIconFile"] == "DotsBar.icns", p
assert p["CFBundleIdentifier"] == "com.gmarques.dots-bar", p
assert p["CFBundleName"] == "Dots Bar", p
assert p["LSUIElement"] is True, p
PY

# 2. Swift unit tests & isolated bundle install (macOS + swiftc only)
if [ "$(uname -s)" = "Darwin" ] && command -v swiftc >/dev/null 2>&1; then
  mkdir -p "$ROOT/modules" "$ROOT/Apps"
  swiftc \
    -module-cache-path "$ROOT/modules" \
    "$APP_DIR/Sources/BarState.swift" \
    "$APP_DIR/Tests/main.swift" \
    -o "$ROOT/dots-bar-tests"
  "$ROOT/dots-bar-tests"

  out_skip="$(DOTS_BAR_OS_MAJOR=27 bash "$APP_DIR/install.sh" --apps-dir "$ROOT/Apps")"
  grep -qF "Skipped: Dots Bar.app is only for macOS 26 and earlier" <<<"$out_skip"
  [ ! -e "$ROOT/Apps/Dots Bar.app" ]

  out1="$(DOTS_BAR_OS_MAJOR=26 bash "$APP_DIR/install.sh" --apps-dir "$ROOT/Apps")"
  grep -qF "Installed $ROOT/Apps/Dots Bar.app" <<<"$out1"
  [ -s "$ROOT/Apps/Dots Bar.app/Contents/Resources/DotsBar.icns" ]
  /usr/bin/codesign --verify --strict "$ROOT/Apps/Dots Bar.app"

  out2="$(DOTS_BAR_OS_MAJOR=26 bash "$APP_DIR/install.sh" --apps-dir "$ROOT/Apps")"
  grep -qF "Up to date: $ROOT/Apps/Dots Bar.app" <<<"$out2"

  echo "all dots-bar-app tests passed (macOS Swift + bundle verified)"
else
  echo "dots-bar-app plist check passed (Swift build skipped on non-macOS)"
fi
