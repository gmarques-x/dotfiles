#!/usr/bin/env bash
# Fixture tests for bin/dots-doctor in a temporary HOME with stubbed commands.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

FAILS=0
check_contains() {
  if grep -qF "$2" <<<"$1"; then :; else
    FAILS=$((FAILS + 1))
    printf 'FAIL: %s (expected [%s])\n' "$3" "$2"
  fi
}

HOME_DIR="$ROOT/home"
STATE_DIR="$HOME_DIR/.local/state/dotfiles"
CFG_DIR="$HOME_DIR/.config"
APPS_DIR="$ROOT/Apps"
mkdir -p "$HOME_DIR/.local/bin" "$CFG_DIR" "$STATE_DIR" "$APPS_DIR" \
         "$HOME_DIR/Developer/second-brain/.git" "$HOME_DIR/.gemini/config/rules" \
         "$HOME_DIR/.gemini/config/agents" "$HOME_DIR/.gemini/config/skills" \
         "$HOME_DIR/OneDrive/dot-ssh"
touch "$HOME_DIR/.gemini/config/hooks.json" "$HOME_DIR/.gemini/config/mcp_config.json"
mkdir -p "$APPS_DIR/Thor.app" "$APPS_DIR/BetterCmdTab.app" "$APPS_DIR/Rectangle.app" "$APPS_DIR/Hyperkey.app"

ln -s "$HOME_DIR/OneDrive/dot-ssh" "$HOME_DIR/.ssh"
ln -s "$REPO/zsh/.zshenv" "$HOME_DIR/.zshenv"
for tool in zsh ghostty starship git nvim yazi bat eza atuin lazygit; do
  ln -s "$REPO/$tool" "$CFG_DIR/$tool"
done
ln -s "$REPO/bin/theme" "$HOME_DIR/.local/bin/theme"
ln -s "$REPO/bin/dots-sync" "$HOME_DIR/.local/bin/dots-sync"
ln -s "$REPO/bin/dots-doctor" "$HOME_DIR/.local/bin/dots-doctor"
ln -s "$REPO/bin/second-brain-backup" "$HOME_DIR/.local/bin/second-brain-backup"
ln -s "$REPO/bin/second-brain-sync.py" "$HOME_DIR/.local/bin/second-brain-sync"
ln -s "$REPO/bin/agy-statusline.py" "$HOME_DIR/.local/bin/agy-statusline"
printf 'everforest-dark\n' > "$STATE_DIR/theme"
printf '2026-12-02T09:00:00Z\n' > "$STATE_DIR/second-brain-last-backup"

BREW_STUB="$ROOT/brew-stub"
cat > "$BREW_STUB" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
GH_STUB="$ROOT/gh-stub"
cat > "$GH_STUB" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
OSA_STUB="$ROOT/osa-stub"
cat > "$OSA_STUB" <<'EOF'
#!/usr/bin/env bash
printf 'Thor, BetterCmdTab, Rectangle, Hyperkey\n'
EOF
DEF_STUB="$ROOT/defaults-stub"
cat > "$DEF_STUB" <<'EOF'
#!/usr/bin/env bash
if [ "$2" = "com.apple.assistant.support" ]; then
  printf '0\n'
fi
exit 0
EOF
SSH_ADD_STUB="$ROOT/ssh-add"
cat > "$SSH_ADD_STUB" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
LAUNCHCTL_STUB="$ROOT/launchctl-stub"
cat > "$LAUNCHCTL_STUB" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "print-disabled" ]; then
  if [ "${LAUNCHCTL_STUB_EMPTY:-0}" = "1" ]; then
    printf 'disabled services = {\n}\n'
  else
    cat <<'OUT'
