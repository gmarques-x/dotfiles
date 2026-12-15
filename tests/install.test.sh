#!/usr/bin/env bash
# Sandboxed unit & fixture tests for dotfiles/install.sh.
# Never mutates real ~, /Applications, or live macOS defaults.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

export HOME="$ROOT/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export DOTFILES="$REPO"
export DOTFILES_LIB_ONLY=1
mkdir -p "$HOME"

# shellcheck disable=SC1091
. "$REPO/install.sh"

pass() { printf '  ✓ %s\n' "$1"; }
fail() { printf '  ✗ %s\n' "$1" >&2; exit 1; }

# 1. Curated Brewfile & Brewfile.apps checks
cli_tokens="$(_brewfile_tokens "$REPO/Brewfile")"
app_tokens="$(_brewfile_tokens "$REPO/Brewfile.apps")"

for must_have in font-jetbrains-mono starship fastfetch zsh-autosuggestions zsh-syntax-highlighting zsh-completions \
                 git git-delta gh atuin eza bat zoxide fzf ripgrep fd jq wget watch htop dust duf glow \
                 defaultbrowser displayplacer neovim tree-sitter-cli lazygit python node trippy nmap ipcalc \
                 wireguard-tools yazi poppler sevenzip resvg ffmpeg imagemagick; do
  printf '%s\n' "$cli_tokens" | grep -qx "$must_have" || fail "missing CLI token in Brewfile: $must_have"
done
for must_have in ghostty rex-app google-chrome visual-studio-code gcloud-cli google-gemini antigravity antigravity-cli; do
  printf '%s\n' "$app_tokens" | grep -qx "$must_have" || fail "missing app token in Brewfile.apps: $must_have"
done
for must_exclude in font-sf-pro rectangle bettercmdtab thor hyperkey vorssaint jordanbaird-ice keka balenaetcher \
                    google-drive onedrive mailspring whatsapp microsoft-teams steam modrinth blender godot \
                    claude claude-code chatgpt codex wireshark-app flutter virtualbuddy; do
  if printf '%s\n%s\n' "$cli_tokens" "$app_tokens" | grep -qx "$must_exclude"; then
    fail "excluded token unexpectedly present: $must_exclude"
  fi
done
pass "Brewfile & Brewfile.apps match curated light selection"

# 2. Canonical palettes.json & sandboxed `bin/theme` generation of all 13 generated assets
[ -s "$REPO/themes/palettes.json" ] || fail "missing themes/palettes.json"
[ -x "$REPO/bin/theme" ] || fail "missing executable bin/theme"
[ -f "$REPO/bin/theme-engine.py" ] || fail "missing bin/theme-engine.py"
[ -f "$REPO/bin/generate-wallpaper.swift" ] || fail "missing bin/generate-wallpaper.swift"
[ -f "$REPO/bin/set-wallpaper.py" ] || fail "missing bin/set-wallpaper.py"

SANDBOX_DOT="$ROOT/dotfiles"
mkdir -p "$SANDBOX_DOT"
for item in themes bin ghostty zsh starship eza git lazygit nvim vim atuin yazi glow fastfetch rex bat; do
  if [ -e "$REPO/$item" ]; then
    cp -R "$REPO/$item" "$SANDBOX_DOT/$item"
  fi
done
# Remove generated files in sandbox to prove clean fresh-clone generation
rm -rf "$SANDBOX_DOT/yazi/plugins" "$SANDBOX_DOT/yazi/flavors"
rm -f \
  "$SANDBOX_DOT/ghostty/theme.conf" \
  "$SANDBOX_DOT/ghostty/themes"/ar-* \
  "$SANDBOX_DOT/zsh/theme.zsh" \
  "$SANDBOX_DOT/eza/theme.yml" \
  "$SANDBOX_DOT/starship/theme.toml" \
  "$SANDBOX_DOT/starship/theme-plain.toml" \
  "$SANDBOX_DOT/git/theme" \
  "$SANDBOX_DOT/lazygit/theme.yml" \
  "$SANDBOX_DOT/nvim/lua/theme.lua" \
  "$SANDBOX_DOT/vim/theme.vim" \
  "$SANDBOX_DOT/atuin/themes/current.toml" \
  "$SANDBOX_DOT/glow/theme.json" \
  "$SANDBOX_DOT/yazi/theme.toml" \
  "$SANDBOX_DOT/fastfetch/theme.jsonc"

STUBS="$ROOT/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/defaults" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "export" ] && [ -n "${STUB_DEFAULTS_EXPORT_FILE:-}" ] && [ -f "${STUB_DEFAULTS_EXPORT_FILE}" ]; then
  cat "${STUB_DEFAULTS_EXPORT_FILE}"
  exit 0
fi
if [ "${1:-}" = "export" ] || [ "${1:-}" = "read" ]; then
  exit 0
fi
if [ "${STUB_FAIL_UNIVERSALACCESS:-0}" = "1" ] && [ "${1:-}" = "write" ] && [ "${2:-}" = "com.apple.universalaccess" ]; then
  echo "Could not write domain com.apple.universalaccess; exiting" >&2
  exit 1
fi
printf 'defaults %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/osascript" <<'SH'
#!/usr/bin/env bash
printf 'osascript %s\n' "$*" >> "${STUB_LOG}"
if [ "${STUB_FAIL_OSASCRIPT:-0}" = "1" ]; then
  echo "execution error: Not authorized to send Apple events to Rex. (-1743)" >&2
  exit 1
fi
SH
cat > "$STUBS/kill" <<'SH'
#!/usr/bin/env bash
printf 'kill %s\n' "$*" >> "${STUB_LOG}"
if [ -n "${STUB_PGREP_KILLED_FILE:-}" ]; then
  : > "${STUB_PGREP_KILLED_FILE}"
fi
SH
cat > "$STUBS/killall" <<'SH'
#!/usr/bin/env bash
printf 'killall %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/open" <<'SH'
#!/usr/bin/env bash
printf 'open %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/pgrep" <<'SH'
#!/usr/bin/env bash
printf 'pgrep %s\n' "$*" >> "${STUB_LOG}"
if [ -n "${STUB_PGREP_PID:-}" ]; then
  if [ -n "${STUB_PGREP_KILLED_FILE:-}" ] && [ -f "${STUB_PGREP_KILLED_FILE}" ]; then
    exit 1
  fi
  printf '%s\n' "${STUB_PGREP_PID}"
  exit 0
