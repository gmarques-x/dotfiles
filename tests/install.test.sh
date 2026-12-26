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
                 yazi poppler sevenzip resvg ffmpeg imagemagick; do
  printf '%s\n' "$cli_tokens" | grep -qx "$must_have" || fail "missing CLI token in Brewfile: $must_have"
done
for must_have in ghostty rex-app google-chrome visual-studio-code gcloud-cli google-gemini antigravity antigravity-cli blender; do
  printf '%s\n' "$app_tokens" | grep -qx "$must_have" || fail "missing app token in Brewfile.apps: $must_have"
done
for must_exclude in font-sf-pro rectangle bettercmdtab thor hyperkey vorssaint jordanbaird-ice keka balenaetcher \
                    google-drive onedrive mailspring whatsapp microsoft-teams steam modrinth godot \
                    claude claude-code chatgpt codex wireshark-app flutter virtualbuddy obsidian wireguard-tools; do
  if printf '%s\n%s\n' "$cli_tokens" "$app_tokens" | grep -qx "$must_exclude"; then
    fail "excluded token unexpectedly present: $must_exclude"
  fi
done
pass "Brewfile & Brewfile.apps match curated light selection"

# 2. Canonical palettes.json, 14 theme wallpapers & sandboxed `bin/themes` (no macOS appearance/pointer side effects)
[ -s "$REPO/themes/palettes.json" ] || fail "missing themes/palettes.json"
[ -x "$REPO/bin/themes" ] || fail "missing executable bin/themes"
[ -f "$REPO/bin/themes-engine.py" ] || fail "missing bin/themes-engine.py"
for removed in bin/theme bin/theme-engine.py bin/generate-wallpaper.swift bin/set-wallpaper.py; do
  [ ! -e "$REPO/$removed" ] || fail "removed artifact unexpectedly present: $removed"
done
! grep -q 'cursorIsCustomized\|cursorFill' "$REPO/macos/settings.sh" \
  || fail "macos/settings.sh should not set themed pointer color"

SANDBOX_DOT="$ROOT/dotfiles"
mkdir -p "$SANDBOX_DOT"
for item in themes bin ghostty zsh starship eza git lazygit nvim vim atuin yazi glow fastfetch rex bat vscode; do
  if [ -e "$REPO/$item" ]; then
    cp -R "$REPO/$item" "$SANDBOX_DOT/$item"
  fi
done
# Remove generated files in sandbox to prove clean fresh-clone generation
rm -rf "$SANDBOX_DOT/yazi/plugins" "$SANDBOX_DOT/yazi/flavors" "$SANDBOX_DOT/chrome" "$SANDBOX_DOT/antigravity"
rm -f \
  "$SANDBOX_DOT/ghostty/theme.conf" \
  "$SANDBOX_DOT/ghostty/themes"/dotfiles-* \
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
  "$SANDBOX_DOT/fastfetch/theme.jsonc" \
  "$SANDBOX_DOT/vscode/settings.theme.json"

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
chmod +x "$STUBS/defaults" "$STUBS/osascript" "$STUBS/kill" "$STUBS/killall" "$STUBS/open" "$STUBS/pgrep" "$STUBS/launchctl" "$STUBS/swift"

# Disallowed legacy targets must be rejected
for bad_target in ar_suite; do
  if "$SANDBOX_DOT/bin/themes" --only "$bad_target" everforest-dark >/dev/null 2>&1; then
    fail "bin/themes unexpectedly accepted disallowed target: $bad_target"
  fi
done

THEME_STUB_LOG="$ROOT/theme-stub.log"
: > "$THEME_STUB_LOG"

# Verify default fresh-install theme is everforest-dark
[ "$("$SANDBOX_DOT/bin/themes" current)" = "everforest-dark" ] \
  || fail "expected fresh-install default theme everforest-dark"

# Apply default theme cleanly from scratch (no live macOS/wallpaper side effects when disabled)
STUB_LOG="$THEME_STUB_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILLALL_BIN="$STUBS/killall" \
  OPEN_BIN="$STUBS/open" \
  REX_NO_RELAUNCH=1 \
  THEMES_DRY_RUN_RELOAD=1 \
  THEMES_NO_WALLPAPER=1 \
  THEMES_NO_MACOS=1 \
  THEMES_CHROME_RUNNING=0 \
  THEMES_ANTIGRAVITY_RUNNING=0 \
  "$SANDBOX_DOT/bin/themes" apply >/dev/null

for f in ghostty/theme.conf ghostty/themes/dotfiles-everforest-dark starship/theme.toml starship/theme-plain.toml \
         fastfetch/theme.jsonc zsh/theme.zsh git/theme lazygit/theme.yml eza/theme.yml \
         yazi/theme.toml glow/theme.json nvim/lua/theme.lua vim/theme.vim atuin/themes/current.toml \
         vscode/settings.theme.json chrome/theme/manifest.json antigravity/theme.json; do
  [ -s "$SANDBOX_DOT/$f" ] || fail "themes apply did not generate: $f"
done
for tid in macos-dark macos-light everforest-dark everforest-light gruvbox-dark gruvbox-light \
           nord-dark nord-light tokyo-night-storm tokyo-night-day catppuccin-macchiato \
           catppuccin-latte rose-pine-moon rose-pine-dawn; do
  [ -s "$SANDBOX_DOT/ghostty/themes/dotfiles-$tid" ] || fail "themes apply did not generate all 14 ghostty themes: missing dotfiles-$tid"
  [ -s "$SANDBOX_DOT/themes/wallpapers/$tid.jpg" ] || fail "missing wallpaper for theme: $tid"
done
if command -v zsh >/dev/null 2>&1; then
  zsh -n "$SANDBOX_DOT/zsh/theme.zsh" || fail "generated zsh/theme.zsh failed zsh -n"
fi
[ ! -e "$XDG_CONFIG_HOME/ar/theme.json" ] || fail "themes unexpectedly wrote ar/theme.json"
[ "$(cat "$XDG_STATE_HOME/dotfiles/theme")" = "everforest-dark" ] || fail "state theme mismatch"
if grep -qE 'NSGlobalDomain|com\.apple\.universalaccess|System Events|WallpaperAgent|universalaccessd' "$THEME_STUB_LOG"; then
  fail "themes unexpectedly touched macOS appearance/pointer or live WallpaperAgent during dry-run"
fi
pass "bin/themes generates all CLI/Ghostty/VS Code/Chrome/Antigravity assets + all 14 Ghostty themes & wallpapers"

# 2b. Verify all 14 themes in palettes.json apply cleanly via --json-events across all 9 targets
ALL_THEMES=(
  macos-dark macos-light
  everforest-dark everforest-light
  gruvbox-dark gruvbox-light
  nord-dark nord-light
  tokyo-night-storm tokyo-night-day
  catppuccin-macchiato catppuccin-latte
  rose-pine-moon rose-pine-dawn
)
LIST_OUT="$("$SANDBOX_DOT/bin/themes" list)"
for tid in "${ALL_THEMES[@]}"; do
  printf '%s\n' "$LIST_OUT" | grep -q "^$tid " || fail "themes list missing: $tid"
  ev_out="$(STUB_LOG="$THEME_STUB_LOG" \
    DEFAULTS_BIN="$STUBS/defaults" \
    OSASCRIPT_BIN="$STUBS/osascript" \
    KILLALL_BIN="$STUBS/killall" \
    OPEN_BIN="$STUBS/open" \
    REX_NO_RELAUNCH=1 \
    THEMES_DRY_RUN_RELOAD=1 \
    THEMES_CHROME_RUNNING=0 \
    THEMES_ANTIGRAVITY_RUNNING=0 \
    "$SANDBOX_DOT/bin/themes" --json-events "$tid")"
  python3 -B - "$tid" "$ev_out" "$SANDBOX_DOT" "$XDG_STATE_HOME" <<'PY'
import json, pathlib, sys
tid, raw, dot_s, state_s = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
dot = pathlib.Path(dot_s)
events = [json.loads(line) for line in raw.splitlines() if line.strip()]
targets = {e["target"] for e in events}
assert targets == {"ghostty", "rex", "cli", "vscode", "chrome", "antigravity", "apps", "wallpaper", "macos"}, (tid, targets)
for e in events:
    assert e["status"] in ("running", "done", "warn", "error"), e
    assert e["status"] != "error", (tid, e)
    assert isinstance(e.get("detail"), str), e
