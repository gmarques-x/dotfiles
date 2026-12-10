#!/usr/bin/env bash
# Fixture tests for LAN network-share setup in install.sh:
# - Zero hardcoded lab IPs or legacy SMB share names in tracked repo files
# - Prompts for share IP (via TUI request_prompt), saves to ~/.local/state/dotfiles/network-share-host
# - Reuses saved IP as default on re-run
# - Skippable on empty input / Esc
# - Mounts smb://guest:@<IP>/network-share -> /Volumes/network-share and links ~/network-share
# - Emits manual_action when unreachable on port 445
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

FAILS=0
fail() {
  FAILS=$((FAILS + 1))
  printf 'FAIL: %s\n' "$1" >&2
}
check_eq() {
  if [ "$1" != "$2" ]; then
    fail "$3 (got [$1], expected [$2])"
  fi
}
check_contains() {
  if ! grep -qF "$2" <<<"$1"; then
    fail "$3 (expected [$2])"
  fi
}

# 1. Zero hardcoded lab IPs or legacy SMB share names anywhere in tracked source files
LEGACY_SHARE="seed""vault"
for pattern in '10\.150\.[0-9]+\.[0-9]+' '192\.168\.150\.[0-9]+' "$LEGACY_SHARE"; do
  if grep -rnEi --exclude-dir=__pycache__ "$pattern" "$REPO/install.sh" "$REPO/bin/" "$REPO/macos/" "$REPO/Brewfile" "$REPO/Brewfile.apps" "$REPO/docs/data.js" >/dev/null 2>&1; then
    fail "found forbidden pattern [$pattern] in repo files"
  fi
done

run_network_share_case() {
  local case_dir="$1"
  local reply_json="$2"
  local nc_rc="$3"
  local mount_ok="$4"
  local pre_saved="${5:-}"
  local skip_env="${6:-}"

  local home_dir="$case_dir/home"
  local vol_dir="$case_dir/Volumes/network-share"
  local events_file="$case_dir/events.jsonl"
  local reply_file="$case_dir/reply.jsonl"
  local mount_state="$case_dir/mounted"
  mkdir -p "$home_dir/.local/state/dotfiles" "$case_dir/Volumes"
  [ -n "$pre_saved" ] && printf '%s\n' "$pre_saved" > "$home_dir/.local/state/dotfiles/network-share-host"
  printf '%s\n' "$reply_json" > "$reply_file"

  local nc_stub="$case_dir/nc"
  cat > "$nc_stub" <<EOF
#!/usr/bin/env bash
exit $nc_rc
EOF
  local mount_stub="$case_dir/mount"
  cat > "$mount_stub" <<EOF
#!/usr/bin/env bash
if [ -f "$mount_state" ]; then
  host="\$(cat "$mount_state")"
  printf '//guest@%s/network-share on %s (smbfs, nodev, nosuid, mounted by test)\n' "\$host" "$vol_dir"
fi
EOF
  local osa_stub="$case_dir/osascript"
  cat > "$osa_stub" <<EOF
#!/usr/bin/env bash
if [ "$mount_ok" = "1" ]; then
  mkdir -p "$vol_dir"
  host="\${NETWORK_SHARE_URL#smb://guest:@}"
  host="\${host%%/*}"
  printf '%s\n' "\$host" > "$mount_state"
  exit 0
fi
exit 1
EOF
  local open_stub="$case_dir/open"
  cat > "$open_stub" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$nc_stub" "$mount_stub" "$osa_stub" "$open_stub"

  HOME="$home_dir" \
  XDG_CONFIG_HOME="$home_dir/.config" \
  XDG_STATE_HOME="$home_dir/.local/state" \
  DOTFILES="$REPO" \
  DOTFILES_LIB_ONLY=1 \
  DOTFILES_SKIP="$skip_env" \
  NC_BIN="$nc_stub" \
  MOUNT_BIN="$mount_stub" \
  OSASCRIPT_BIN="$osa_stub" \
  OPEN_BIN="$open_stub" \
  NETWORK_SHARE_MOUNT="$vol_dir" \
  bash -c '
    exec 3>"'"$events_file"'"
    exec 4< "'"$reply_file"'"
    WORKER_FLAG=1
    DOTFILES_EVENT_FD=3
    DOTFILES_REPLY_FD=4
    . "'"$REPO/install.sh"'"
    setup_network_share
  '
}