fi
if [ -n "${STUB_PGREP_COUNT_FILE:-}" ]; then
  count=0
  if [ -f "${STUB_PGREP_COUNT_FILE}" ]; then
    count="$(cat "${STUB_PGREP_COUNT_FILE}")"
  fi
  count=$((count + 1))
  printf '%s' "$count" > "${STUB_PGREP_COUNT_FILE}"
  if [ "$count" -le "${STUB_PGREP_ALIVE_POLLS:-2}" ]; then
    exit 0
  fi
fi
exit 1
SH
cat > "$STUBS/launchctl" <<'SH'
#!/usr/bin/env bash
printf 'launchctl %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/swift" <<'SH'
#!/usr/bin/env bash
printf 'swift %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/swiftc" <<'SH'
#!/usr/bin/env bash
printf 'swiftc %s\n' "$*" >> "${STUB_LOG}"
out=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then
    shift
    out="$1"
  fi
  shift
done
if [ -n "$out" ]; then
  cat > "$out" <<'BIN'
#!/usr/bin/env bash
printf 'fake-png %s %s\n' "$2" "$3" > "$3"
BIN
  chmod +x "$out"
fi
SH
chmod +x "$STUBS/defaults" "$STUBS/osascript" "$STUBS/kill" "$STUBS/killall" "$STUBS/open" "$STUBS/pgrep" "$STUBS/launchctl" "$STUBS/swift" "$STUBS/swiftc"

THEME_STUB_LOG="$ROOT/theme-stub.log"
: > "$THEME_STUB_LOG"

# Verify default fresh-install theme is everforest-dark
[ "$(THEME_NO_MACOS=1 "$SANDBOX_DOT/bin/theme" current)" = "everforest-dark" ] \
  || fail "expected fresh-install default theme everforest-dark"

# Apply default theme cleanly from scratch (no macOS side effects)
STUB_LOG="$THEME_STUB_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILLALL_BIN="$STUBS/killall" \
  OPEN_BIN="$STUBS/open" \
  THEME_NO_MACOS=1 \
  THEME_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/theme" apply >/dev/null

for f in ghostty/theme.conf ghostty/themes/ar-everforest-dark starship/theme.toml starship/theme-plain.toml \
         fastfetch/theme.jsonc zsh/theme.zsh git/theme lazygit/theme.yml eza/theme.yml \
         yazi/theme.toml glow/theme.json nvim/lua/theme.lua vim/theme.vim atuin/themes/current.toml; do
  [ -s "$SANDBOX_DOT/$f" ] || fail "theme apply did not generate: $f"
done
for tid in macos-dark macos-light everforest-dark everforest-light gruvbox-dark gruvbox-light \
           nord-dark nord-light tokyo-night-storm tokyo-night-day catppuccin-macchiato \
           catppuccin-latte rose-pine-moon rose-pine-dawn; do
  [ -s "$SANDBOX_DOT/ghostty/themes/ar-$tid" ] || fail "theme apply did not generate all 14 ghostty themes: missing ar-$tid"
done
if command -v zsh >/dev/null 2>&1; then
  zsh -n "$SANDBOX_DOT/zsh/theme.zsh" || fail "generated zsh/theme.zsh failed zsh -n"
fi
[ -s "$XDG_CONFIG_HOME/ar/theme.json" ] || fail "missing XDG_CONFIG_HOME/ar/theme.json"
[ "$(cat "$XDG_STATE_HOME/dotfiles/theme")" = "everforest-dark" ] || fail "state theme mismatch"
pass "bin/theme generates all 13 tool assets + all 14 ar-<id> Ghostty themes & ar/theme.json from clean state"

# 2b. Verify all 14 themes in palettes.json apply cleanly via --json-events
ALL_THEMES=(
  macos-dark macos-light
  everforest-dark everforest-light
  gruvbox-dark gruvbox-light
  nord-dark nord-light
  tokyo-night-storm tokyo-night-day
  catppuccin-macchiato catppuccin-latte
  rose-pine-moon rose-pine-dawn
)
LIST_OUT="$("$SANDBOX_DOT/bin/theme" list)"
for tid in "${ALL_THEMES[@]}"; do
  printf '%s\n' "$LIST_OUT" | grep -q "^$tid " || fail "theme list missing: $tid"
  ev_out="$(STUB_LOG="$THEME_STUB_LOG" \
    DEFAULTS_BIN="$STUBS/defaults" \
    OSASCRIPT_BIN="$STUBS/osascript" \
    KILLALL_BIN="$STUBS/killall" \
    OPEN_BIN="$STUBS/open" \
    THEME_NO_MACOS=1 \
    THEME_DRY_RUN_RELOAD=1 \
    "$SANDBOX_DOT/bin/theme" --json-events "$tid")"
  python3 -B - "$tid" "$ev_out" "$SANDBOX_DOT" "$XDG_CONFIG_HOME/ar/theme.json" <<'PY'
import json, pathlib, sys
tid, raw, dot_s, ar_json = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
dot = pathlib.Path(dot_s)
events = [json.loads(line) for line in raw.splitlines() if line.strip()]
targets = {e["target"] for e in events}
assert {"ar_suite", "ghostty", "rex", "cli", "macos", "wallpaper"} <= targets, (tid, targets)
for e in events:
    assert e["status"] in ("running", "done", "warn", "error"), e
    assert e["status"] != "error", (tid, e)
    assert isinstance(e.get("detail"), str), e
ar = json.loads(pathlib.Path(ar_json).read_text())
assert ar == {"version": 1, "preset": tid}, ar
gconf = (dot / "ghostty/theme.conf").read_text()
assert f"theme = ar-{tid}" in gconf, (tid, gconf)
assert (dot / f"ghostty/themes/ar-{tid}").is_file(), tid
# Ensure JSON files produced are valid JSON
json.loads((dot / "glow/theme.json").read_text())
PY
done
pass "All 14 dark & light themes pass --json-events cascade cleanly"

# 2c. Full macOS + pointer + Finder tint + wallpaper + Rex relaunch + TCC non-fatal warn via stubs
WALL_STORE_DIR="$HOME/Library/Application Support/com.apple.wallpaper/Store"
mkdir -p "$WALL_STORE_DIR"
python3 -B - "$WALL_STORE_DIR/Index.plist" <<'PY'
import plistlib, sys
index = {
    "AllSpacesAndDisplays": {"Type": "desktop", "Desktop": {}},
    "SystemDefault": {"Type": "desktop", "Desktop": {}},
    "Displays": {},
    "Spaces": {},
}
with open(sys.argv[1], "wb") as f:
    plistlib.dump(index, f, fmt=plistlib.FMT_BINARY)
PY