gconf = (dot / "ghostty/theme.conf").read_text()
assert f"theme = dotfiles-{tid}" in gconf, (tid, gconf)
assert (dot / f"ghostty/themes/dotfiles-{tid}").is_file(), tid
json.loads((dot / "glow/theme.json").read_text())
vsc = json.loads((dot / "vscode/settings.theme.json").read_text())
assert vsc.get("terminal.external.osxExec") == "Rex.app", (tid, vsc)
assert vsc.get("workbench.colorTheme") in ("Dark Modern", "Light Modern"), (tid, vsc)
chrome_m = json.loads((dot / "chrome/theme/manifest.json").read_text())
assert chrome_m["manifest_version"] == 3 and len(chrome_m["theme"]["colors"]["frame"]) == 3, (tid, chrome_m)
agy_t = json.loads((dot / "antigravity/theme.json").read_text())
assert agy_t["id"] == tid and agy_t["cliColorScheme"] == "terminal", (tid, agy_t)
apps_t = json.loads((pathlib.Path(state_s) / "dotfiles/theme.json").read_text())
assert apps_t["id"] == tid and apps_t["mode"] in ("dark", "light") and apps_t["accent_hex"].startswith("#"), (tid, apps_t)
wp_manifest = {t["id"]: t.get("wallpaper") for t in json.loads((dot / "themes/palettes.json").read_text())["themes"]}
assert wp_manifest.get(tid) == f"wallpapers/{tid}.jpg", (tid, wp_manifest.get(tid))
assert (dot / "themes" / wp_manifest[tid]).is_file(), (tid, wp_manifest[tid])
PY
done
pass "All 14 dark & light themes pass --json-events cascade across ghostty, rex, cli, vscode, chrome, antigravity, apps, wallpaper & macos"

# 2b2. Detailed sandboxed tests for vscode, chrome, and antigravity targets + agy-statusline palette
SB_VSC_DIR="$ROOT/sb-vscode/User"
mkdir -p "$SB_VSC_DIR"
ln -s "$SANDBOX_DOT/vscode/settings.json" "$SB_VSC_DIR/settings.json"
SB_CHROME_DIR="$ROOT/sb-chrome"
mkdir -p "$SB_CHROME_DIR/Default"
printf '{"browser":{"show_home_button":true},"extensions":{}}\n' > "$SB_CHROME_DIR/Default/Preferences"
SB_CHROME_POLICY="$ROOT/sb-chrome-policy/com.google.Chrome.plist"
mkdir -p "$(dirname "$SB_CHROME_POLICY")"
SB_AGY_CFG="$ROOT/sb-agy-cfg/config.json"
mkdir -p "$(dirname "$SB_AGY_CFG")"
printf '{"userSettings":{"autoExecutionPolicy":"EAGER","customThemeSeedsDark":{"background":"#000000","preset":"Onyx"}}}\n' > "$SB_AGY_CFG"
chmod 600 "$SB_AGY_CFG"
SB_AGY_CLI="$ROOT/sb-agy-cli/settings.json"
mkdir -p "$(dirname "$SB_AGY_CLI")"
printf '{"statusLine":{"type":"command","command":"~/.local/bin/agy-statusline","enabled":true}}\n' > "$SB_AGY_CLI"
chmod 600 "$SB_AGY_CLI"
SB_AGY_APP="$ROOT/sb-agy-app/app_storage.json"
mkdir -p "$(dirname "$SB_AGY_APP")"
printf '{"hubSurfaceBackgroundColor":"#070708","keepComputerAwake":"true","theme-preset-dark":"Onyx"}\n' > "$SB_AGY_APP"
SB_AGY_IDE="$ROOT/sb-agy-ide/User/settings.json"
mkdir -p "$(dirname "$SB_AGY_IDE")"
printf '{"editor.fontSize":14}\n' > "$SB_AGY_IDE"

# Run with apps closed -> updates VS Code symlink, Chrome Preferences & policy, Antigravity CLI/App/IDE
VSCODE_USER_SETTINGS_PATH="$SB_VSC_DIR/settings.json" \
  CHROME_USER_DATA_DIR="$SB_CHROME_DIR" \
  CHROME_POLICY_PLIST="$SB_CHROME_POLICY" \
  AGY_CLI_SETTINGS_PATH="$SB_AGY_CLI" \
  ANTIGRAVITY_APP_STORAGE_PATH="$SB_AGY_APP" \
  ANTIGRAVITY_IDE_SETTINGS_PATH="$SB_AGY_IDE" \
  THEMES_CHROME_RUNNING=0 \
  THEMES_ANTIGRAVITY_RUNNING=0 \
  THEMES_DRY_RUN_RELOAD=1 \
  REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only vscode gruvbox-light >/dev/null
# Chrome Cached Theme.pak must be cleared and manifest version must increment monotonically
printf 'stale-pak' > "$SANDBOX_DOT/chrome/theme/Cached Theme.pak"
VSCODE_USER_SETTINGS_PATH="$SB_VSC_DIR/settings.json" \
  CHROME_USER_DATA_DIR="$SB_CHROME_DIR" \
  CHROME_POLICY_PLIST="$SB_CHROME_POLICY" \
  THEMES_CHROME_RUNNING=0 \
  THEMES_DRY_RUN_RELOAD=1 \
  REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only chrome gruvbox-light >/dev/null
[ ! -e "$SANDBOX_DOT/chrome/theme/Cached Theme.pak" ] \
  || fail "apply_chrome did not remove stale Cached Theme.pak"
chrome_v1="$(python3 -B -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "$SANDBOX_DOT/chrome/theme/manifest.json")"
ANTIGRAVITY_CONFIG_PATH="$SB_AGY_CFG" \
  AGY_CLI_SETTINGS_PATH="$SB_AGY_CLI" \
  ANTIGRAVITY_APP_STORAGE_PATH="$SB_AGY_APP" \
  ANTIGRAVITY_IDE_SETTINGS_PATH="$SB_AGY_IDE" \
  THEMES_ANTIGRAVITY_RUNNING=0 \
  THEMES_DRY_RUN_RELOAD=1 \
  REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only antigravity gruvbox-light >/dev/null

python3 -B - "$SANDBOX_DOT" "$SB_VSC_DIR/settings.json" "$SB_CHROME_DIR/Default/Preferences" "$SB_CHROME_POLICY" "$SB_AGY_CFG" "$SB_AGY_CLI" "$SB_AGY_APP" "$SB_AGY_IDE" <<'PY'
import json, os, pathlib, plistlib, stat, sys
dot = pathlib.Path(sys.argv[1])
vsc_link, chrome_prefs, chrome_plist, agy_cfg, agy_cli, agy_app, agy_ide = map(pathlib.Path, sys.argv[2:9])

# VS Code migrated legacy symlink to settings.theme.json and switched to Light Modern
assert vsc_link.is_symlink(), "expected VS Code symlink"
assert pathlib.Path(os.path.realpath(str(vsc_link))) == (dot / "vscode/settings.theme.json").resolve()
vsc = json.loads(vsc_link.read_text())
assert vsc["workbench.colorTheme"] == "Light Modern", vsc
assert "[Light Modern]" in vsc["workbench.colorCustomizations"]
assert "[Dark Modern]" not in vsc["workbench.colorCustomizations"]
assert vsc["workbench.colorCustomizations"]["[Light Modern]"]["editor.background"] == "#fbf1c7"
assert vsc["terminal.external.osxExec"] == "Rex.app"

# Chrome manifest, Preferences (light=1, signed int32 SkColor for #af3a03), and policy plist
cm = json.loads((dot / "chrome/theme/manifest.json").read_text())
assert cm["theme"]["colors"]["toolbar"] == [251, 241, 199], cm
cp = json.loads(chrome_prefs.read_text())
assert cp["browser"]["show_home_button"] is True
assert cp["browser"]["theme"]["color_scheme2"] == 1
assert cp["browser"]["theme"]["user_color2"] < 0
pl = plistlib.loads(chrome_plist.read_bytes())
assert pl["BrowserThemeColor"] == "#fbf1c7", pl

