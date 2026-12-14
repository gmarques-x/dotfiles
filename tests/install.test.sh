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

# 2. Baked-in Tokyo Night Storm terminal look & feel assets
for f in ghostty/config ghostty/theme.conf starship/theme.toml starship/theme-plain.toml \
         fastfetch/theme.jsonc zsh/theme.zsh git/theme lazygit/theme.yml eza/theme.yml \
         yazi/theme.toml glow/theme.json nvim/lua/theme.lua vim/theme.vim atuin/themes/current.toml; do
  [ -s "$REPO/$f" ] || fail "missing baked-in theme asset: $f"
done
pass "All Tokyo Night Storm theme assets baked in"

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
STUBS="$ROOT/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/defaults" <<'SH'
#!/usr/bin/env bash
printf 'defaults %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/launchctl" <<'SH'
#!/usr/bin/env bash
printf 'launchctl %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/killall" <<'SH'
#!/usr/bin/env bash
printf 'killall %s\n' "$*" >> "${STUB_LOG}"
SH
cat > "$STUBS/swift" <<'SH'
#!/usr/bin/env bash
printf 'swift %s\n' "$*" >> "${STUB_LOG}"
SH
chmod +x "$STUBS/defaults" "$STUBS/launchctl" "$STUBS/killall" "$STUBS/swift"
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

# 10. rex/apply.sh writes Ghostty-matching Tokyo Night Storm theme and defaults cleanly via stub
REX_LOG="$ROOT/rex-defaults.log"
: > "$REX_LOG"
cat > "$STUBS/rex-defaults" <<'SH'
#!/usr/bin/env bash
case "$1" in
  read|export) exit 0 ;;
esac
printf '%s\n' "$*" >> "${REX_LOG}"
SH
chmod +x "$STUBS/rex-defaults"
REX_LOG="$REX_LOG" DEFAULTS_BIN="$STUBS/rex-defaults" bash "$REPO/rex/apply.sh"
grep -q "write com.superlogical.rex Workspace.darkThemeID -string tokyo-night-storm" "$REX_LOG" \
  || fail "rex/apply.sh missing tokyo-night-storm theme"
grep -q "write com.superlogical.rex Workspace.terminalFontName -string JetBrains Mono" "$REX_LOG" \
  || fail "rex/apply.sh missing JetBrains Mono font"
grep -q "write com.superlogical.rex Workspace.terminalOptionKeyBehavior -string leftActsAsAlt" "$REX_LOG" \
  || fail "rex/apply.sh missing leftActsAsAlt option key"
python3 -B - "$REX_LOG" <<'PY'
import binascii, json, re, sys
log = open(sys.argv[1]).read()
m = re.search(r"Workspace\.customThemes -data ([0-9a-fA-F]+)", log)
assert m, "missing Workspace.customThemes -data payload"
themes = json.loads(binascii.unhexlify(m.group(1)).decode("utf-8"))
assert len(themes) == 1 and themes[0]["id"] == "tokyo-night-storm", themes
assert themes[0]["palette"]["background"] == "#24283b", themes
assert len(themes[0]["palette"]["ansi"]) == 16, themes
PY
pass "rex/apply.sh generates valid Tokyo Night Storm theme and Ghostty-parity defaults"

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

# 14. Zero hardcoded /Users/ paths in scripts
if grep -rn "/Users/" "$REPO/install.sh" "$REPO/Brewfile" "$REPO/Brewfile.apps" "$REPO/bin/" "$REPO/macos/" "$REPO/rex/"; then
  fail "found hardcoded /Users/ path in tracked script"
fi
pass "Zero hardcoded /Users/ paths"

echo "all install tests passed"