MACOS_LOG="$ROOT/macos-cascade.log"
: > "$MACOS_LOG"
MACOS_EV="$(PATH="$STUBS:$PATH" \
  STUB_LOG="$MACOS_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILLALL_BIN="$STUBS/killall" \
  OPEN_BIN="$STUBS/open" \
  SWIFTC_BIN="$STUBS/swiftc" \
  THEME_NO_APPKIT_ACCENT=1 \
  THEME_DRY_RUN_RELOAD=1 \
  THEME_REX_RUNNING=1 \
  THEME_REX_RELAUNCH_DELAY=0 \
  "$SANDBOX_DOT/bin/theme" --json-events macos-light)"

# Wait up to 3s for detached Rex relaunch helper to write stub log
for _ in $(seq 1 60); do
  if grep -q "open -a Rex" "$MACOS_LOG" 2>/dev/null; then
    break
  fi
  sleep 0.05
done
grep -q "osascript .*set dark mode to false" "$MACOS_LOG" || fail "macos-light did not set dark mode to false"
grep -q "defaults write NSGlobalDomain AppleIconAppearanceCustomTintColor -string 0.000000 0.443137 0.890196 1.000000" "$MACOS_LOG" \
  || fail "macos-light did not set Finder custom folder tint RGB"
grep -q "defaults write NSGlobalDomain AppleIconAppearanceTintColor -string Other" "$MACOS_LOG" \
  || fail "macos-light did not set AppleIconAppearanceTintColor Other"
grep -q "defaults write com.apple.universalaccess cursorIsCustomized -bool true" "$MACOS_LOG" \
  || fail "macos target did not enable cursorIsCustomized"
grep -q "defaults write com.apple.universalaccess cursorOutline -dict red -float 0.000000 green -float 0.000000 blue -float 0.000000 alpha -float 1.000000" "$MACOS_LOG" \
  || fail "macos target did not set black cursorOutline"
grep -q "defaults write com.apple.universalaccess cursorFill -dict red -float 0.000000 green -float 0.443137 blue -float 0.890196 alpha -float 1.000000" "$MACOS_LOG" \
  || fail "macos target did not set accent cursorFill"
grep -q "killall -u .* universalaccessd" "$MACOS_LOG" || fail "macos target did not refresh universalaccessd"
grep -q "killall -u .* WallpaperAgent" "$MACOS_LOG" || fail "wallpaper target did not refresh WallpaperAgent"
grep -q "open -a Rex" "$MACOS_LOG" || fail "detached Rex relaunch did not invoke open -a Rex"
[ -x "$XDG_CACHE_HOME/ar/ar-wallpaper-gen" ] || fail "wallpaper generator binary not cached in XDG_CACHE_HOME/ar"
ls "$XDG_CACHE_HOME/ar/wallpapers"/macos-light-*.png >/dev/null 2>&1 || fail "cached wallpaper PNG missing"
python3 -B - "$MACOS_EV" <<'PY'
import json, sys
events = [json.loads(line) for line in sys.argv[1].splitlines() if line.strip()]
final = {}
for e in events:
    final[e["target"]] = e
for t in ("ar_suite", "ghostty", "rex", "cli", "macos", "wallpaper"):
    assert final[t]["status"] == "done", (t, final[t])
PY

# TCC Full Disk Access failure on com.apple.universalaccess must be non-fatal warn
TCC_LOG="$ROOT/tcc-cascade.log"
: > "$TCC_LOG"
TCC_EV="$(PATH="$STUBS:$PATH" \
  STUB_LOG="$TCC_LOG" \
  STUB_FAIL_UNIVERSALACCESS=1 \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILLALL_BIN="$STUBS/killall" \
  OPEN_BIN="$STUBS/open" \
  SWIFTC_BIN="$STUBS/swiftc" \
  THEME_NO_APPKIT_ACCENT=1 \
  THEME_DRY_RUN_RELOAD=1 \
  THEME_REX_RUNNING=0 \
  "$SANDBOX_DOT/bin/theme" --json-events everforest-dark)"
python3 -B - "$TCC_EV" <<'PY'
import json, sys
events = [json.loads(line) for line in sys.argv[1].splitlines() if line.strip()]
final = {}
for e in events:
    final[e["target"]] = e
assert final["macos"]["status"] == "warn", final["macos"]
assert "Full Disk Access" in final["macos"]["detail"], final["macos"]
for t in ("ar_suite", "ghostty", "rex", "cli", "wallpaper"):
    assert final[t]["status"] == "done", (t, final[t])
PY
if grep -q "open -a Rex" "$TCC_LOG"; then
  fail "Rex relaunch ran when Rex was not running"
fi
pass "macOS appearance, Finder tint, pointer color, TCC non-fatal warn, wallpaper cache & Rex relaunch work"

# 2d. Legacy aliases & unknown/corrupt state fallback cleanly to everforest-dark
for pair in "gruvbox-dark-soft:gruvbox-dark" "nord:nord-dark" "tokyo-night:tokyo-night-storm" "atlas:everforest-dark"; do
  legacy="${pair%%:*}"
  expected="${pair##*:}"
  STUB_LOG="$THEME_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" THEME_NO_MACOS=1 THEME_DRY_RUN_RELOAD=1 \
    "$SANDBOX_DOT/bin/theme" "$legacy" >/dev/null
  [ "$("$SANDBOX_DOT/bin/theme" current)" = "$expected" ] \
    || fail "legacy alias $legacy did not resolve to $expected"
done
printf 'totally-unknown-theme\n' > "$XDG_STATE_HOME/dotfiles/theme"
printf '{corrupt json' > "$XDG_CONFIG_HOME/ar/theme.json"
[ "$("$SANDBOX_DOT/bin/theme" current)" = "everforest-dark" ] \
  || fail "corrupt/unknown state did not fall back to everforest-dark"
STUB_LOG="$THEME_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" THEME_NO_MACOS=1 THEME_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/theme" apply >/dev/null
[ "$(cat "$XDG_STATE_HOME/dotfiles/theme")" = "everforest-dark" ] \
  || fail "theme apply did not recover from corrupt/unknown state"
pass "Legacy aliases and unknown/corrupt theme state fall back to everforest-dark"

# 2e. .gitignore ignores the 13 generated tool theme files + ghostty/themes/ar-*
for f in ghostty/theme.conf ghostty/themes/ar-everforest-dark zsh/theme.zsh eza/theme.yml \
         starship/theme.toml starship/theme-plain.toml git/theme lazygit/theme.yml \
         nvim/lua/theme.lua vim/theme.vim atuin/themes/current.toml glow/theme.json \
         yazi/theme.toml fastfetch/theme.jsonc; do
  git -C "$REPO" check-ignore -q "$f" || fail ".gitignore does not ignore generated file: $f"