disabled services = {
	"com.apple.campo" => disabled
	"com.apple.siriknowledged" => disabled
	"com.apple.siriactionsd" => disabled
	"com.apple.siriinferenced" => disabled
	"com.apple.sirittsd" => disabled
	"com.apple.SiriTTSTrainingAgent" => disabled
	"com.apple.assistantd" => disabled
	"com.apple.assistant_cdmd" => disabled
	"com.apple.newsd" => disabled
	"com.apple.tipsd" => disabled
	"com.apple.gamed" => disabled
	"com.apple.suggestd" => disabled
	"com.apple.parsecd" => disabled
	"com.apple.knowledge-agent" => disabled
	"com.apple.ap.adprivacyd" => disabled
	"com.apple.ap.promotedcontentd" => disabled
}
OUT
  fi
  exit 0
fi
exit 0
EOF
FW_STUB="$ROOT/fw-stub"
cat > "$FW_STUB" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --getglobalstate)
    if [ "${FW_STUB_OFF:-0}" = "1" ]; then
      printf 'Firewall is disabled. (State = 0)\n'
    else
      printf 'Firewall is enabled. (State = 1)\n'
    fi ;;
  --getstealthmode)
    if [ "${FW_STUB_OFF:-0}" = "1" ]; then
      printf 'Firewall stealth mode is off\n'
    else
      printf 'Firewall stealth mode is on\n'
    fi ;;
esac
exit 0
EOF
chmod +x "$BREW_STUB" "$GH_STUB" "$OSA_STUB" "$DEF_STUB" "$SSH_ADD_STUB" "$LAUNCHCTL_STUB" "$FW_STUB"

# Note: if git/local or git/allowed_signers are missing in CI checkout, create temp check or allow them.
out="$(HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state" \
  SYSTEM_APPS_DIR="$APPS_DIR" BREW_BIN="$BREW_STUB" GH_BIN="$GH_STUB" \
  OSASCRIPT_BIN="$OSA_STUB" DEFAULTS_BIN="$DEF_STUB" LAUNCHCTL_BIN="$LAUNCHCTL_STUB" \
  FIREWALL_BIN="$FW_STUB" PATH="$ROOT:$PATH" \
  bash "$REPO/bin/dots-doctor")"
check_contains "$out" "~/.gemini/config/agents" "healthy: Antigravity agents"
check_contains "$out" "Thor starts at login" "healthy: Thor login item"
check_contains "$out" "Hyperkey starts at login" "healthy: Hyperkey login item"
check_contains "$out" "Accessibility settings applied" "healthy: Accessibility"
check_contains "$out" "Apple background agents disabled" "healthy: Apple background agents"
check_contains "$out" "Application Firewall enabled (stealth mode on)" "healthy: Application Firewall"

# Missing symlink + TCC blocked should report warnings and the Permissions Checklist.
rm -f "$HOME_DIR/.local/bin/dots-doctor"
printf 'tcc-blocked\n' > "$STATE_DIR/second-brain-last-error"
cat > "$DEF_STUB" <<'EOF'
#!/usr/bin/env bash
[ "$2" = "com.apple.universalaccess" ] && exit 1
printf '0\n'
EOF
out_warn="$(HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state" \
  SYSTEM_APPS_DIR="$APPS_DIR" BREW_BIN="$BREW_STUB" GH_BIN="$GH_STUB" \
  OSASCRIPT_BIN="$OSA_STUB" DEFAULTS_BIN="$DEF_STUB" LAUNCHCTL_BIN="$LAUNCHCTL_STUB" \
  LAUNCHCTL_STUB_EMPTY=1 FIREWALL_BIN="$FW_STUB" FW_STUB_OFF=1 PATH="$ROOT:$PATH" \
  bash "$REPO/bin/dots-doctor" || true)"
check_contains "$out_warn" "dots-doctor missing" "warn: missing dots-doctor symlink"
check_contains "$out_warn" "macOS Permissions Checklist" "warn: prints TCC checklist"
check_contains "$out_warn" "enable /bin/bash" "warn: mentions /bin/bash FDA"
check_contains "$out_warn" "Apple background agents partially enabled" "warn: Apple background agents"
check_contains "$out_warn" "Application Firewall disabled" "warn: Application Firewall"

if [ "$FAILS" -eq 0 ]; then echo "all dots-doctor tests passed"; else echo "$FAILS failure(s)"; exit 1; fi