# Antigravity Desktop config.json (themeMode + customThemeSeedsLight preserving dark seeds + 0600 mode), CLI, App storage, and IDE settings
cfg = json.loads(agy_cfg.read_text())
us = cfg["userSettings"]
assert stat.S_IMODE(agy_cfg.stat().st_mode) == 0o600
assert us["autoExecutionPolicy"] == "EAGER"
assert us["themeMode"] == "THEME_MODE_LIGHT"
assert us["customThemeSeedsDark"] == {"background": "#000000", "preset": "Onyx"}
assert us["customThemeSeedsLight"] == {
    "background": "#FBF1C7",
    "foregroundOverride": "#3C3836",
    "primary": "#AF3A03",
    "primaryForegroundOverride": "#FBF1C7",
    "preset": "Gruvbox Material",
}
ac = json.loads(agy_cli.read_text())
assert ac["colorScheme"] == "terminal" and ac["statusLine"]["command"] == "~/.local/bin/agy-statusline"
assert stat.S_IMODE(agy_cli.stat().st_mode) == 0o600
aa = json.loads(agy_app.read_text())
assert aa["hubSurfaceBackgroundColor"] == "#FBF1C7" and aa["theme-preset-light"] == "Gruvbox Material" and aa["keepComputerAwake"] == "true"
ai = json.loads(agy_ide.read_text())
assert ai["editor.fontSize"] == 14 and ai["workbench.colorTheme"] == "Light Modern"
PY

# Running Chrome must NOT have Preferences clobbered; custom dark theme without preset clears stale preset
CHROME_USER_DATA_DIR="$SB_CHROME_DIR" THEMES_CHROME_RUNNING=1 THEMES_DRY_RUN_RELOAD=1 REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only chrome everforest-dark >/dev/null
chrome_v2="$(python3 -B -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "$SANDBOX_DOT/chrome/theme/manifest.json")"
python3 -B - "$chrome_v1" "$chrome_v2" <<'PY'
import sys
v1 = tuple(int(x) for x in sys.argv[1].split("."))
v2 = tuple(int(x) for x in sys.argv[2].split("."))
assert v2 > v1, (v1, v2)
PY
ANTIGRAVITY_CONFIG_PATH="$SB_AGY_CFG" ANTIGRAVITY_APP_STORAGE_PATH="$SB_AGY_APP" AGY_CLI_SETTINGS_PATH="$SB_AGY_CLI" THEMES_ANTIGRAVITY_RUNNING=1 THEMES_DRY_RUN_RELOAD=1 REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only antigravity catppuccin-macchiato >/dev/null
python3 -B - "$SB_CHROME_DIR/Default/Preferences" "$SB_AGY_CFG" "$SB_AGY_APP" <<'PY'
import json, pathlib, sys
cp = json.loads(pathlib.Path(sys.argv[1]).read_text())
cfg = json.loads(pathlib.Path(sys.argv[2]).read_text())
aa = json.loads(pathlib.Path(sys.argv[3]).read_text())
assert cp["browser"]["theme"]["color_scheme2"] == 1, "Preferences should not be rewritten while Chrome runs"
assert cfg["userSettings"]["themeMode"] == "THEME_MODE_DARK"
assert cfg["userSettings"]["customThemeSeedsDark"]["background"] == "#24273A"
assert "preset" not in cfg["userSettings"]["customThemeSeedsDark"]
assert aa["hubSurfaceBackgroundColor"] == "#24273A"
assert "theme-preset-dark" not in aa
PY
# Re-apply everforest-dark for agy-statusline palette check below
ANTIGRAVITY_CONFIG_PATH="$SB_AGY_CFG" ANTIGRAVITY_APP_STORAGE_PATH="$SB_AGY_APP" AGY_CLI_SETTINGS_PATH="$SB_AGY_CLI" THEMES_DRY_RUN_RELOAD=1 REX_NO_RELAUNCH=1 \
  "$SANDBOX_DOT/bin/themes" --only antigravity everforest-dark >/dev/null

# agy-statusline renders truecolor ANSI from antigravity/theme.json
agy_sl_out="$(printf '{"agent_state":"idle","model":{"display_name":"Gemini"}}\n' | AGY_THEME_PATH="$SANDBOX_DOT/antigravity/theme.json" python3 -B "$SANDBOX_DOT/bin/agy-statusline.py")"
printf '%s' "$agy_sl_out" | grep -q '38;2;167;192;128' \
  || fail "agy-statusline.py did not render everforest-dark green truecolor ANSI"
pass "VS Code, Chrome, Antigravity targets & truecolor agy-statusline work safely in sandbox"

# 2b3. Detailed sandboxed tests for wallpaper target (WallpaperAgent Index.plist, linked preservation, dry-run & skip)
SB_WP_STORE="$ROOT/sb-wallpaper/Index.plist"
mkdir -p "$(dirname "$SB_WP_STORE")"
WP_STUB_LOG="$ROOT/wp-stub.log"
: > "$WP_STUB_LOG"
python3 -B - "$SB_WP_STORE" <<'PY'
import pathlib, plistlib, sys
store = pathlib.Path(sys.argv[1])
linked_blob = {"Content": {"Choices": [{"Provider": "com.apple.wallpaper.choice.aerials", "Files": [], "Configuration": b""}], "Shuffle": "$null"}}
data = {
    "AllSpacesAndDisplays": {"Type": "linked", "Linked": linked_blob},
    "SystemDefault": {"Type": "desktop", "Desktop": {"Content": {"Choices": []}}},
    "Displays": {"DISP-1": {"Type": "desktop", "Desktop": {"Content": {"Choices": []}}}},
    "Spaces": {
        "SPACE-1": {
            "Default": {"Type": "linked", "Linked": linked_blob},
            "Displays": {"DISP-1": {"Type": "desktop", "Desktop": {"Content": {"Choices": []}}}},
        }
    },
}
store.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
store.chmod(0o600)
PY

STUB_LOG="$WP_STUB_LOG" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" \
  "$SANDBOX_DOT/bin/themes" --only wallpaper nord-dark >/dev/null

python3 -B - "$SB_WP_STORE" "$SANDBOX_DOT" "$WP_STUB_LOG" <<'PY'
import os, pathlib, plistlib, stat, sys
store = pathlib.Path(sys.argv[1])
dot = pathlib.Path(sys.argv[2])
log = pathlib.Path(sys.argv[3]).read_text()
expected_uri = (dot / "themes" / "wallpapers" / "nord-dark.jpg").resolve().as_uri()
assert stat.S_IMODE(store.stat().st_mode) == 0o600, oct(store.stat().st_mode)
idx = plistlib.loads(store.read_bytes())

def check_entry(entry, expect_idle):
    assert entry["Type"] == ("individual" if expect_idle else "desktop"), entry["Type"]
    if expect_idle:
        assert "Idle" in entry and "Linked" not in entry, entry.keys()
    choice = entry["Desktop"]["Content"]["Choices"][0]
    assert choice["Provider"] == "com.apple.wallpaper.choice.image", choice
    cfg = plistlib.loads(choice["Configuration"])
    assert cfg == {"type": "imageFile", "url": {"relative": expected_uri}}, cfg
    opts = plistlib.loads(entry["Desktop"]["Content"]["EncodedOptionValues"])
    assert opts["values"]["placement"]["picker"]["_0"]["id"] == "Crop", opts

check_entry(idx["AllSpacesAndDisplays"], expect_idle=True)
check_entry(idx["SystemDefault"], expect_idle=False)
check_entry(idx["Displays"]["DISP-1"], expect_idle=False)
check_entry(idx["Spaces"]["SPACE-1"]["Default"], expect_idle=True)
check_entry(idx["Spaces"]["SPACE-1"]["Displays"]["DISP-1"], expect_idle=False)
assert "killall -u " in log and " WallpaperAgent" in log, log
PY

# Dry-run reload updates plist without calling killall; THEMES_NO_WALLPAPER skips both
: > "$WP_STUB_LOG"
STUB_LOG="$WP_STUB_LOG" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/themes" --only wallpaper tokyo-night-storm >/dev/null
[ ! -s "$WP_STUB_LOG" ] || fail "dry-run wallpaper reload unexpectedly invoked killall"
python3 -B - "$SB_WP_STORE" "$SANDBOX_DOT" <<'PY'
import pathlib, plistlib, sys
idx = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected_uri = (pathlib.Path(sys.argv[2]) / "themes" / "wallpapers" / "tokyo-night-storm.jpg").resolve().as_uri()
assert cfg["url"]["relative"] == expected_uri, cfg
PY