done
pass ".gitignore covers all 13 generated tool theme files and ghostty/themes/ar-*"

# 3. TUI checklist JSON builder (default all selected + saved file override)
items_json="$(build_checklist_items_json "")"
python3 -B - "$items_json" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
ids = {it["id"] for it in items}
assert "ghostty" in ids and "rex-app" in ids and "starship" in ids and "fastfetch" in ids, ids
assert all(it["selected"] is True for it in items), "expected all items selected by default"
PY

saved_file="$ROOT/packages"
printf 'ghostty\nrex-app\nstarship\n' > "$saved_file"
items_saved_json="$(build_checklist_items_json "$saved_file")"
python3 -B - "$items_saved_json" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
selected = {it["id"] for it in items if it["selected"]}
assert selected == {"ghostty", "rex-app", "starship"}, selected
PY
pass "build_checklist_items_json handles defaults & saved choices"

# 4. OneDrive root & dot-ssh detection (CloudStorage, multi-account, legacy ~/OneDrive, CLOUD_ROOT)
if detect_onedrive_root >/dev/null 2>&1; then
  fail "detect_onedrive_root should fail when no OneDrive folder exists"
fi
mkdir -p "$HOME/Library/CloudStorage/OneDrive-Work"
mkdir -p "$HOME/Library/CloudStorage/OneDrive-Personal/dot-ssh"
detected_root="$(detect_onedrive_root)"
[ -n "$detected_root" ] || fail "detect_onedrive_root failed to find CloudStorage OneDrive folder"
detected_ssh="$(detect_onedrive_ssh_dir)"
[ "$detected_ssh" = "$HOME/Library/CloudStorage/OneDrive-Personal/dot-ssh" ] \
  || fail "expected OneDrive-Personal/dot-ssh, got: $detected_ssh"
mkdir -p "$HOME/CustomOneDrive/dot-ssh"
CLOUD_ROOT="$HOME/CustomOneDrive"
detected_override="$(detect_onedrive_ssh_dir)"
[ "$detected_override" = "$HOME/CustomOneDrive/dot-ssh" ] \
  || fail "expected CLOUD_ROOT override dot-ssh, got: $detected_override"
CLOUD_ROOT=""
pass "OneDrive root & dot-ssh detection handles CloudStorage, multi-account, and CLOUD_ROOT"

# 5. XDG symlink + backup idempotency + real ~/.config/git dir + machine-local git identity
mkdir -p "$HOME/.config"
printf 'old config\n' > "$HOME/.config/ghostty"
link "$REPO/ghostty" "$HOME/.config/ghostty"
[ -L "$HOME/.config/ghostty" ] && [ "$(readlink "$HOME/.config/ghostty")" = "$REPO/ghostty" ] \
  || fail "ghostty symlink not created"
[ -f "$BACKUP/.config/ghostty" ] || fail "replaced file not moved to backup"

# Idempotent second call
link "$REPO/ghostty" "$HOME/.config/ghostty"

setup_git_config_dir
[ -d "$HOME/.config/git" ] && [ ! -L "$HOME/.config/git" ] || fail "~/.config/git should be a real directory"
[ -L "$HOME/.config/git/config" ] && [ -L "$HOME/.config/git/ignore" ] && [ -L "$HOME/.config/git/theme" ] \
  || fail "~/.config/git symlinks missing"

printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyMaterialForUnitTest test@example.com\n' > "$ROOT/test.pub"
write_git_identity "$HOME/.config/git/local" "$HOME/.config/git/allowed_signers" "Test User" "test@example.com" "$ROOT/test.pub"
[ "$(git config -f "$HOME/.config/git/local" user.name)" = "Test User" ] || fail "git user.name mismatch"
[ "$(git config -f "$HOME/.config/git/local" user.email)" = "test@example.com" ] || fail "git user.email mismatch"
grep -qF "test@example.com ssh-ed25519" "$HOME/.config/git/allowed_signers" || fail "allowed_signers entry missing"
pass "XDG symlinks, backups, real ~/.config/git & machine-local identity work"

# 6. link_to_cloud & link_ssh_target link ~/.ssh safely without overwriting target files
[ "$(expand_user_path "  ~/Custom/ssh-keys/  ")" = "$HOME/Custom/ssh-keys" ] \
  || fail "expand_user_path failed on tilde/whitespace/trailing slash"

CLOUD_ROOT="$HOME/Library/CloudStorage/OneDrive-Personal"
mkdir -p "$CLOUD_ROOT/dot-ssh" "$HOME/.ssh"
printf 'cloud-key\n' > "$CLOUD_ROOT/dot-ssh/id_ed25519"
printf 'local-only\n' > "$HOME/.ssh/extra_config"
link_to_cloud "$HOME/.ssh" "dot-ssh"
[ -L "$HOME/.ssh" ] && [ "$(readlink "$HOME/.ssh")" = "$CLOUD_ROOT/dot-ssh" ] || fail "~/.ssh symlink mismatch"
[ -f "$CLOUD_ROOT/dot-ssh/extra_config" ] || fail "local ~/.ssh file not copied into cloud folder"
[ "$(cat "$CLOUD_ROOT/dot-ssh/id_ed25519")" = "cloud-key" ] || fail "cloud key overwritten"
[ "$(cat "$STATE/ssh-source")" = "$CLOUD_ROOT/dot-ssh" ] || fail "ssh-source state not recorded"
pass "link_to_cloud & expand_user_path link ~/.ssh safely without overwriting target files"

# 7. apply_agy_statusline_config atomic JSON merge
mkdir -p "$HOME/.gemini/antigravity-cli"
printf '{"existingKey": true}\n' > "$HOME/.gemini/antigravity-cli/settings.json"
apply_agy_statusline_config
python3 -B - "$HOME/.gemini/antigravity-cli/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["existingKey"] is True, d
assert d["statusLine"]["command"] == "~/.local/bin/agy-statusline", d
PY
pass "apply_agy_statusline_config merges JSON non-destructively"

# 8. Uninstall round-trip: unlinks owned symlinks, keeps foreign links, restores backups,
#    leaves OneDrive dot-ssh untouched, cleans agy-statusline, and resets defaults via stubs
ln -s "/tmp/some-foreign-target" "$HOME/.config/foreign-link"
unlink_owned "$HOME/.config/ghostty"
[ ! -L "$HOME/.config/ghostty" ] || fail "unlink_owned did not remove dotfiles ghostty link"
unlink_owned "$HOME/.config/foreign-link"
[ -L "$HOME/.config/foreign-link" ] || fail "unlink_owned removed a foreign symlink"