# 2. Prompted IP saves locally, mounts volume, and links ~/network-share (works on Home and Pro)
C1="$ROOT/case1"
run_network_share_case "$C1" '{"id":"network-share-host","cancelled":false,"values":{"host":"198.51.100.42"}}' 0 1 "" ""
check_eq "$(cat "$C1/home/.local/state/dotfiles/network-share-host" 2>/dev/null || true)" "198.51.100.42" "saved host file records entered IP"
[ -L "$C1/home/network-share" ] || fail "case1: ~/network-share symlink not created"
check_eq "$(readlink "$C1/home/network-share" 2>/dev/null || true)" "$C1/Volumes/network-share" "case1: ~/network-share points to mounted volume"
events1="$(cat "$C1/events.jsonl")"
check_contains "$events1" '"type":"request_prompt"' "case1: emits request_prompt"
check_contains "$events1" '"default":""' "case1: fresh prompt default is empty (no hardcoded IP)"
check_contains "$events1" '"type":"task_done","name":"LAN network-share"' "case1: task_done emitted"

# 3. Re-run uses saved IP as default in request_prompt
C2="$ROOT/case2"
run_network_share_case "$C2" '{"id":"network-share-host","cancelled":false,"values":{"host":"198.51.100.42"}}' 0 1 "198.51.100.42" ""
events2="$(cat "$C2/events.jsonl")"
check_contains "$events2" '"default":"198.51.100.42"' "case2: saved host used as prompt default"

# 4. Cancelled / blank input skips cleanly without saving or linking
C3="$ROOT/case3"
run_network_share_case "$C3" '{"id":"network-share-host","cancelled":true,"values":{}}' 0 1 "" ""
[ ! -e "$C3/home/.local/state/dotfiles/network-share-host" ] || fail "case3: cancelled prompt must not save host"
[ ! -L "$C3/home/network-share" ] || fail "case3: cancelled prompt must not link ~/network-share"
check_contains "$(cat "$C3/events.jsonl")" '"type":"task_skip","name":"LAN network-share"' "case3: emits task_skip"

# 5. Unreachable host saves IP locally and emits manual_action reminder
C4="$ROOT/case4"
run_network_share_case "$C4" '{"id":"network-share-host","cancelled":false,"values":{"host":"198.51.100.99"}}' 1 0 "" ""
check_eq "$(cat "$C4/home/.local/state/dotfiles/network-share-host" 2>/dev/null || true)" "198.51.100.99" "case4: unreachable host still saved locally"
[ ! -L "$C4/home/network-share" ] || fail "case4: unreachable host must not create broken symlink"
events4="$(cat "$C4/events.jsonl")"
check_contains "$events4" '"type":"task_warn","name":"LAN network-share"' "case4: emits task_warn when unreachable"
check_contains "$events4" '"type":"manual_action"' "case4: emits manual_action when unreachable"

# 6. DOTFILES_SKIP="network-share" skips without prompting
C5="$ROOT/case5"
run_network_share_case "$C5" '{}' 0 1 "" "network-share"
events5="$(cat "$C5/events.jsonl")"
check_contains "$events5" '"type":"task_skip","name":"LAN network-share"' "case5: DOTFILES_SKIP skips network-share"
if grep -qF '"request_prompt"' <<<"$events5"; then
  fail "case5: DOTFILES_SKIP should not emit request_prompt"
fi

# ---- 7. Pro Wi-Fi static route (zero-leak, Pro-only, preserves existing routes)
run_pro_route_case() {
  local case_dir="$1"
  local profile="$2"
  local reply_json="$3"
  local existing_routes="$4"
  local cloud_route_line="$5"

  local home_dir="$case_dir/home"
  local cloud_dir="$case_dir/cloud"
  local events_file="$case_dir/events.jsonl"
  local reply_file="$case_dir/reply.jsonl"
  local routes_log="$case_dir/setroutes.log"
  mkdir -p "$home_dir/.local/state/dotfiles" "$cloud_dir/dot-ssh"
  printf '%s\n' "$reply_json" > "$reply_file"
  [ -n "$cloud_route_line" ] && printf '%s\n' "$cloud_route_line" > "$cloud_dir/dot-ssh/wifi-route"

  local ns_stub="$case_dir/networksetup"
  cat > "$ns_stub" <<EOF
#!/usr/bin/env bash
case "\$1" in
  -getadditionalroutes)
    if [ -n "$existing_routes" ]; then
      printf '%s\n' "$existing_routes"
    else
      printf 'There are no additional IPv4 routes on Wi-Fi.\n'
    fi
    exit 0
    ;;
  -setadditionalroutes)
    shift
    printf '%s\n' "\$*" > "$routes_log"
    exit 0
    ;;