STUB_LOG="$WP_STUB_LOG" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" THEMES_NO_WALLPAPER=1 \
  "$SANDBOX_DOT/bin/themes" --only wallpaper rose-pine-dawn >/dev/null
[ ! -s "$WP_STUB_LOG" ] || fail "THEMES_NO_WALLPAPER unexpectedly invoked killall"
python3 -B - "$SB_WP_STORE" "$SANDBOX_DOT" <<'PY'
import pathlib, plistlib, sys
idx = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected_uri = (pathlib.Path(sys.argv[2]) / "themes" / "wallpapers" / "tokyo-night-storm.jpg").resolve().as_uri()
assert cfg["url"]["relative"] == expected_uri, "THEMES_NO_WALLPAPER should leave wallpaper store unchanged"
PY

# Missing wallpaper store degrades gracefully to warn (exit 0) without crashing
missing_wp_ev="$(WALLPAPER_STORE_PATH="$ROOT/nonexistent/Index.plist" KILLALL_BIN="$STUBS/killall" \
  "$SANDBOX_DOT/bin/themes" --json-events --only wallpaper everforest-dark)"
python3 -B - "$missing_wp_ev" <<'PY'
import json, sys
events = [json.loads(line) for line in sys.argv[1].splitlines() if line.strip()]
final = [e for e in events if e["target"] == "wallpaper" and e["status"] != "running"]
assert len(final) == 1 and final[0]["status"] == "warn", events
PY

# All 14 wallpapers are distinct image files
python3 -B - "$REPO/themes/palettes.json" "$REPO/themes" <<'PY'
import hashlib, json, pathlib, sys
manifest = json.loads(pathlib.Path(sys.argv[1]).read_text())["themes"]
themes_dir = pathlib.Path(sys.argv[2])
digests = set()
assert len(manifest) == 14, len(manifest)
for t in manifest:
    wp = themes_dir / t["wallpaper"]
    assert wp.is_file() and wp.stat().st_size > 10000, (t["id"], wp)
    digests.add(hashlib.sha256(wp.read_bytes()).hexdigest())
assert len(digests) == 14, f"expected 14 unique wallpapers, got {len(digests)}"
PY
pass "Sandboxed wallpaper target updates WallpaperAgent Index.plist across all Spaces & Displays and all 14 wallpapers are unique"

# 2b4. Shared XDG user-themes.json merge, per-theme wallpaper shelves, --wallpaper override & collision/malformed JSON safety
SB_USER_THEMES="$ROOT/sb-user-themes"
mkdir -p "$SB_USER_THEMES/wallpapers"
cp "$SANDBOX_DOT/themes/wallpapers/nord-dark.jpg" "$SB_USER_THEMES/wallpapers/custom-ocean-mist.jpg"
cp "$SANDBOX_DOT/themes/wallpapers/everforest-dark.jpg" "$SB_USER_THEMES/wallpapers/nord-custom.jpg"
EXPLICIT_WP="$ROOT/explicit-override.jpg"
cp "$SANDBOX_DOT/themes/wallpapers/gruvbox-dark.jpg" "$EXPLICIT_WP"

python3 -B - "$SB_USER_THEMES/user-themes.json" <<'PY'
import json, pathlib, sys
custom = {
    "id": "custom-ocean-mist",
    "family": "custom-ocean-mist",
    "name": "Ocean Mist",
    "mode": "dark",
    "accent": "aqua",
    "bg_dim": "#192229",
    "bg": "#212d36",
    "bg1": "#293843",
    "bg2": "#344654",
    "bg3": "#435869",
    "fg": "#dce5eb",
    "grey": "#6c7f8e",
    "grey2": "#889bab",
    "red": "#e37b7f",
    "orange": "#e69c73",
    "yellow": "#dfc17b",
    "green": "#8ec48a",
    "aqua": "#6ec5c2",
    "blue": "#74a8e0",
    "purple": "#b994de",
    "selection_bg": "#344654",
    "ansi": [
        "#192229", "#e37b7f", "#8ec48a", "#dfc17b",
        "#74a8e0", "#b994de", "#6ec5c2", "#dce5eb",
        "#6c7f8e", "#e37b7f", "#8ec48a", "#dfc17b",
        "#74a8e0", "#b994de", "#6ec5c2", "#dce5eb",
    ],
    "bat": "ansi",
    "yazi": "",
    "nvim_colorscheme": "habamax",
    "nvim_pre": "",
    "vim_colorscheme": "habamax",
    "vim_pre": "",
    "vim_plugin": "",
    "wallpaper": "wallpapers/custom-ocean-mist.jpg",
    "custom": True,
}
colliding = dict(custom, id="everforest-dark", name="Hijacked Everforest")
store = {
    "version": 1,
    "custom_themes": [custom, colliding],
    "shelves": {
        "nord-dark": {
            "selected": "wallpapers/nord-custom.jpg",
            "wallpapers": ["wallpapers/nord-custom.jpg"],
        }
    },
}
pathlib.Path(sys.argv[1]).write_text(json.dumps(store, indent=2) + "\n", encoding="utf-8")
PY

USER_LIST="$(THEMES_USER_DIR="$SB_USER_THEMES" "$SANDBOX_DOT/bin/themes" list)"
printf '%s\n' "$USER_LIST" | grep -q '^custom-ocean-mist ' \
  || fail "themes list did not include custom-ocean-mist from user-themes.json"
if printf '%s\n' "$USER_LIST" | grep -q 'Hijacked Everforest'; then
  fail "custom theme unexpectedly overwrote built-in everforest-dark"
fi

custom_ev="$(STUB_LOG="$THEME_STUB_LOG" \
  DEFAULTS_BIN="$STUBS/defaults" \
  OSASCRIPT_BIN="$STUBS/osascript" \
  KILLALL_BIN="$STUBS/killall" \
  OPEN_BIN="$STUBS/open" \
  REX_NO_RELAUNCH=1 \
  THEMES_DRY_RUN_RELOAD=1 \
  THEMES_CHROME_RUNNING=0 \
  THEMES_ANTIGRAVITY_RUNNING=0 \
  THEMES_USER_DIR="$SB_USER_THEMES" \
  WALLPAPER_STORE_PATH="$SB_WP_STORE" \
  "$SANDBOX_DOT/bin/themes" --json-events custom-ocean-mist)"
python3 -B - "$custom_ev" "$SB_WP_STORE" "$SB_USER_THEMES" <<'PY'
import json, pathlib, plistlib, sys
events = [json.loads(line) for line in sys.argv[1].splitlines() if line.strip()]
targets = {e["target"] for e in events}
assert targets == {"ghostty", "rex", "cli", "vscode", "chrome", "antigravity", "apps", "wallpaper", "macos"}, targets
for e in events:
    assert e["status"] != "error", e