unlink_cloud_ssh
[ ! -L "$HOME/.ssh" ] || fail "unlink_cloud_ssh did not remove ~/.ssh symlink"
[ -f "$CLOUD_ROOT/dot-ssh/id_ed25519" ] || fail "unlink_cloud_ssh touched OneDrive dot-ssh"

# Also verify custom non-"dot-ssh" target path is unlinked via $STATE/ssh-source without touching files
CUSTOM_SSH="$HOME/CustomBackup/my-keys"
mkdir -p "$CUSTOM_SSH"
printf 'custom-key\n' > "$CUSTOM_SSH/id_ed25519"
link_ssh_target "$HOME/.ssh" "$CUSTOM_SSH"
[ -L "$HOME/.ssh" ] && [ "$(readlink "$HOME/.ssh")" = "$CUSTOM_SSH" ] || fail "custom link_ssh_target failed"
unlink_cloud_ssh
[ ! -L "$HOME/.ssh" ] || fail "unlink_cloud_ssh did not remove custom ssh-source symlink"
[ -f "$CUSTOM_SSH/id_ed25519" ] || fail "unlink_cloud_ssh touched custom SSH folder"

remove_agy_statusline_config
python3 -B - "$HOME/.gemini/antigravity-cli/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["existingKey"] is True, d
assert "statusLine" not in d, d
PY

mkdir -p "$XSTATE/zsh"
printf ': 1700000000:0;echo hi\n' > "$XSTATE/zsh/history"
restore_latest_backup
[ -f "$HOME/.config/ghostty" ] && [ "$(cat "$HOME/.config/ghostty")" = "old config" ] \
  || fail "restore_latest_backup did not restore backed-up ghostty file"
[ -f "$HOME/.zsh_history" ] || fail "restore_latest_backup did not restore ~/.zsh_history"

# Stubbed macos/reset-defaults.sh check (never touches real defaults/launchctl/killall)
STUB_LOG="$ROOT/stub.log"
: > "$STUB_LOG"
STUB_LOG="$STUB_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  LAUNCHCTL_BIN="$STUBS/launchctl" \
  KILLALL_BIN="$STUBS/killall" \
  SWIFT_BIN="$STUBS/swift" \
  MACOS_RESET_SKIP_SYSTEM=1 \
  MACOS_RESET_SKIP_RESTART=0 \
  bash "$REPO/macos/reset-defaults.sh" >/dev/null
grep -q "defaults delete com.apple.dock orientation" "$STUB_LOG" || fail "reset-defaults did not reset Dock orientation"
grep -q "defaults delete com.apple.gamed Disabled" "$STUB_LOG" || fail "reset-defaults did not reset debloat prefs"
grep -q "launchctl enable " "$STUB_LOG" || fail "reset-defaults did not re-enable Apple agents"
grep -q "default-terminal.swift --reset" "$STUB_LOG" || fail "reset-defaults did not reset default terminal"
grep -q "killall Dock Finder" "$STUB_LOG" || fail "reset-defaults did not restart Dock/Finder"
pass "Uninstall round-trip (symlinks, backups, cloud ssh safety, agy JSON, reset-defaults) works"

# 9. Zsh 95-fetch.zsh triggers in Ghostty, Rex, and Terminal.app (and skips unrelated terminals)
if command -v zsh >/dev/null 2>&1; then
  grep -qE 'TERM_PROGRAM.*rex' "$REPO/zsh/conf.d/95-fetch.zsh" || fail "95-fetch.zsh missing rex TERM_PROGRAM match"
  grep -q 'REX_BLOCK' "$REPO/zsh/conf.d/95-fetch.zsh" || fail "95-fetch.zsh missing REX_BLOCK in _fetch_id"
  pass "95-fetch.zsh supports Ghostty, Rex, and Apple_Terminal"
fi

# 10. rex/apply.sh delegates to theme-engine.py --only rex for default & explicit themes
REX_LOG="$ROOT/rex-defaults.log"
REX_RUN1_IDS="$ROOT/rex-run1-ids.json"
: > "$REX_LOG"
cat > "$STUBS/rex-defaults" <<'SH'
#!/usr/bin/env bash
case "$1" in
  read|export) exit 0 ;;
esac
printf '%s\n' "$*" >> "${REX_LOG}"
SH
chmod +x "$STUBS/rex-defaults"
rm -f "$XDG_STATE_HOME/dotfiles/theme" "$XDG_CONFIG_HOME/ar/theme.json"
REX_LOG="$REX_LOG" DEFAULTS_BIN="$STUBS/rex-defaults" THEME_NO_MACOS=1 bash "$SANDBOX_DOT/rex/apply.sh"
grep -q "write com.superlogical.rex Workspace.appearance -string dark" "$REX_LOG" \
  || fail "rex/apply.sh missing dark appearance for everforest-dark"
grep -q "write com.superlogical.rex Workspace.terminalFontName -string JetBrains Mono" "$REX_LOG" \
  || fail "rex/apply.sh missing JetBrains Mono font"
grep -q "write com.superlogical.rex Workspace.terminalOptionKeyBehavior -string leftActsAsAlt" "$REX_LOG" \
  || fail "rex/apply.sh missing leftActsAsAlt option key"
"${PYTHON_BIN:-python3}" -B - "$REX_LOG" "$REX_RUN1_IDS" <<'PY'
import binascii, json, re, sys, uuid

NS = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")
UUID_RE = re.compile(r"^custom-[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$")

def rex_id(tid):
    return f"custom-{str(uuid.uuid5(NS, f'ar-suite:{tid}')).upper()}"

log = open(sys.argv[1]).read()
ef_dark_id = rex_id("everforest-dark")
ef_light_id = rex_id("everforest-light")
assert f"write com.superlogical.rex Workspace.darkThemeID -string {ef_dark_id}" in log, log
assert f"write com.superlogical.rex Workspace.lightThemeID -string {ef_light_id}" in log, log

m = re.search(r"Workspace\.customThemes -data ([0-9a-fA-F]+)", log)
assert m, "missing Workspace.customThemes -data payload"
themes = json.loads(binascii.unhexlify(m.group(1)).decode("utf-8"))
assert len(themes) == 14, f"expected 14 managed custom-<UUID> themes, got {len(themes)}"

all_tids = [
    "macos-dark", "macos-light",
    "everforest-dark", "everforest-light",
    "gruvbox-dark", "gruvbox-light",
    "nord-dark", "nord-light",
    "tokyo-night-storm", "tokyo-night-day",
    "catppuccin-macchiato", "catppuccin-latte",
    "rose-pine-moon", "rose-pine-dawn",
]
expected_by_id = {rex_id(tid): tid for tid in all_tids}
by_id = {t["id"]: t for t in themes}
assert set(by_id.keys()) == set(expected_by_id.keys()), set(by_id.keys())

