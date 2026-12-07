#!/usr/bin/env bash
# Build (when needed) and atomically install Dots Bar.app into ~/Applications.
# Usage: install.sh [--force] [--launch] [--apps-dir DIR] [--backup-dir DIR]
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Dots Bar.app"
APPS_DIR="${DOTS_BAR_APPS_DIR:-$HOME/Applications}"
BACKUP_DIR="${DOTS_BAR_BACKUP_DIR:-}"
FORCE=0
LAUNCH=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --force) FORCE=1 ;;
    --launch) LAUNCH=1 ;;
    --apps-dir)
      [ "$#" -ge 2 ] || { printf 'Missing value for --apps-dir\n' >&2; exit 2; }
      APPS_DIR="$2"
      shift
      ;;
    --backup-dir)
      [ "$#" -ge 2 ] || { printf 'Missing value for --backup-dir\n' >&2; exit 2; }
      BACKUP_DIR="$2"
      shift
      ;;
    -h|--help)
      printf 'Usage: install.sh [--force] [--launch] [--apps-dir DIR] [--backup-dir DIR]\n'
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      exit 2
      ;;
  esac
  shift
done

DEST="$APPS_DIR/$APP_NAME"
DEST_BIN="$DEST/Contents/MacOS/DotsBar"

OS_MAJOR="${DOTS_BAR_OS_MAJOR:-$(sw_vers -productVersion 2>/dev/null | cut -d. -f1 || echo 0)}"
case "$OS_MAJOR" in
  ''|*[!0-9]*) OS_MAJOR=0 ;;
esac
if [ "$FORCE" != 1 ] && [ "$OS_MAJOR" -ge 27 ]; then
  printf 'Skipped: Dots Bar.app is only for macOS 26 and earlier (detected macOS %s)\n' "$OS_MAJOR"
  exit 0
fi

needs_build() {
  [ "$FORCE" = 1 ] && return 0
  [ ! -x "$DEST_BIN" ] && return 0
  if ! /usr/bin/codesign --verify --strict "$DEST" >/dev/null 2>&1; then
    return 0
  fi
  if [ "$APP_DIR/Info.plist" -nt "$DEST_BIN" ] || [ "$APP_DIR/Assets/DotsBar.icns" -nt "$DEST_BIN" ] || [ ! -f "$DEST/Contents/Resources/DotsBar.icns" ]; then
    return 0
  fi
  local src
  for src in "$APP_DIR"/Sources/*.swift; do
    [ -f "$src" ] || continue
    if [ "$src" -nt "$DEST_BIN" ]; then
      return 0
    fi
  done
  return 1
}

UPDATED=0
if needs_build; then
  bash "$APP_DIR/build.sh"
  SRC="$APP_DIR/dist/$APP_NAME"

  mkdir -p "$APPS_DIR"
  STAGE="$(mktemp -d "$APPS_DIR/.dots-bar.XXXXXXXX")"
  trap '/bin/rm -rf "$STAGE"' EXIT

  /usr/bin/ditto "$SRC" "$STAGE/$APP_NAME"
  /usr/bin/codesign --verify --strict "$STAGE/$APP_NAME" >/dev/null 2>&1

  PREVIOUS=""
  if [ -e "$DEST" ] || [ -L "$DEST" ]; then
    if [ -n "$BACKUP_DIR" ]; then
      mkdir -p "$BACKUP_DIR"
      PREVIOUS="$(mktemp -d "$BACKUP_DIR/dots-bar.XXXXXXXX")/$APP_NAME"
      mv "$DEST" "$PREVIOUS"
    else
      PREVIOUS="$STAGE/previous-$APP_NAME"
      mv "$DEST" "$PREVIOUS"
    fi
  fi

  if ! mv "$STAGE/$APP_NAME" "$DEST"; then
    if [ -n "$PREVIOUS" ] && [ -e "$PREVIOUS" ]; then
      mv "$PREVIOUS" "$DEST" >/dev/null 2>&1 || true
    fi
    exit 1
  fi

  /bin/rm -rf "$STAGE"
  trap - EXIT
  UPDATED=1
  printf 'Installed %s\n' "$DEST"
else
  printf 'Up to date: %s\n' "$DEST"
fi

if [ "$LAUNCH" = 1 ]; then
  if [ "$UPDATED" = 1 ] && pgrep -x DotsBar >/dev/null 2>&1; then
    pkill -x DotsBar >/dev/null 2>&1 || true
    sleep 0.5
  fi
  if ! pgrep -x DotsBar >/dev/null 2>&1; then
    open -a "$DEST" >/dev/null 2>&1 || true
  fi
fi