idx = plistlib.loads(pathlib.Path(sys.argv[2]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected = (pathlib.Path(sys.argv[3]) / "wallpapers" / "custom-ocean-mist.jpg").resolve().as_uri()
assert cfg["url"]["relative"] == expected, (cfg, expected)
PY

# Per-theme shelf selection applies nord-custom.jpg when applying nord-dark wallpaper
THEMES_USER_DIR="$SB_USER_THEMES" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/themes" --only wallpaper nord-dark >/dev/null
python3 -B - "$SB_WP_STORE" "$SB_USER_THEMES" <<'PY'
import pathlib, plistlib, sys
idx = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected = (pathlib.Path(sys.argv[2]) / "wallpapers" / "nord-custom.jpg").resolve().as_uri()
assert cfg["url"]["relative"] == expected, (cfg, expected)
PY

# Explicit --wallpaper override takes precedence over shelf selection
THEMES_USER_DIR="$SB_USER_THEMES" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/themes" --only wallpaper --wallpaper "$EXPLICIT_WP" nord-dark >/dev/null
python3 -B - "$SB_WP_STORE" "$EXPLICIT_WP" <<'PY'
import pathlib, plistlib, sys
idx = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected = pathlib.Path(sys.argv[2]).resolve().as_uri()
assert cfg["url"]["relative"] == expected, (cfg, expected)
PY

# Malformed user-themes.json degrades cleanly to built-in themes and default wallpaper
printf '{broken json' > "$SB_USER_THEMES/user-themes.json"
THEMES_USER_DIR="$SB_USER_THEMES" WALLPAPER_STORE_PATH="$SB_WP_STORE" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/themes" --only wallpaper everforest-dark >/dev/null
python3 -B - "$SB_WP_STORE" "$SANDBOX_DOT" <<'PY'
import pathlib, plistlib, sys
idx = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
cfg = plistlib.loads(idx["AllSpacesAndDisplays"]["Desktop"]["Content"]["Choices"][0]["Configuration"])
expected = (pathlib.Path(sys.argv[2]) / "themes" / "wallpapers" / "everforest-dark.jpg").resolve().as_uri()
assert cfg["url"]["relative"] == expected, (cfg, expected)
PY
pass "XDG user-themes.json merge, per-theme wallpaper shelves, --wallpaper override & resilience work"

# 2b5. Sandboxed macos target (Finder folder tint, sidebar/system accent + black-outlined mouse pointer fill, never toggling dark mode)
MACOS_STUB_LOG="$ROOT/macos-target-stub.log"
: > "$MACOS_STUB_LOG"
STUB_LOG="$MACOS_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" KILLALL_BIN="$STUBS/killall" \
  "$SANDBOX_DOT/bin/themes" --only macos everforest-dark >/dev/null

python3 -B - "$MACOS_STUB_LOG" <<'PY'
import pathlib, sys
log = pathlib.Path(sys.argv[1]).read_text()
# Everforest Dark accent is green (#a7c080 -> 167/255=0.654902, 192/255=0.752941, 128/255=0.501961; macOS Green = 3)
assert "defaults write NSGlobalDomain AppleIconAppearanceCustomTintColor -string 0.654902 0.752941 0.501961 1.000000" in log, log
assert "defaults write NSGlobalDomain AppleIconAppearanceTintColor -string Other" in log, log
assert "defaults write NSGlobalDomain AppleAccentColor -int 3" in log, log
assert "defaults write com.apple.universalaccess cursorIsCustomized -bool true" in log, log
assert "defaults write com.apple.universalaccess cursorOutline -dict red -float 0.000000 green -float 0.000000 blue -float 0.000000 alpha -float 1.000000" in log, log
assert "defaults write com.apple.universalaccess cursorFill -dict red -float 0.654902 green -float 0.752941 blue -float 0.501961 alpha -float 1.000000" in log, log
assert "killall -u " in log and " universalaccessd" in log, log
assert "System Events" not in log and "dark mode" not in log, log
PY

# Verify nearest macOS system accent mapping across distinct theme hues
for pair in "gruvbox-dark:1" "catppuccin-macchiato:5" "rose-pine-moon:6" "nord-dark:4"; do
  tid="${pair%%:*}"
  code="${pair##*:}"
  : > "$MACOS_STUB_LOG"
  STUB_LOG="$MACOS_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
    "$SANDBOX_DOT/bin/themes" --only macos "$tid" >/dev/null
  grep -q "defaults write NSGlobalDomain AppleAccentColor -int $code" "$MACOS_STUB_LOG" \
    || fail "$tid did not map to expected AppleAccentColor $code"
done

# Dry-run reload writes defaults without restarting universalaccessd; THEMES_NO_MACOS skips all writes
: > "$MACOS_STUB_LOG"
STUB_LOG="$MACOS_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" KILLALL_BIN="$STUBS/killall" THEMES_DRY_RUN_RELOAD=1 \
  "$SANDBOX_DOT/bin/themes" --only macos nord-dark >/dev/null
if grep -q "universalaccessd" "$MACOS_STUB_LOG"; then
  fail "THEMES_DRY_RUN_RELOAD unexpectedly restarted universalaccessd"
fi
grep -q "AppleIconAppearanceCustomTintColor" "$MACOS_STUB_LOG" \
  || fail "dry-run macos target did not write Finder folder tint"

: > "$MACOS_STUB_LOG"
STUB_LOG="$MACOS_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" KILLALL_BIN="$STUBS/killall" THEMES_NO_MACOS=1 \
  "$SANDBOX_DOT/bin/themes" --only macos nord-dark >/dev/null
[ ! -s "$MACOS_STUB_LOG" ] || fail "THEMES_NO_MACOS unexpectedly wrote defaults or ran killall"
pass "Sandboxed macos target sets Finder folder tint, sidebar/system accent & black-outlined pointer fill without toggling Dark/Light mode"

# 2c. Legacy aliases & unknown/corrupt state fallback cleanly to everforest-dark
for pair in "gruvbox-dark-soft:gruvbox-dark" "nord:nord-dark" "tokyo-night:tokyo-night-storm" "atlas:everforest-dark"; do
  legacy="${pair%%:*}"
  expected="${pair##*:}"
  STUB_LOG="$THEME_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" REX_NO_RELAUNCH=1 THEMES_DRY_RUN_RELOAD=1 THEMES_NO_WALLPAPER=1 THEMES_NO_MACOS=1 \
    "$SANDBOX_DOT/bin/themes" "$legacy" >/dev/null
  [ "$("$SANDBOX_DOT/bin/themes" current)" = "$expected" ] \
    || fail "legacy alias $legacy did not resolve to $expected"
done
printf 'totally-unknown-theme\n' > "$XDG_STATE_HOME/dotfiles/theme"
[ "$("$SANDBOX_DOT/bin/themes" current)" = "everforest-dark" ] \
  || fail "unknown state did not fall back to everforest-dark"
STUB_LOG="$THEME_STUB_LOG" DEFAULTS_BIN="$STUBS/defaults" REX_NO_RELAUNCH=1 THEMES_DRY_RUN_RELOAD=1 THEMES_NO_WALLPAPER=1 THEMES_NO_MACOS=1 \
  "$SANDBOX_DOT/bin/themes" apply >/dev/null
[ "$(cat "$XDG_STATE_HOME/dotfiles/theme")" = "everforest-dark" ] \
  || fail "themes apply did not recover from unknown state"
pass "Legacy aliases and unknown theme state fall back to everforest-dark"

# 2d. .gitignore ignores all generated tool theme files + ghostty/themes/dotfiles-*
for f in ghostty/theme.conf ghostty/themes/dotfiles-everforest-dark zsh/theme.zsh eza/theme.yml \
         starship/theme.toml starship/theme-plain.toml git/theme lazygit/theme.yml \
         nvim/lua/theme.lua vim/theme.vim atuin/themes/current.toml glow/theme.json \
         yazi/theme.toml fastfetch/theme.jsonc vscode/settings.theme.json \
         chrome/theme/manifest.json "chrome/theme/Cached Theme.pak" antigravity/theme.json; do
  GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO" check-ignore -q "$f" || fail ".gitignore does not ignore generated file: $f"
done
pass ".gitignore covers all generated tool theme files and ghostty/themes/dotfiles-*"

# 3. TUI checklist JSON builder (default all selected + Brewfile-only + saved file override)
items_json="$(build_checklist_items_json "")"
python3 -B - "$items_json" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
assert len(items) >= 2, items
assert items[0]["id"] == "ghostty", items[0]
assert items[1]["id"] == "rex-app", items[1]
ids = {it["id"] for it in items}
assert "ghostty" in ids and "rex-app" in ids and "starship" in ids and "fastfetch" in ids, ids
assert "blender" in ids and "node" in ids, ids
forbidden = {"core", "vpn", "files", "editor", "command-center", "wireguard-tools"}
assert ids.isdisjoint(forbidden), f"moved tokens still in checklist: {ids & forbidden}"
assert all(it["selected"] is True for it in items), "expected all items selected by default"
PY

default_head="$(default_selected_tokens | head -n 2 | tr '\n' ' ')"
[ "$default_head" = "ghostty rex-app " ] || fail "default_selected_tokens must start with ghostty rex-app, got: $default_head"

saved_file="$ROOT/packages"
printf 'ghostty\nrex-app\nstarship\n' > "$saved_file"
items_saved_json="$(build_checklist_items_json "$saved_file")"
python3 -B - "$items_saved_json" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
selected = {it["id"] for it in items if it["selected"]}
assert selected == {"ghostty", "rex-app", "starship"}, selected
PY
pass "build_checklist_items_json handles Brewfile-only defaults & saved choices"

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

# 10. rex/apply.sh delegates to themes-engine.py --only rex for default & explicit themes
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
rm -f "$XDG_STATE_HOME/dotfiles/theme"
REX_LOG="$REX_LOG" DEFAULTS_BIN="$STUBS/rex-defaults" REX_NO_RELAUNCH=1 bash "$SANDBOX_DOT/rex/apply.sh"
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

for rid, entry in by_id.items():
    assert UUID_RE.match(rid), f"managed Rex theme ID does not match custom-<UPPERCASE-UUID>: {rid}"
    tid = expected_by_id[rid]
    assert entry["source"] == {"ghosttyFile": {"fileName": f"dotfiles-{tid}"}}, (rid, entry.get("source"))
    assert entry["appearance"] in ("dark", "light"), (rid, entry.get("appearance"))
with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump([t["id"] for t in themes], f)
PY

: > "$REX_LOG"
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
        "name": "dotfiles-everforest-dark 2",
        "appearance": "dark",
        "palette": valid_palette,
        "source": {"ghosttyFile": {"fileName": "dotfiles-everforest-dark"}},
        "createdAt": 818985261.0,
    },
]
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"Workspace.customThemes": json.dumps(existing).encode("utf-8")}, f, fmt=plistlib.FMT_BINARY)
PY
STUB_LOG="$REX_LOG" \
  STUB_DEFAULTS_EXPORT_FILE="$EXISTING_PLIST" \
  DEFAULTS_BIN="$STUBS/defaults" \
  REX_NO_RELAUNCH=1 \
  bash "$SANDBOX_DOT/rex/apply.sh" macos-light