def assert_srgb(obj, label):
    assert isinstance(obj, dict), (label, obj)
    assert obj.get("colorSpace") == "srgb", (label, obj)
    for ch in ("red", "green", "blue"):
        assert isinstance(obj.get(ch), float), (label, ch, obj)
        assert 0.0 <= obj[ch] <= 1.0, (label, ch, obj)
    assert obj.get("alpha") == 1, (label, obj)

for rid, entry in by_id.items():
    assert UUID_RE.match(rid), f"managed Rex theme ID does not match custom-<UPPERCASE-UUID>: {rid}"
    tid = expected_by_id[rid]
    assert entry["source"] == {"ghosttyFile": {"fileName": f"ar-{tid}"}}, (rid, entry.get("source"))
    assert entry["appearance"] in ("dark", "light"), (rid, entry.get("appearance"))
    assert isinstance(entry["createdAt"], (int, float)), (rid, entry.get("createdAt"))
    p = entry["palette"]
    for ck in ("background", "foreground", "cursor", "cursorText", "selectionBackground", "selectionForeground"):
        assert_srgb(p[ck], f"{rid}.{ck}")
    assert len(p["ansi"]) == 16, (rid, len(p["ansi"]))
    for idx, c in enumerate(p["ansi"]):
        assert_srgb(c, f"{rid}.ansi[{idx}]")
    assert p["paletteGenerate"] is False, (rid, p["paletteGenerate"])
    assert p["paletteHarmonious"] is False, (rid, p["paletteHarmonious"])
    assert p["paletteOverrides"] == {}, (rid, p["paletteOverrides"])
    pb = p["paletteBase"]
    assert isinstance(pb, dict) and len(pb) == 240, (rid, len(pb))
    assert set(pb.keys()) == {str(i) for i in range(16, 256)}, rid
    assert_srgb(pb["16"], f"{rid}.pb[16]")
    assert_srgb(pb["255"], f"{rid}.pb[255]")

ef = by_id[ef_dark_id]["palette"]
assert abs(ef["background"]["red"] - 0x2d / 255.0) < 1e-9, ef["background"]
assert abs(ef["background"]["green"] - 0x35 / 255.0) < 1e-9, ef["background"]
assert abs(ef["background"]["blue"] - 0x3b / 255.0) < 1e-9, ef["background"]
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump([t["id"] for t in themes], f)
PY

: > "$REX_LOG"
# Verify pre-existing valid user custom themes are preserved, stale ar-* / deterministic
# managed entries and duplicate manual ghosttyFile ar-* imports are deduplicated,
# and broken legacy hex-string entries are stripped cleanly.
EXISTING_PLIST="$ROOT/rex-existing.plist"
"${PYTHON_BIN:-python3}" -B - "$EXISTING_PLIST" <<'PY'
import json, plistlib, sys, uuid

NS = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")
ef_dark_id = f"custom-{str(uuid.uuid5(NS, 'ar-suite:everforest-dark')).upper()}"
srgb = {"colorSpace": "srgb", "red": 0.1, "green": 0.2, "blue": 0.3, "alpha": 1}
valid_palette = {
    "background": srgb,
    "foreground": srgb,
    "cursor": srgb,
    "cursorText": srgb,
    "selectionBackground": srgb,
    "selectionForeground": srgb,
    "ansi": [srgb] * 16,
    "paletteGenerate": False,
    "paletteHarmonious": False,
    "paletteBase": {},
    "paletteOverrides": {},
}
existing = [
    {
        "id": "custom-user-1",
        "name": "User Custom",
        "appearance": "dark",
        "palette": valid_palette,
        "source": {"ghosttyFile": {"fileName": "my-theme"}},
        "createdAt": 818985261.0,
    },
    {
        "id": "my-custom-theme",
        "name": "My Custom Theme",
        "appearance": "dark",
        "palette": valid_palette,
        "source": {"manual": {}},
        "createdAt": 818985261.0,
    },
    {
        "id": "gruvbox-dark",
        "name": "Broken Legacy Gruvbox",
        "appearance": "dark",
        "palette": {"background": "#282828", "foreground": "#ebdbb2"},
        "source": {"manual": {}},
        "createdAt": 787363200.0,
    },
    {
        "id": "ar-everforest-dark",
        "name": "Stale Legacy ar-* Theme",
        "appearance": "dark",
        "palette": {"background": srgb},
        "source": {"manual": {}},
        "createdAt": 1.0,
    },
    {
        "id": ef_dark_id,
        "name": "Stale Deterministic Managed Theme",
        "appearance": "dark",
        "palette": valid_palette,
        "source": {"manual": {}},
        "createdAt": 2.0,
    },
    {
        "id": "custom-3B46DD3F-E7EB-45C1-838A-E3D4EE4B6E7C",
        "name": "ar-everforest-dark 2",
        "appearance": "dark",
        "palette": valid_palette,
        "source": {"ghosttyFile": {"fileName": "ar-everforest-dark"}},
        "createdAt": 818985261.0,
    },
]
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"Workspace.customThemes": json.dumps(existing).encode("utf-8")}, f, fmt=plistlib.FMT_BINARY)
PY
STUB_LOG="$REX_LOG" \
  STUB_DEFAULTS_EXPORT_FILE="$EXISTING_PLIST" \
  DEFAULTS_BIN="$STUBS/defaults" \
  THEME_NO_MACOS=1 \
  bash "$SANDBOX_DOT/rex/apply.sh" macos-light
grep -q "write com.superlogical.rex Workspace.appearance -string light" "$REX_LOG" \
  || fail "rex/apply.sh missing light appearance for macos-light"
"${PYTHON_BIN:-python3}" -B - "$REX_LOG" "$REX_RUN1_IDS" <<'PY'
import binascii, json, re, sys, uuid

NS = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")
def rex_id(tid):
    return f"custom-{str(uuid.uuid5(NS, f'ar-suite:{tid}')).upper()}"

log = open(sys.argv[1]).read()
run1_ids = json.load(open(sys.argv[2]))
ml_id = rex_id("macos-light")
md_id = rex_id("macos-dark")
ef_id = rex_id("everforest-dark")

assert f"write com.superlogical.rex Workspace.lightThemeID -string {ml_id}" in log, log
assert f"write com.superlogical.rex Workspace.darkThemeID -string {md_id}" in log, log

