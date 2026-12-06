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
    printf 'FAIL: %s (expected [%s])\n' "$3" "$2" >&2
  fi
}

check_not_contains() {
  if grep -qF "$2" <<<"$1"; then
    FAILS=$((FAILS + 1))
    printf 'FAIL: %s (did not expect [%s])\n' "$3" "$2" >&2
  fi
}

HOME_DIR="$ROOT/home"
STATE_DIR="$HOME_DIR/.local/state/dotfiles"
CFG_DIR="$HOME_DIR/.config"
APPS_DIR="$ROOT/Apps"
CLOUD_DIR="$HOME_DIR/My Drive"
mkdir -p "$HOME_DIR/.local/bin" "$CFG_DIR/git" "$CFG_DIR/dotfiles/theme.d" "$CFG_DIR/dotfiles/doctor.d" \
         "$STATE_DIR" "$APPS_DIR" "$CLOUD_DIR/dot-ssh" "$ROOT/Volumes/network-share"
chmod 700 "$CLOUD_DIR/dot-ssh"
printf 'FAKEKEY\n' > "$CLOUD_DIR/dot-ssh/id_ed25519"
chmod 600 "$CLOUD_DIR/dot-ssh/id_ed25519"
mkdir -p "$APPS_DIR/Thor.app" "$APPS_DIR/BetterCmdTab.app" "$APPS_DIR/Rectangle.app" "$APPS_DIR/Hyperkey.app"

cat > "$CFG_DIR/dotfiles/profile" <<EOF
PROFILE="home"
CLOUD_PROVIDER="gdrive"
CLOUD_ROOT="$CLOUD_DIR"
EOF

ln -s "$CLOUD_DIR/dot-ssh" "$HOME_DIR/.ssh"
ln -s "$ROOT/Volumes/network-share" "$HOME_DIR/network-share"
ln -s "$REPO/zsh/.zshenv" "$HOME_DIR/.zshenv"
for tool in zsh ghostty starship nvim yazi bat eza atuin lazygit; do
  ln -s "$REPO/$tool" "$CFG_DIR/$tool"
done
ln -s "$REPO/git/config" "$CFG_DIR/git/config"
ln -s "$REPO/git/ignore" "$CFG_DIR/git/ignore"
git config -f "$CFG_DIR/git/local" user.name "Test User"
git config -f "$CFG_DIR/git/local" user.email "test@example.com"
printf 'test@example.com ssh-ed25519 AAAA\n' > "$CFG_DIR/git/allowed_signers"

ln -s "$REPO/bin/theme" "$HOME_DIR/.local/bin/theme"
ln -s "$REPO/bin/dots-sync" "$HOME_DIR/.local/bin/dots-sync"
ln -s "$REPO/bin/dots-doctor" "$HOME_DIR/.local/bin/dots-doctor"
ln -s "$REPO/bin/agy-statusline.py" "$HOME_DIR/.local/bin/agy-statusline"
printf 'everforest-dark\n' > "$STATE_DIR/theme"

# Sample doctor.d hook
cat > "$CFG_DIR/dotfiles/doctor.d/sample-ok" <<'EOF'
#!/usr/bin/env bash
printf 'sample extension healthy (%s)\n' "$PROFILE"
exit 0
EOF
chmod +x "$CFG_DIR/dotfiles/doctor.d/sample-ok"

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
SSH_STUB="$ROOT/ssh-stub"
cat > "$SSH_STUB" <<'EOF'
#!/usr/bin/env bash
if [ "${SSH_STUB_FAIL:-0}" = "1" ]; then
  echo "Permission denied (publickey)." >&2
  exit 255
fi
echo "Hi personal-user! You've successfully authenticated, but GitHub does not provide shell access." >&2
exit 1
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
chmod +x "$BREW_STUB" "$GH_STUB" "$OSA_STUB" "$DEF_STUB" "$SSH_ADD_STUB" "$SSH_STUB" "$LAUNCHCTL_STUB" "$FW_STUB"

# 1. Healthy Home setup (exits 0)
rc=0
out="$(HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state" \
  SYSTEM_APPS_DIR="$APPS_DIR" BREW_BIN="$BREW_STUB" GH_BIN="$GH_STUB" SSH_BIN="$SSH_STUB" \
  OSASCRIPT_BIN="$OSA_STUB" DEFAULTS_BIN="$DEF_STUB" LAUNCHCTL_BIN="$LAUNCHCTL_STUB" \
  FIREWALL_BIN="$FW_STUB" PATH="$ROOT:$PATH" \
  bash "$REPO/bin/dots-doctor")" || rc=$?
[ "$rc" -eq 0 ] || { FAILS=$((FAILS + 1)); printf 'FAIL: healthy home dots-doctor exited %d\n%s\n' "$rc" "$out" >&2; }
check_contains "$out" "profile: home (gdrive)" "healthy: home profile"
check_contains "$out" "~/.ssh -> ~/My Drive/dot-ssh" "healthy: ~/.ssh linked to cloud"
check_contains "$out" "~/.ssh permissions (700)" "healthy: ~/.ssh 700"
check_contains "$out" "SSH private key permissions (600)" "healthy: SSH key 600"
check_contains "$out" "~/network-share ->" "healthy: network-share mounted"
check_contains "$out" "~/.config/git/local: Test User <test@example.com>" "healthy: XDG git/local"
check_contains "$out" "Extension Checks (doctor.d)" "healthy: runs doctor.d section"
check_contains "$out" "sample extension healthy (home)" "healthy: doctor.d hook output"
check_not_contains "$out" "Second Brain" "healthy: no legacy Second Brain check"
LEGACY_SMB="Seed""vault"
check_not_contains "$out" "$LEGACY_SMB" "healthy: no legacy SMB share check"