"${PYTHON_BIN:-python3}" -B - "$REX_LOG" "$REX_RUN1_IDS" <<'PY'
import binascii, json, re, sys
log = open(sys.argv[1]).read()
run1_ids = json.load(open(sys.argv[2]))
m = re.search(r"Workspace\.customThemes -data ([0-9a-fA-F]+)", log)
assert m, "missing Workspace.customThemes -data payload"
themes = json.loads(binascii.unhexlify(m.group(1)).decode("utf-8"))
ids = [t["id"] for t in themes]
assert len(themes) == 15, (len(themes), ids)
assert ids[:14] == run1_ids, "managed custom-<UUID> IDs were not deterministic across runs"
assert "custom-user-1" in ids, ids
assert "ar-everforest-dark" not in ids, "stale legacy ar-* entry was not stripped"
assert "custom-3B46DD3F-E7EB-45C1-838A-E3D4EE4B6E7C" not in ids, "duplicate ghosttyFile dotfiles-* import was not deduplicated"
PY

# 10a. Quit-before-write & TCC SIGTERM fallback when Rex.app is running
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
  THEMES_REX_RUNNING=1 \
  THEMES_REX_RELAUNCH_DELAY=0 \
  "$SANDBOX_DOT/bin/themes" --only rex tokyo-night-storm >/dev/null
for _ in $(seq 1 60); do
  if grep -q "open -a Rex" "$REX_TCC_LOG" 2>/dev/null; then
    break
  fi
  sleep 0.05
done
"${PYTHON_BIN:-python3}" -B - "$REX_TCC_LOG" <<'PY'
import sys
lines = [line.strip() for line in open(sys.argv[1]) if line.strip()]
quit_idxs = [i for i, l in enumerate(lines) if "osascript" in l and 'tell application "Rex" to quit' in l]
pgrep_idxs = [i for i, l in enumerate(lines) if l == "pgrep -x Rex"]
kill_idxs = [i for i, l in enumerate(lines) if l == "kill -TERM 42424"]
write_idxs = [i for i, l in enumerate(lines) if l.startswith("defaults write com.superlogical.rex ")]
open_idxs = [i for i, l in enumerate(lines) if l == "open -a Rex"]
assert len(quit_idxs) == 1 and len(kill_idxs) == 1 and len(open_idxs) == 1, lines
assert quit_idxs[0] < pgrep_idxs[0] < kill_idxs[0] < pgrep_idxs[-1] < write_idxs[0], lines
assert write_idxs[-1] < open_idxs[0], lines
PY

# Verify symlinked ~/.local/bin/themes resolves repo cleanly
mkdir -p "$HOME/.local/bin"
ln -sf "$SANDBOX_DOT/bin/themes" "$HOME/.local/bin/themes"
[ "$("$HOME/.local/bin/themes" current)" = "everforest-dark" ] \
  || fail "symlinked ~/.local/bin/themes current failed"
pass "rex/apply.sh & detached Rex relaunch/SIGTERM fallback work cleanly via bin/themes"

# 10b. install.sh links & unlinks ~/.local/bin/themes and invokes bin/themes apply
grep -q 'link "\$DOTFILES/bin/themes" "\$HOME/.local/bin/themes"' "$REPO/install.sh" \
  || fail "install.sh does not link ~/.local/bin/themes"
grep -q 'unlink_owned "\$HOME/.local/bin/themes"' "$REPO/install.sh" \
  || fail "install.sh --uninstall does not unlink ~/.local/bin/themes"
grep -q '"\$DOTFILES/bin/themes" apply' "$REPO/install.sh" \
  || fail "install.sh does not invoke bin/themes apply"
pass "install.sh links/unlinks ~/.local/bin/themes and invokes bin/themes apply"

# 10c. Custom themes persist in themes/custom/ and symlink into $XDG_DATA_HOME/dotfiles/themes
grep -q 'setup_custom_themes_dir' "$REPO/install.sh" \
  || fail "install.sh does not call setup_custom_themes_dir"
grep -q 'unlink_owned "\$DATA/dotfiles/themes"' "$REPO/install.sh" \
  || fail "install.sh --uninstall does not unlink \$DATA/dotfiles/themes"

CT_DOT="$ROOT/ct-dot"
CT_DATA="$ROOT/ct-data"
mkdir -p "$CT_DOT/themes" "$CT_DATA/dotfiles/themes/wallpapers"
printf '{"version":1,"custom_themes":[],"shelves":{}}\n' > "$CT_DATA/dotfiles/themes/user-themes.json"
printf 'fake-jpg' > "$CT_DATA/dotfiles/themes/wallpapers/custom-migrated.jpg"

(
  DOTFILES="$CT_DOT"
  DATA="$CT_DATA"
  setup_custom_themes_dir
  [ -L "$CT_DATA/dotfiles/themes" ] || fail "setup_custom_themes_dir did not create symlink"
  [ "$(readlink "$CT_DATA/dotfiles/themes")" = "$CT_DOT/themes/custom" ] \
    || fail "custom themes symlink target mismatch"
  [ -s "$CT_DOT/themes/custom/user-themes.json" ] \
    || fail "setup_custom_themes_dir did not migrate existing user-themes.json"
  [ -s "$CT_DOT/themes/custom/wallpapers/custom-migrated.jpg" ] \
    || fail "setup_custom_themes_dir did not migrate existing custom wallpaper"
  # Re-running is idempotent
  setup_custom_themes_dir
  [ -L "$CT_DATA/dotfiles/themes" ] || fail "idempotent setup_custom_themes_dir broke symlink"
  # Uninstall removes only the symlink, preserving dotfiles/themes/custom
  unlink_owned "$CT_DATA/dotfiles/themes"
  [ ! -L "$CT_DATA/dotfiles/themes" ] || fail "unlink_owned did not remove custom themes symlink"
  [ -s "$CT_DOT/themes/custom/user-themes.json" ] \
    || fail "unlink_owned unexpectedly removed dotfiles/themes/custom contents"
) || fail "setup_custom_themes_dir sandbox verification failed"

# Tracked themes/custom/user-themes.json is valid, unignored, and all referenced wallpapers exist
if [ -f "$REPO/themes/custom/user-themes.json" ]; then
  if GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO" check-ignore -q "themes/custom/user-themes.json"; then
    fail ".gitignore must not ignore themes/custom/user-themes.json"
  fi
  python3 -B - "$REPO/themes/custom" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