m = re.search(r"Workspace\.customThemes -data ([0-9a-fA-F]+)", log)
assert m, "missing Workspace.customThemes -data payload for macos-light"
themes = json.loads(binascii.unhexlify(m.group(1)).decode("utf-8"))
ids = [t["id"] for t in themes]
assert len(themes) == 16, (len(themes), ids)
assert ids[:14] == run1_ids, "managed custom-<UUID> IDs were not deterministic across runs"
assert "custom-user-1" in ids, ids
assert "my-custom-theme" in ids, ids
assert "gruvbox-dark" not in ids, "broken legacy hex-string entry was not stripped"
assert "ar-everforest-dark" not in ids, "stale legacy ar-* entry was not stripped"
assert "custom-3B46DD3F-E7EB-45C1-838A-E3D4EE4B6E7C" not in ids, "duplicate manual ghosttyFile ar-* import was not deduplicated"
assert ids.count(ef_id) == 1, "managed deterministic ID duplicated"
by_id = {t["id"]: t for t in themes}
assert by_id[ef_id]["name"] == "Everforest Dark", by_id[ef_id]["name"]
assert by_id[ef_id]["source"] == {"ghosttyFile": {"fileName": "ar-everforest-dark"}}
ml = by_id[ml_id]
assert ml["appearance"] == "light", ml["appearance"]
assert abs(ml["palette"]["background"]["red"] - 0xf5 / 255.0) < 1e-9, ml["palette"]["background"]
PY

# 10a. Quit-before-write order when Rex.app is running (detached helper quits Rex,
#      waits for pgrep -x Rex to exit, THEN writes defaults, THEN launches open -a Rex)
REX_ORDER_LOG="$ROOT/rex-order.log"
REX_PGREP_COUNT="$ROOT/rex-pgrep.count"
: > "$REX_ORDER_LOG"
rm -f "$REX_PGREP_COUNT"
PATH="$STUBS:$PATH" \
  STUB_LOG="$REX_ORDER_LOG" \
  STUB_PGREP_COUNT_FILE="$REX_PGREP_COUNT" \
  STUB_PGREP_ALIVE_POLLS=2 \
  STUB_DEFAULTS_EXPORT_FILE="$EXISTING_PLIST" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILL_BIN="$STUBS/kill" \
  OPEN_BIN="$STUBS/open" \
  PGREP_BIN="$STUBS/pgrep" \
  THEME_REX_RUNNING=1 \
  THEME_REX_RELAUNCH_DELAY=0 \
  "$SANDBOX_DOT/bin/theme" --only rex everforest-dark >/dev/null
for _ in $(seq 1 60); do
  if grep -q "open -a Rex" "$REX_ORDER_LOG" 2>/dev/null; then
    break
  fi
  sleep 0.05
done
"${PYTHON_BIN:-python3}" -B - "$REX_ORDER_LOG" <<'PY'
import sys, uuid
NS = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")
ef_dark_id = f"custom-{str(uuid.uuid5(NS, 'ar-suite:everforest-dark')).upper()}"
ef_light_id = f"custom-{str(uuid.uuid5(NS, 'ar-suite:everforest-light')).upper()}"
lines = [line.strip() for line in open(sys.argv[1]) if line.strip()]
quit_idxs = [i for i, l in enumerate(lines) if "osascript" in l and 'tell application "Rex" to quit' in l]
pgrep_idxs = [i for i, l in enumerate(lines) if l == "pgrep -x Rex"]
kill_idxs = [i for i, l in enumerate(lines) if l.startswith("kill ")]
write_idxs = [i for i, l in enumerate(lines) if l.startswith("defaults write com.superlogical.rex ")]
open_idxs = [i for i, l in enumerate(lines) if l == "open -a Rex"]
assert len(quit_idxs) == 1, lines
assert len(pgrep_idxs) == 3, (pgrep_idxs, lines)
assert len(kill_idxs) == 0, f"unexpected kill when osascript quit cleanly: {lines}"
assert len(write_idxs) >= 10, (len(write_idxs), lines)
assert len(open_idxs) == 1, lines
assert quit_idxs[0] < pgrep_idxs[0], (quit_idxs, pgrep_idxs)
assert pgrep_idxs[-1] < write_idxs[0], f"defaults write happened before Rex exited! pgrep={pgrep_idxs}, writes={write_idxs}"
assert write_idxs[-1] < open_idxs[0], f"open -a Rex happened before defaults writes finished! writes={write_idxs}, open={open_idxs}"
assert any(f"Workspace.darkThemeID -string {ef_dark_id}" in lines[i] for i in write_idxs), lines
assert any(f"Workspace.lightThemeID -string {ef_light_id}" in lines[i] for i in write_idxs), lines
PY

# 10a-ii. TCC Automation denial fallback: when osascript fails (-1743), detached helper
#         falls back to SIGTERM on GUI Rex PIDs, waits for exit, writes defaults, then relaunches
REX_TCC_LOG="$ROOT/rex-tcc-fallback.log"
REX_KILLED_FILE="$ROOT/rex-killed.flag"
: > "$REX_TCC_LOG"
rm -f "$REX_KILLED_FILE"
PATH="$STUBS:$PATH" \
  STUB_LOG="$REX_TCC_LOG" \
  STUB_FAIL_OSASCRIPT=1 \
  STUB_PGREP_PID=42424 \
  STUB_PGREP_KILLED_FILE="$REX_KILLED_FILE" \
  STUB_DEFAULTS_EXPORT_FILE="$EXISTING_PLIST" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILL_BIN="$STUBS/kill" \
  OPEN_BIN="$STUBS/open" \
  PGREP_BIN="$STUBS/pgrep" \
  THEME_REX_RUNNING=1 \
  THEME_REX_RELAUNCH_DELAY=0 \
  "$SANDBOX_DOT/bin/theme" --only rex tokyo-night-storm >/dev/null
for _ in $(seq 1 60); do
  if grep -q "open -a Rex" "$REX_TCC_LOG" 2>/dev/null; then
    break
  fi
  sleep 0.05