esac
exit 1
EOF
  local sudo_stub="$case_dir/sudo"
  cat > "$sudo_stub" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "-n" ] && [ "$2" = "true" ]; then exit 0; fi
[ "$1" = "-A" ] && shift
exec "$@"
EOF
  chmod +x "$ns_stub" "$sudo_stub"

  HOME="$home_dir" \
  XDG_CONFIG_HOME="$home_dir/.config" \
  XDG_STATE_HOME="$home_dir/.local/state" \
  DOTFILES_LIB_ONLY=1 \
  PROFILE="$profile" \
  CLOUD_ROOT="$cloud_dir" \
  NETWORKSETUP_BIN="$ns_stub" \
  SUDO_BIN="$sudo_stub" \
  bash -c '
    exec 3>"'"$events_file"'"
    exec 4< "'"$reply_file"'"
    WORKER_FLAG=1
    DOTFILES_EVENT_FD=3
    DOTFILES_REPLY_FD=4
    . "'"$REPO/install.sh"'"
    PROFILE="'"$profile"'"
    CLOUD_ROOT="'"$cloud_dir"'"
    setup_pro_wifi_route
  '
}

# 7a. Home profile is a complete no-op
R1="$ROOT/route-home"
run_pro_route_case "$R1" "home" '{}' "" "Wi-Fi 198.51.100.0 255.255.255.0 203.0.113.3"
[ ! -e "$R1/setroutes.log" ] || fail "route-home: must not touch networksetup on Home profile"
[ ! -s "$R1/events.jsonl" ] || fail "route-home: must not emit events on Home profile"

# 7b. Pro profile prompted route preserves existing route & saves locally
R2="$ROOT/route-pro-prompt"
run_pro_route_case "$R2" "pro" '{"id":"pro-wifi-route","cancelled":false,"values":{"subnet":"198.51.100.0","mask":"255.255.0.0","gateway":"203.0.113.3"}}' "192.0.2.0 255.255.255.0 203.0.113.1" ""
check_eq "$(cat "$R2/setroutes.log" 2>/dev/null || true)" "Wi-Fi 192.0.2.0 255.255.255.0 203.0.113.1 198.51.100.0 255.255.0.0 203.0.113.3" "route-pro-prompt: appends new route preserving existing"
check_eq "$(cat "$R2/home/.local/state/dotfiles/pro-wifi-route" 2>/dev/null || true)" "Wi-Fi 198.51.100.0 255.255.0.0 203.0.113.3" "route-pro-prompt: saves route locally"

# 7c. Pro profile already-configured route skips sudo
R3="$ROOT/route-pro-idempotent"
run_pro_route_case "$R3" "pro" '{}' "198.51.100.0 255.255.0.0 203.0.113.3" "Wi-Fi 198.51.100.0 255.255.0.0 203.0.113.3"
[ ! -e "$R3/setroutes.log" ] || fail "route-pro-idempotent: already configured route must not re-run setadditionalroutes"
check_contains "$(cat "$R3/events.jsonl")" "already configured" "route-pro-idempotent: reports already configured"

# 7d. Pro profile cloud dot-ssh/wifi-route applies automatically without prompting
R4="$ROOT/route-pro-cloud"
run_pro_route_case "$R4" "pro" '{}' "" "Wi-Fi 198.51.100.0 255.255.0.0 203.0.113.3"
check_eq "$(cat "$R4/setroutes.log" 2>/dev/null || true)" "Wi-Fi 198.51.100.0 255.255.0.0 203.0.113.3" "route-pro-cloud: auto-applies cloud route without prompt"
if grep -qF '"request_prompt"' "$R4/events.jsonl"; then
  fail "route-pro-cloud: must not prompt when cloud wifi-route file exists"
fi

# ---- 8. Home Lab CLI launchers (home-lab-cli & home-lab-web) in dotfiles/install.sh
HL1="$ROOT/home-lab-local"
mkdir -p "$HL1/home/.local/bin" "$HL1/home/Developer/home-lab/cli"
cat > "$HL1/home/Developer/home-lab/cli/install.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p "$HOME/.local/bin"
for cmd in home-lab-cli home-lab-web; do
  printf '#!/bin/sh\necho %s\n' "$cmd" > "$HOME/Developer/home-lab/cli/$cmd"
  chmod +x "$HOME/Developer/home-lab/cli/$cmd"
  ln -sfn "$HOME/Developer/home-lab/cli/$cmd" "$HOME/.local/bin/$cmd"