data = json.loads((root / "user-themes.json").read_text(encoding="utf-8"))
assert isinstance(data.get("custom_themes"), list) and len(data["custom_themes"]) > 0, data
for entry in data["custom_themes"]:
    wp = entry.get("wallpaper", "")
    assert wp and (root / wp).is_file(), f"missing custom theme wallpaper: {wp}"
for tid, shelf in (data.get("shelves") or {}).items():
    for wp in shelf.get("wallpapers") or []:
        if wp != "default":
            assert (root / wp).is_file(), f"missing shelf wallpaper for {tid}: {wp}"
PY
  CT_LIST="$(XDG_DATA_HOME="$ROOT/ct-live-data" "$SANDBOX_DOT/bin/themes" list)"
  mkdir -p "$ROOT/ct-live-data/dotfiles"
  ln -sfn "$REPO/themes/custom" "$ROOT/ct-live-data/dotfiles/themes"
  CT_LIST="$(XDG_DATA_HOME="$ROOT/ct-live-data" "$SANDBOX_DOT/bin/themes" list)"
  printf '%s\n' "$CT_LIST" | grep -q '^custom-desert-days ' \
    || fail "themes list via linked themes/custom missing custom-desert-days"
  printf '%s\n' "$CT_LIST" | grep -q '^custom-desert-nights ' \
    || fail "themes list via linked themes/custom missing custom-desert-nights"
fi
pass "Custom themes persist in themes/custom/, symlink cleanly, and uninstall safely"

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
if grep -rn --exclude=workspace.json --exclude=workspace-mobile.json "/Users/" "$REPO/install.sh" "$REPO/Brewfile" "$REPO/Brewfile.apps" "$REPO/bin/" "$REPO/macos/" "$REPO/rex/" "$REPO/themes/"; then
  fail "found hardcoded /Users/ path in tracked script"
fi
pass "Zero hardcoded /Users/ paths"

# 15. Native desktop apps separated from dotfiles + macOS shortcut defaults intact
[ ! -e "$REPO/apps" ] || fail "apps/ directory should be moved out of dotfiles"
[ ! -e "$REPO/core" ] || fail "core/ directory should be moved out of dotfiles"
if grep -qE 'install_native_apps|uninstall_native_apps|build-app\.sh' "$REPO/install.sh"; then
  fail "install.sh still contains native Swift app installation logic"
fi
for hk in "hotkey 52 " "hotkey 60 " "hotkey 61 " "hotkey 79 " "hotkey 81 " "hotkey 184 "; do
  grep -q "$hk" "$REPO/macos/settings.sh" || fail "macos/settings.sh missing $hk"
done
pass "Native desktop apps cleanly separated and macOS key shortcuts retained"

# 18. Blender MCP conditional setup (only when Blender selected/installed, idempotent, safe uninstall)
MCP_CFG="$HOME/.gemini/config/mcp_config.json"
rm -f "$MCP_CFG"

# Absent Blender.app is a clean no-op
BLENDER_APP_PATH="$ROOT/NoSuchBlender.app" apply_blender_mcp_config
BLENDER_APP_PATH="$ROOT/NoSuchBlender.app" apply_blender_mcp_addon
[ ! -e "$MCP_CFG" ] || fail "apply_blender_mcp_config unexpectedly wrote mcp_config.json when Blender is absent"

# Stubbed Blender.app + uvx
FAKE_BLENDER_APP="$ROOT/Blender.app"
mkdir -p "$FAKE_BLENDER_APP/Contents/MacOS"
UVX_STUB="$ROOT/uvx-stub"
cat > "$UVX_STUB" <<'SH'
#!/usr/bin/env bash
if [ "${1-}" = "mcp-for-blender" ] && [ "${2-}" = "install-addon" ] && [ "${3-}" = "--addons-dir" ]; then
  mkdir -p "$4"
  printf '# stub blender_mcp\n' > "$4/blender_mcp.py"
  exit 0
fi
exit 1
SH
chmod +x "$UVX_STUB"

BLENDER_STATE="$ROOT/blender-addon-state"
cat > "$FAKE_BLENDER_APP/Contents/MacOS/Blender" <<'SH'
#!/usr/bin/env bash
addons_dir="$HOME/Library/Application Support/Blender/5.3/scripts/addons"
case "${*}" in
  *DOTFILES_MCP_STATUS*)
    if [ -f "$BLENDER_STATE" ]; then
      printf 'DOTFILES_MCP_STATUS:enabled\n'
    else
      printf 'DOTFILES_MCP_STATUS:missing\n'
    fi
    printf 'DOTFILES_MCP_ADDONS:%s\n' "$addons_dir"
    printf 'DOTFILES_MCP_VER:5.3\n'
    ;;
  *DOTFILES_MCP_ENABLE*)
    if [ -f "$addons_dir/blender_mcp.py" ]; then
      touch "$BLENDER_STATE"
      printf 'DOTFILES_MCP_ENABLE:ok\n'
    else
      printf 'DOTFILES_MCP_ENABLE:err\n'
    fi
    ;;
  *) exit 1 ;;
esac
SH
chmod +x "$FAKE_BLENDER_APP/Contents/MacOS/Blender"

BLENDER_PGREP_STUB="$ROOT/pgrep-none"
cat > "$BLENDER_PGREP_STUB" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$BLENDER_PGREP_STUB"

BLENDER_APP_PATH="$FAKE_BLENDER_APP" UVX_BIN="$UVX_STUB" apply_blender_mcp_config
python3 -B - "$MCP_CFG" "$UVX_STUB" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
b = d["mcpServers"]["blender"]
assert b["command"] == sys.argv[2] and b["args"] == ["mcp-for-blender"], b
assert "/opt/homebrew/bin" in b["env"]["PATH"], b
PY

# Preserves other mcpServers, upgrades legacy blender-mcp entry, and cleans only blender on uninstall
printf '{"mcpServers":{"other":{"command":"npx","args":["demo"]},"blender":{"command":"uvx","args":["blender-mcp"]}}}\n' > "$MCP_CFG"
BLENDER_APP_PATH="$FAKE_BLENDER_APP" UVX_BIN="$UVX_STUB" apply_blender_mcp_config
python3 -B - "$MCP_CFG" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert "other" in d["mcpServers"] and d["mcpServers"]["blender"]["args"] == ["mcp-for-blender"], d
PY

remove_blender_mcp_config
python3 -B - "$MCP_CFG" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert "other" in d["mcpServers"] and "blender" not in d["mcpServers"], d
PY

# Malformed mcp_config.json is preserved without clobbering
printf '{broken' > "$MCP_CFG"
BLENDER_APP_PATH="$FAKE_BLENDER_APP" UVX_BIN="$UVX_STUB" apply_blender_mcp_config >/dev/null 2>&1
[ "$(cat "$MCP_CFG")" = "{broken" ] || fail "apply_blender_mcp_config clobbered malformed JSON"

# Addon fresh install + enable via uvx, then idempotent already-enabled check
BLENDER_STATE="$BLENDER_STATE" BLENDER_APP_PATH="$FAKE_BLENDER_APP" UVX_BIN="$UVX_STUB" PGREP_BIN="$BLENDER_PGREP_STUB" \
  apply_blender_mcp_addon >/dev/null
[ -f "$HOME/Library/Application Support/Blender/5.3/scripts/addons/blender_mcp.py" ] \
  || fail "apply_blender_mcp_addon did not install blender_mcp.py"
[ -f "$BLENDER_STATE" ] || fail "apply_blender_mcp_addon did not enable blender_mcp"

BLENDER_STATE="$BLENDER_STATE" BLENDER_APP_PATH="$FAKE_BLENDER_APP" UVX_BIN="/nonexistent/uvx" BLENDER_ADDON_URL="file:///nonexistent" PGREP_BIN="$BLENDER_PGREP_STUB" \
  apply_blender_mcp_addon >/dev/null

# Verify install.sh gates Blender MCP strictly on has_app blender (and does not force uv in Brewfile)
grep -q 'if has_app blender && \[ -d' "$REPO/install.sh" || fail "install.sh must gate Blender MCP on has_app blender"
! printf '%s\n' "$cli_tokens" | grep -qx 'uv' || fail "uv should only be installed when blender is selected, not unconditionally in Brewfile"
pass "Blender MCP conditional setup, addon install/enable, and uninstall work in sandbox"