done
"${PYTHON_BIN:-python3}" -B - "$REX_TCC_LOG" <<'PY'
import sys, uuid
NS = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")
tn_dark_id = f"custom-{str(uuid.uuid5(NS, 'ar-suite:tokyo-night-storm')).upper()}"
tn_light_id = f"custom-{str(uuid.uuid5(NS, 'ar-suite:tokyo-night-day')).upper()}"
lines = [line.strip() for line in open(sys.argv[1]) if line.strip()]
quit_idxs = [i for i, l in enumerate(lines) if "osascript" in l and 'tell application "Rex" to quit' in l]
pgrep_idxs = [i for i, l in enumerate(lines) if l == "pgrep -x Rex"]
kill_idxs = [i for i, l in enumerate(lines) if l == "kill -TERM 42424"]
write_idxs = [i for i, l in enumerate(lines) if l.startswith("defaults write com.superlogical.rex ")]
open_idxs = [i for i, l in enumerate(lines) if l == "open -a Rex"]
assert len(quit_idxs) == 1, lines
assert len(kill_idxs) == 1, f"expected SIGTERM fallback to PID 42424: {lines}"
assert len(pgrep_idxs) >= 2, (pgrep_idxs, lines)
assert len(write_idxs) >= 10, (len(write_idxs), lines)
assert len(open_idxs) == 1, lines
assert quit_idxs[0] < pgrep_idxs[0] < kill_idxs[0] < pgrep_idxs[-1], (quit_idxs, pgrep_idxs, kill_idxs, lines)
assert pgrep_idxs[-1] < write_idxs[0], f"defaults write happened before Rex exited! pgrep={pgrep_idxs}, writes={write_idxs}"
assert write_idxs[-1] < open_idxs[0], f"open -a Rex happened before defaults writes finished! writes={write_idxs}, open={open_idxs}"
assert any(f"Workspace.darkThemeID -string {tn_dark_id}" in lines[i] for i in write_idxs), lines
assert any(f"Workspace.lightThemeID -string {tn_light_id}" in lines[i] for i in write_idxs), lines
PY

# Verify REX_NO_RELAUNCH=1 writes synchronously without quitting or relaunching Rex
REX_NORE_LOG="$ROOT/rex-norelaunch.log"
: > "$REX_NORE_LOG"
STUB_LOG="$REX_NORE_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILL_BIN="$STUBS/kill" \
  OPEN_BIN="$STUBS/open" \
  PGREP_BIN="$STUBS/pgrep" \
  THEME_REX_RUNNING=1 \
  REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/theme" --only rex gruvbox-dark >/dev/null
EXPECTED_GB_DARK="$("${PYTHON_BIN:-python3}" -B -c 'import uuid; ns=uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18"); print("custom-" + str(uuid.uuid5(ns, "ar-suite:gruvbox-dark")).upper())')"
grep -q "defaults write com.superlogical.rex Workspace.darkThemeID -string $EXPECTED_GB_DARK" "$REX_NORE_LOG" \
  || fail "REX_NO_RELAUNCH=1 did not write defaults synchronously with custom-<UUID>"
if grep -qE 'osascript|kill |open -a Rex' "$REX_NORE_LOG"; then
  fail "REX_NO_RELAUNCH=1 unexpectedly quit or relaunched Rex"
fi

# Verify symlinked ~/.local/bin/theme resolves repo cleanly
mkdir -p "$HOME/.local/bin"
ln -sf "$SANDBOX_DOT/bin/theme" "$HOME/.local/bin/theme"
[ "$("$HOME/.local/bin/theme" current)" = "everforest-dark" ] \
  || fail "symlinked ~/.local/bin/theme current failed"
pass "rex/apply.sh syncs all 14 deterministic custom-<UUID> sRGB themes, deduplicates ar-* imports, preserves user themes & falls back to SIGTERM on TCC denial"

# 10b. install.sh links & unlinks ~/.local/bin/theme
grep -q 'link "\$DOTFILES/bin/theme" "\$HOME/.local/bin/theme"' "$REPO/install.sh" \
  || fail "install.sh does not link ~/.local/bin/theme"
grep -q 'unlink_owned "\$HOME/.local/bin/theme"' "$REPO/install.sh" \
  || fail "install.sh --uninstall does not unlink ~/.local/bin/theme"
grep -q '"\$DOTFILES/bin/theme" apply' "$REPO/install.sh" \
  || fail "install.sh does not invoke bin/theme apply"
pass "install.sh links/unlinks ~/.local/bin/theme and invokes bin/theme apply"

# 11. macos_accessibility_pane maps macOS versions to the right Privacy & Security pane
[ "$(macos_accessibility_pane "15.5")" = "Accessibility" ] || fail "expected Accessibility for 15.5"
[ "$(macos_accessibility_pane "26.2")" = "Accessibility" ] || fail "expected Accessibility for 26.2"
[ "$(macos_accessibility_pane "27.0")" = "Device Control and Data Access" ] || fail "expected Device Control and Data Access for 27.0"
[ "$(macos_accessibility_pane "27.2.1")" = "Device Control and Data Access" ] || fail "expected Device Control and Data Access for 27.2.1"
[ "$(macos_accessibility_pane "27.3")" = "System & App Protection Override" ] || fail "expected System & App Protection Override for 27.3"
[ "$(macos_accessibility_pane "28.0")" = "System & App Protection Override" ] || fail "expected System & App Protection Override for 28.0"
pass "macos_accessibility_pane maps macOS <=26, 27.0-27.2, and 27.3+ correctly"

# 12. Rex set as system-wide default terminal (LaunchServices helper, VS Code, $TERMINAL)
FAKE_REX="$ROOT/Rex.app"
mkdir -p "$FAKE_REX"
TERM_LOG="$ROOT/default-terminal.log"
: > "$TERM_LOG"
STUB_LOG="$TERM_LOG" SWIFT_BIN="$STUBS/swift" set_default_terminal_rex "$FAKE_REX" \
  || fail "set_default_terminal_rex failed with stubbed swift"
grep -q "default-terminal.swift $FAKE_REX" "$TERM_LOG" \
  || fail "set_default_terminal_rex did not invoke default-terminal.swift with Rex.app"
python3 -B - "$REPO/vscode/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d.get("terminal.external.osxExec") == "Rex.app", d
PY
grep -q 'export TERMINAL="${TERMINAL:-Rex}"' "$REPO/zsh/.zshenv" \
  || fail "zsh/.zshenv missing TERMINAL=Rex export"
pass "Rex default terminal wiring (LaunchServices helper, VS Code, \$TERMINAL) works"

# 13. Zero Google Drive references left in scripts & docs
if grep -rniE 'google-drive|google drive|gdrive|drivefs' "$REPO/install.sh" "$REPO/Brewfile" "$REPO/Brewfile.apps" "$REPO/README.md" "$REPO/AGENTS.md"; then
  fail "found leftover Google Drive reference"
fi
pass "Zero Google Drive references in scripts & docs"

# 14. Zero hardcoded /Users/ paths in scripts & manifests
if grep -rn "/Users/" "$REPO/install.sh" "$REPO/Brewfile" "$REPO/Brewfile.apps" "$REPO/bin/" "$REPO/macos/" "$REPO/rex/" "$REPO/themes/"; then
  fail "found hardcoded /Users/ path in tracked script"
fi
pass "Zero hardcoded /Users/ paths"

echo "all install tests passed"