done
EOF
chmod +x "$HL1/home/Developer/home-lab/cli/install.sh"
HOME="$HL1/home" DOTFILES_LIB_ONLY=1 bash -c '
  . "'"$REPO/install.sh"'"
  setup_home_lab_cli 0
' >/dev/null
[ -x "$HL1/home/.local/bin/home-lab-cli" ] || fail "home-lab-local: home-lab-cli not installed"
[ -x "$HL1/home/.local/bin/home-lab-web" ] || fail "home-lab-local: home-lab-web not installed"

# 8b. Clone from local bare repo when allow_clone=1
HL2="$ROOT/home-lab-clone"
mkdir -p "$HL2/home/.local/bin" "$HL2/seed/cli"
git init --bare "$HL2/remote.git" >/dev/null 2>&1
git clone "$HL2/remote.git" "$HL2/work" >/dev/null 2>&1
mkdir -p "$HL2/work/cli"
cp "$HL1/home/Developer/home-lab/cli/install.sh" "$HL2/work/cli/install.sh"
git -C "$HL2/work" config user.name "Test"
git -C "$HL2/work" config user.email "test@example.com"
git -C "$HL2/work" config commit.gpgsign false
git -C "$HL2/work" add -A
git -C "$HL2/work" commit -m "init" >/dev/null 2>&1
git -C "$HL2/work" push -u origin HEAD >/dev/null 2>&1
HOME="$HL2/home" HOME_LAB_REPO="$HL2/home/Developer/home-lab" HOME_LAB_REPO_URL="$HL2/remote.git" DOTFILES_LIB_ONLY=1 bash -c '
  . "'"$REPO/install.sh"'"
  setup_home_lab_cli 1
' >/dev/null
[ -x "$HL2/home/.local/bin/home-lab-cli" ] || fail "home-lab-clone: home-lab-cli not installed after clone"
[ -x "$HL2/home/.local/bin/home-lab-web" ] || fail "home-lab-clone: home-lab-web not installed after clone"

# ---- 9. Pulse browser start page in dotfiles/install.sh
PL1="$ROOT/pulse-local"
mkdir -p "$PL1/home/Developer/pulse"
cat > "$PL1/home/Developer/pulse/install.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$HOME/pulse-install-calls.log"
EOF
chmod +x "$PL1/home/Developer/pulse/install.sh"
HOME="$PL1/home" DOTFILES_LIB_ONLY=1 bash -c '
  . "'"$REPO/install.sh"'"
  setup_pulse 0
  setup_pulse 1
' >/dev/null
[ -f "$PL1/home/pulse-install-calls.log" ] || fail "pulse-local: install.sh not invoked"
[ "$(wc -l < "$PL1/home/pulse-install-calls.log" | tr -d " ")" = "1" ] || fail "pulse-local: expected exactly 1 call (idempotent guard)"
grep -qF -- "--non-interactive --plain" "$PL1/home/pulse-install-calls.log" || fail "pulse-local: missing --non-interactive --plain flags"

# 9b. Clone Pulse from local bare repo when allow_clone=1
PL2="$ROOT/pulse-clone"
mkdir -p "$PL2/home"
git init --bare "$PL2/remote.git" >/dev/null 2>&1
git clone "$PL2/remote.git" "$PL2/work" >/dev/null 2>&1
cp "$PL1/home/Developer/pulse/install.sh" "$PL2/work/install.sh"
git -C "$PL2/work" config user.name "Test"
git -C "$PL2/work" config user.email "test@example.com"
git -C "$PL2/work" config commit.gpgsign false
git -C "$PL2/work" add -A
git -C "$PL2/work" commit -m "init" >/dev/null 2>&1
git -C "$PL2/work" push -u origin HEAD >/dev/null 2>&1
HOME="$PL2/home" PULSE_REPO="$PL2/home/Developer/pulse" PULSE_REPO_URL="$PL2/remote.git" DOTFILES_LIB_ONLY=1 bash -c '
  . "'"$REPO/install.sh"'"
  setup_pulse 1
' >/dev/null
[ -f "$PL2/home/pulse-install-calls.log" ] || fail "pulse-clone: install.sh not invoked after clone"

if [ "$FAILS" -eq 0 ]; then
  echo "all network-share tests passed"
else
  echo "$FAILS failure(s)" >&2
  exit 1
fi
