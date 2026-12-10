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

# 3. CLI bin/dots-sync multi-repo integration test (dotfiles, second-brain, agent-skills, pulse)
DEV_ROOT="$ROOT/dev"
REMOTES="$ROOT/remotes"
PEERS="$ROOT/peers"
mkdir -p "$DEV_ROOT" "$REMOTES" "$PEERS"

setup_repo_fixture() {
  local name="$1"
  git init --bare "$REMOTES/$name.git" >/dev/null 2>&1
  git clone "$REMOTES/$name.git" "$PEERS/$name" >/dev/null 2>&1
  git -C "$PEERS/$name" config user.name "Test"
  git -C "$PEERS/$name" config user.email "test@example.com"
  git -C "$PEERS/$name" config commit.gpgsign false
  cat > "$PEERS/$name/install.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$ROOT/applied-$name.log"
EOF
  chmod +x "$PEERS/$name/install.sh"
  if [ "$name" = "dotfiles" ]; then
    mkdir -p "$PEERS/$name/bin"
    cp "$REPO/bin/dots-sync" "$PEERS/$name/bin/dots-sync"
    chmod +x "$PEERS/$name/bin/dots-sync"
  fi
  printf 'v1\n' > "$PEERS/$name/README.md"
  git -C "$PEERS/$name" add -A
  git -C "$PEERS/$name" commit -m "init" >/dev/null 2>&1
  git -C "$PEERS/$name" push -u origin HEAD >/dev/null 2>&1

  git clone "$REMOTES/$name.git" "$DEV_ROOT/$name" >/dev/null 2>&1
  git -C "$DEV_ROOT/$name" config user.name "Test"
  git -C "$DEV_ROOT/$name" config user.email "test@example.com"
  git -C "$DEV_ROOT/$name" config commit.gpgsign false
}

for r in dotfiles second-brain agent-skills pulse; do
  setup_repo_fixture "$r"
  # Push a remote update to each peer so dots-sync pulls & triggers install.sh
  printf 'v2\n' > "$PEERS/$r/README.md"
  git -C "$PEERS/$r" add -A
  git -C "$PEERS/$r" commit -m "remote update" >/dev/null 2>&1
  git -C "$PEERS/$r" push >/dev/null 2>&1
done

# Local change in pulse should auto-commit & push too
printf 'local\n' > "$DEV_ROOT/pulse/local.txt"

# Test --only dotfiles first (must not touch pulse/second-brain/agent-skills)
DOTS_SYNC_DEV_DIR="$DEV_ROOT" bash "$DEV_ROOT/dotfiles/bin/dots-sync" --only dotfiles >/dev/null
[ -f "$ROOT/applied-dotfiles.log" ] || { echo "FAIL: --only dotfiles did not apply dotfiles" >&2; exit 1; }
[ ! -f "$ROOT/applied-pulse.log" ] || { echo "FAIL: --only dotfiles unexpectedly applied pulse" >&2; exit 1; }

# Now run full dots-sync across all 4 repos
DOTS_SYNC_DEV_DIR="$DEV_ROOT" bash "$DEV_ROOT/dotfiles/bin/dots-sync" >/dev/null
grep -qF -- "--non-interactive --plain --skip-brew" "$ROOT/applied-second-brain.log"
grep -qF -- "--non-interactive --plain" "$ROOT/applied-agent-skills.log"
grep -qF -- "--non-interactive --plain" "$ROOT/applied-pulse.log"
git -C "$PEERS/pulse" pull --ff-only >/dev/null 2>&1
[ -f "$PEERS/pulse/local.txt" ] || { echo "FAIL: pulse local.txt was not pushed" >&2; exit 1; }
echo "all dots-sync CLI multi-repo tests passed"