# 2. Pro setup checks includeIf isolation & github-personal SSH check
PRO_ROOT="$HOME_DIR/Library/CloudStorage/OneDrive-Work"
mkdir -p "$PRO_ROOT/dot-ssh/config.d" "$HOME_DIR/Developer/dotfiles"
chmod 700 "$PRO_ROOT/dot-ssh"
printf 'Host github-personal\n    HostName github.com\n' > "$PRO_ROOT/dot-ssh/config.d/github-personal.conf"
rm -f "$HOME_DIR/.ssh"
ln -s "$PRO_ROOT/dot-ssh" "$HOME_DIR/.ssh"
cat > "$CFG_DIR/dotfiles/profile" <<EOF
PROFILE="pro"
CLOUD_PROVIDER="onedrive"
CLOUD_ROOT="$PRO_ROOT"
EOF
cat > "$CFG_DIR/git/local" <<EOF
[user]
    name = Work User
    email = work@company.example
[includeIf "gitdir:$REPO/"]
    path = $CFG_DIR/git/personal
[includeIf "gitdir:~/Developer/dotfiles/"]
    path = $CFG_DIR/git/personal
[includeIf "gitdir:~/Developer/agent-skills/"]
    path = $CFG_DIR/git/personal
[includeIf "gitdir:~/Developer/lab-vpn/"]
    path = $CFG_DIR/git/personal
EOF
cat > "$CFG_DIR/git/personal" <<'EOF'
[user]
    name = Personal User
    email = personal@home.example
EOF

rc_pro=0
out_pro="$(HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state" \
  SYSTEM_APPS_DIR="$APPS_DIR" BREW_BIN="$BREW_STUB" GH_BIN="$GH_STUB" SSH_BIN="$SSH_STUB" \
  OSASCRIPT_BIN="$OSA_STUB" DEFAULTS_BIN="$DEF_STUB" LAUNCHCTL_BIN="$LAUNCHCTL_STUB" \
  FIREWALL_BIN="$FW_STUB" PATH="$ROOT:$PATH" \
  bash "$REPO/bin/dots-doctor")" || rc_pro=$?
[ "$rc_pro" -eq 0 ] || { FAILS=$((FAILS + 1)); printf 'FAIL: healthy pro dots-doctor exited %d\n%s\n' "$rc_pro" "$out_pro" >&2; }
check_contains "$out_pro" "profile: pro (onedrive)" "pro: profile detected"
check_contains "$out_pro" "Pro includeIf isolation active for dotfiles (personal@home.example != work@company.example)" "pro: includeIf isolation"
check_contains "$out_pro" "Pro includeIf excludes second-brain" "pro: excludes second-brain"
check_contains "$out_pro" "ssh -T git@github-personal authenticated" "pro: github-personal ssh verified"

# 3. Missing symlink + failing doctor.d hook + TCC blocked + bad SSH key perms should report warnings
rm -f "$HOME_DIR/.local/bin/dots-doctor"
printf 'FAKEKEY\n' > "$PRO_ROOT/dot-ssh/id_ed25519_personal"
chmod 644 "$PRO_ROOT/dot-ssh/id_ed25519_personal"
cat > "$CFG_DIR/dotfiles/doctor.d/sample-fail" <<'EOF'
#!/usr/bin/env bash
printf 'broken plugin check\n'
exit 1
EOF
chmod +x "$CFG_DIR/dotfiles/doctor.d/sample-fail"
cat > "$DEF_STUB" <<'EOF'
#!/usr/bin/env bash
[ "$2" = "com.apple.universalaccess" ] && exit 1
printf '0\n'
EOF
out_warn="$(HOME="$HOME_DIR" XDG_CONFIG_HOME="$CFG_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state" \
  SYSTEM_APPS_DIR="$APPS_DIR" BREW_BIN="$BREW_STUB" GH_BIN="$GH_STUB" SSH_BIN="$SSH_STUB" SSH_STUB_FAIL=1 \
  OSASCRIPT_BIN="$OSA_STUB" DEFAULTS_BIN="$DEF_STUB" LAUNCHCTL_BIN="$LAUNCHCTL_STUB" \
  LAUNCHCTL_STUB_EMPTY=1 FIREWALL_BIN="$FW_STUB" FW_STUB_OFF=1 PATH="$ROOT:$PATH" \
  bash "$REPO/bin/dots-doctor" || true)"
check_contains "$out_warn" "dots-doctor missing" "warn: missing dots-doctor symlink"
check_contains "$out_warn" "SSH private keys need chmod 600" "warn: loose ssh key perms"
check_contains "$out_warn" "ssh -T git@github-personal not verified" "warn: github-personal ssh failed"
check_contains "$out_warn" "sample-fail (exit 1)" "warn: failing doctor.d hook"
check_contains "$out_warn" "macOS Permissions Checklist" "warn: prints TCC checklist"
check_contains "$out_warn" "Apple background agents partially enabled" "warn: Apple background agents"
check_contains "$out_warn" "Application Firewall disabled" "warn: Application Firewall"

if [ "$FAILS" -eq 0 ]; then echo "all dots-doctor tests passed"; else echo "$FAILS failure(s)"; exit 1; fi