# 19. Hung or unreachable ssh-agent never hangs install.sh ssh-add or zsh/.zprofile
SSH_TEST_DIR="$ROOT/ssh-agent-test"
mkdir -p "$SSH_TEST_DIR"
HUNG_SOCK="$SSH_TEST_DIR/hung.sock"
LIVE_SOCK="$SSH_TEST_DIR/live.sock"
TEST_SSH_KEY="$SSH_TEST_DIR/id_ed25519"
printf 'dummy-key\n' > "$TEST_SSH_KEY"

# Start a listening-only Unix socket (mimics macOS launchd holding SSH_AUTH_SOCK open
# while com.openssh.ssh-agent crash-loops with exit code 255).
python3 -B - "$HUNG_SOCK" <<'PY' &
import os, signal, socket, sys, time
sock_path = sys.argv[1]
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(8)
def stop(*_a):
    try:
        srv.close()
    except OSError:
        pass
    try:
        os.unlink(sock_path)
    except OSError:
        pass
    sys.exit(0)
signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)
while True:
    time.sleep(1)
PY
HUNG_SRV_PID=$!

# Start a real isolated ssh-agent on its own socket for the healthy probe case.
ssh-agent -D -a "$LIVE_SOCK" >/dev/null 2>&1 &
LIVE_AGENT_PID=$!

# Wait briefly for both sockets to appear
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [ -S "$HUNG_SOCK" ] && [ -S "$LIVE_SOCK" ] && break
  sleep 0.05
done
[ -S "$HUNG_SOCK" ] || { kill "$HUNG_SRV_PID" "$LIVE_AGENT_PID" 2>/dev/null || true; fail "hung test socket did not start"; }
[ -S "$LIVE_SOCK" ] || { kill "$HUNG_SRV_PID" "$LIVE_AGENT_PID" 2>/dev/null || true; fail "live test ssh-agent did not start"; }

_ssh_test_cleanup() {
  kill "$HUNG_SRV_PID" "$LIVE_AGENT_PID" 2>/dev/null || true
  wait "$HUNG_SRV_PID" "$LIVE_AGENT_PID" 2>/dev/null || true
}

# 19a. probe_ssh_agent distinguishes live (0), hung (124), and missing/unreachable (2)
type probe_ssh_agent >/dev/null 2>&1 || { _ssh_test_cleanup; fail "install.sh missing probe_ssh_agent helper"; }
type add_ssh_key_to_agent >/dev/null 2>&1 || { _ssh_test_cleanup; fail "install.sh missing add_ssh_key_to_agent helper"; }

rc=0
SSH_AUTH_SOCK="$LIVE_SOCK" SSH_AGENT_PROBE_TIMEOUT=2 probe_ssh_agent || rc=$?
[ "$rc" -eq 0 ] || { _ssh_test_cleanup; fail "probe_ssh_agent expected 0 on live ssh-agent, got $rc"; }

rc=0
SSH_AUTH_SOCK="$HUNG_SOCK" SSH_AGENT_PROBE_TIMEOUT=1 probe_ssh_agent || rc=$?
[ "$rc" -eq 124 ] || { _ssh_test_cleanup; fail "probe_ssh_agent expected 124 on hung socket, got $rc"; }

rc=0
SSH_AUTH_SOCK="" SSH_AGENT_PROBE_TIMEOUT=1 probe_ssh_agent || rc=$?
[ "$rc" -eq 2 ] || { _ssh_test_cleanup; fail "probe_ssh_agent expected 2 when SSH_AUTH_SOCK is empty, got $rc"; }

rc=0
SSH_AUTH_SOCK="$SSH_TEST_DIR/missing.sock" SSH_AGENT_PROBE_TIMEOUT=1 probe_ssh_agent || rc=$?
[ "$rc" -eq 2 ] || { _ssh_test_cleanup; fail "probe_ssh_agent expected 2 on missing socket, got $rc"; }

# 19b. add_ssh_key_to_agent aborts cleanly on hung socket without hanging or calling with_tty
(
  MANUAL_TITLES=()
  MANUAL_STEPS=()
  MANUAL_VERIFIES=()
  with_tty() { printf 'WITH_TTY_CALLED\n'; return 0; }
  out="$(SSH_AUTH_SOCK="$HUNG_SOCK" SSH_AGENT_PROBE_TIMEOUT=1 SSH_ADD_TIMEOUT=1 \
    add_ssh_key_to_agent "$TEST_SSH_KEY" 2>&1)" && exit 99
  case "$out" in
    *WITH_TTY_CALLED*) exit 98 ;;
    *unresponsive*) ;;
    *) exit 97 ;;
  esac
  # Re-run outside command substitution to verify manual action is recorded
  SSH_AUTH_SOCK="$HUNG_SOCK" SSH_AGENT_PROBE_TIMEOUT=1 SSH_ADD_TIMEOUT=1 \
    add_ssh_key_to_agent "$TEST_SSH_KEY" >/dev/null 2>&1 || true
  [ "${#MANUAL_TITLES[@]}" -ge 1 ] || exit 96
) || { rc=$?; _ssh_test_cleanup; fail "add_ssh_key_to_agent hung-socket handling failed (code $rc)"; }

# 19c. add_ssh_key_to_agent succeeds with responsive stub and times out cleanly if ssh-add hangs mid-add
SSH_ADD_OK_STUB="$SSH_TEST_DIR/ssh-add-ok"
cat > "$SSH_ADD_OK_STUB" <<'SH'
#!/usr/bin/env bash
case "${1-}" in
  -l) exit 1 ;; # alive, no keys yet
  --apple-use-keychain) exit 0 ;;
  *) exit 1 ;;
esac
SH
chmod +x "$SSH_ADD_OK_STUB"

SSH_ADD_HANG_STUB="$SSH_TEST_DIR/ssh-add-hang"
cat > "$SSH_ADD_HANG_STUB" <<'SH'
#!/usr/bin/env bash
case "${1-}" in
  -l) exit 1 ;; # probe succeeds
  --apple-use-keychain) sleep 30 ;;
  *) exit 1 ;;
esac
SH
chmod +x "$SSH_ADD_HANG_STUB"

(
  with_tty() { printf 'WITH_TTY_CALLED\n'; return 0; }
  SSH_AUTH_SOCK="$LIVE_SOCK" SSH_ADD_BIN="$SSH_ADD_OK_STUB" SSH_AGENT_PROBE_TIMEOUT=2 SSH_ADD_TIMEOUT=2 \
    add_ssh_key_to_agent "$TEST_SSH_KEY" >/dev/null 2>&1 || exit 91
  out="$(SSH_AUTH_SOCK="$LIVE_SOCK" SSH_ADD_BIN="$SSH_ADD_HANG_STUB" SSH_AGENT_PROBE_TIMEOUT=2 SSH_ADD_TIMEOUT=1 \
    add_ssh_key_to_agent "$TEST_SSH_KEY" 2>&1)" && exit 92
  case "$out" in
    *WITH_TTY_CALLED*) exit 93 ;;
    *timed\ out*) ;;
    *) exit 94 ;;
  esac
) || { rc=$?; _ssh_test_cleanup; fail "add_ssh_key_to_agent live/timeout stub check failed (code $rc)"; }

# 19d. install.sh uses add_ssh_key_to_agent in Step 5 instead of unguarded ssh-add
grep -q 'add_ssh_key_to_agent "\$KEY"' "$REPO/install.sh" \
  || { _ssh_test_cleanup; fail "install.sh does not call add_ssh_key_to_agent"; }

# 19e. zsh/.zprofile does not hang on a hung SSH_AUTH_SOCK
if command -v zsh >/dev/null 2>&1; then
  zrc=0
  SSH_AUTH_SOCK="$HUNG_SOCK" run_with_timeout 5 zsh -f -c "source \"$REPO/zsh/.zprofile\"" >/dev/null 2>&1 || zrc=$?
  [ "$zrc" -eq 0 ] || { _ssh_test_cleanup; fail "zsh/.zprofile hung or failed on unresponsive SSH_AUTH_SOCK (exit $zrc)"; }
fi

_ssh_test_cleanup
pass "Hung or unreachable ssh-agent never hangs install.sh ssh-add or zsh/.zprofile"

echo "all install tests passed"
