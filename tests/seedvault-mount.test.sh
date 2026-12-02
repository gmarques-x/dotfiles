#!/usr/bin/env bash
# Fixture tests for Seedvault SMB share mapping in install.sh.
# Extracts seedvault_mounted_path, seedvault_keychain_password,
# seedvault_mount_with_password, and map_seedvault_share from install.sh and
# tests all branches with mocked mount/nc/security/osascript/open/sleep commands.
# Run: bash tests/seedvault-mount.test.sh
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

FAILS=0
check() {
  if [ "$1" = "$2" ]; then
    :
  else
    FAILS=$((FAILS + 1))
    printf 'FAIL: %s (got [%s], want [%s])\n' "$3" "$1" "$2"
  fi
}

# Verify install.sh defaults SEEDVAULT_USER to the current macOS account, not hardcoded gmarques.
if grep -q 'SEEDVAULT_USER="${SEEDVAULT_USER:-\${USER:-\$(id -un)}}"' "$REPO/install.sh"; then
  :
else
  FAILS=$((FAILS + 1))
  printf 'FAIL: install.sh should default SEEDVAULT_USER to current user\n'
fi

# Extract the exact functions from install.sh so tests always verify the real code.
FUNC_FILE="$ROOT/funcs.sh"
awk '
  /^seedvault_mounted_path\(\)/ { cap=1 }
  cap { print }
  cap && /^}$/ && prev_done { cap=0 }
  /^map_seedvault_share\(\)/ { prev_done=1 }
' "$REPO/install.sh" > "$FUNC_FILE"

run_case() {
  local name="$1" env_setup="$2" mount_out="$3" nc_rc="$4" kc_mode="$5" open_rc="$6" mount_after_open="$7" osascript_rc="${8:-0}" use_pty="${9:-0}"
  local fakebin="$ROOT/bin-$name"
  local state="$ROOT/state-$name"
  mkdir -p "$fakebin" "$state"
  printf '%s' "$mount_out" > "$state/mount_out"
  printf '%s' "$mount_after_open" > "$state/mount_after_open"
  : > "$state/open_calls"
  : > "$state/security_calls"
  : > "$state/osascript_calls"
  : > "$state/osascript_env"
  : > "$state/emitted"
  : > "$state/ask_calls"
  : > "$state/timeout_calls"

  cat > "$fakebin/mount" <<EOF
#!/usr/bin/env bash
cat "$state/mount_out"
EOF
  cat > "$fakebin/nc" <<EOF
#!/usr/bin/env bash
exit $nc_rc
EOF
  cat > "$fakebin/security" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$state/security_calls"
case "$kc_mode" in
  internet_smb)
    if [ "\$1" = "find-internet-password" ]; then
      for arg in "\$@"; do [ "\$arg" = "-w" ] && printf 's3cr3t-smb-pw\n'; done
      exit 0
    fi
    exit 44
    ;;
  generic_only)
    if [ "\$1" = "find-generic-password" ]; then
      for arg in "\$@"; do [ "\$arg" = "-w" ] && printf 's3cr3t-gen-pw\n'; done
      exit 0
    fi
    exit 44
    ;;
  denied)
    exit 128
    ;;
  *)
    exit 44
    ;;
esac
EOF
  cat > "$fakebin/osascript" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$state/osascript_calls"
printf 'URL=%s USER=%s PASS=%s\n' "\${SEEDVAULT_MOUNT_URL:-}" "\${SEEDVAULT_MOUNT_USER:-}" "\${SEEDVAULT_MOUNT_PASS:-}" >> "$state/osascript_env"
if [ "$osascript_rc" -eq 0 ] && [ -s "$state/mount_after_open" ]; then
  cp "$state/mount_after_open" "$state/mount_out"
fi
exit $osascript_rc
EOF
  cat > "$fakebin/open" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$state/open_calls"
if [ -s "$state/mount_after_open" ]; then
  cp "$state/mount_after_open" "$state/mount_out"
fi
exit $open_rc
EOF
  cat > "$fakebin/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$fakebin"/*

  cat > "$state/run.sh" <<EOF
#!/usr/bin/env bash
set -u
STATE="$state/dotstate"
EMIT_FILE="$state/emitted"
ASK_FILE="$state/ask_calls"
TIMEOUT_FILE="$state/timeout_calls"
SEEDVAULT_HOST=10.150.10.12
SEEDVAULT_SHARE=Seedvault
SEEDVAULT_USER=alice
SEEDVAULT_KEYCHAIN_ENTRY=''
TUI_MODE=0
SKIP=' '
EOF
  cat >> "$state/run.sh" <<'EOF'
skip() { case "$SKIP" in *" $1 "*) return 0 ;; esac; return 1; }
info() { printf 'INFO:%s\n' "$1"; }
json_esc() { printf '%s' "$1"; }
emit() { printf '%s\n' "$1" >> "$EMIT_FILE"; }
json_field() { python3 -B -c 'import json,sys; d=json.loads(sys.stdin.read()); exec(sys.argv[1])' "$2" <<<"$1"; }
tui_reply() {
  if [ -n "${MOCK_TUI_REPLY:-}" ]; then
    printf '%s' "$MOCK_TUI_REPLY"
  else
    printf '%s' '{"cancelled":true,"values":{}}'
  fi
}
ask() { printf '%s\n' "$1" >> "$ASK_FILE"; printf '%s' "${MOCK_ASK_REPLY:-}"; }
tui_task_start() { printf 'START:%s\n' "$1"; }
tui_task_done()  { printf 'DONE:%s:%s\n' "$1" "${2:-}"; }
tui_task_warn()  { printf 'WARN:%s:%s\n' "$1" "${2:-}"; }
tui_task_skip()  { printf 'SKIP:%s\n' "$1"; }
EOF
  printf '%s\n' "$env_setup" >> "$state/run.sh"
  printf 'source "%s"\nmap_seedvault_share\n' "$FUNC_FILE" >> "$state/run.sh"

  if [ "$use_pty" = 1 ]; then
    PATH="$fakebin:$PATH" python3 -B -c '
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", "-c", "exec bash \"$1\" > \"$2\" 2>&1", "_", sys.argv[1], sys.argv[2]])
while True:
    try:
        if not os.read(fd, 4096):
            break
    except OSError:
        break
os.close(fd)
os.waitpid(pid, 0)
' "$state/run.sh" "$state/output"
  else
    PATH="$fakebin:$PATH" bash "$state/run.sh" > "$state/output" 2>&1
  fi

  LAST_OUT="$(cat "$state/output")"
  LAST_OPEN="$(cat "$state/open_calls")"
  LAST_SEC="$(cat "$state/security_calls")"
  LAST_OSA="$(cat "$state/osascript_calls")"
  LAST_OSA_ENV="$(cat "$state/osascript_env")"
  LAST_EMIT="$(cat "$state/emitted")"
  LAST_ASK="$(cat "$state/ask_calls")"
  LAST_TIMEOUT="$(cat "$state/timeout_calls")"
  LAST_STATE="$state/dotstate"
}

# 1. Skipped via DOTFILES_SKIP=seedvault
run_case skip "SKIP=' seedvault '" "" 0 internet_smb 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "skip: emits task_skip"
check "$LAST_OPEN" "" "skip: never calls open"

# 2. Already mounted (with user@host)
run_case mounted_user "" "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs, nodev, nosuid)" 1 missing 1 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "already mounted (user@host): detects mount"
check "$LAST_OPEN" "" "already mounted (user@host): does not call open"

# 3. Already mounted (without user@)
run_case mounted_nouser "" "//10.150.10.12/Seedvault on /Volumes/Seedvault-1 (smbfs, nodev)" 1 missing 1 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault-1$')" 1 "already mounted (host only): detects mount"

# 4. Unreachable, interactive
run_case unreach_int "" "" 1 missing 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^WARN:Seedvault SMB share:unreachable (connect Lab VPN, then run: open smb://alice@10.150.10.12/Seedvault)$')" 1 "unreachable interactive: warns with current user URL"
check "$LAST_OPEN" "" "unreachable interactive: does not call open"

# 5. Unreachable, non-interactive (dots-sync)
run_case unreach_ni "DOTFILES_NONINTERACTIVE=1" "" 1 missing 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "unreachable noninteractive: skips quietly"

# 6. Reachable, non-interactive, no Keychain entry
run_case ni_nokc "DOTFILES_NONINTERACTIVE=1" "" 0 missing 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "noninteractive without keychain: skips without prompting"
check "$LAST_OPEN" "" "noninteractive without keychain: never calls open"

# 7. Reachable, non-interactive, with saved Keychain entry -> mounts in background (-g)
run_case ni_kc "DOTFILES_NONINTERACTIVE=1; mkdir -p \"\$STATE\"; printf 'custom-entry\n' > \"\$STATE/seedvault-keychain\"" "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "noninteractive with keychain: mounts silently"
check "$LAST_OPEN" "-g smb://alice@10.150.10.12/Seedvault" "noninteractive with keychain: uses open -g"
check "$(printf '%s\n' "$LAST_SEC" | grep -c -- '-s custom-entry -a alice -r smb ')" 1 "noninteractive with saved entry: checks saved entry name"

# 8. Interactive TUI prompt -> Keychain internet-password -> osascript auto-mount (no password in argv)
run_case tui_kc_mount "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":false,\"values\":{\"entry\":\"10.150.10.12\"}}'" "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 0
check "$(printf '%s\n' "$LAST_EMIT" | grep -c '"id":"seedvault-kc"')" 1 "tui keychain mount: prompts for entry name"
check "$(printf '%s\n' "$LAST_SEC" | grep -c -- 'find-internet-password -s 10.150.10.12 -a alice -r smb  -w')" 1 "tui keychain mount: reads smb internet password for current user"
check "$(printf '%s\n' "$LAST_OSA" | grep -c 's3cr3t-smb-pw')" 0 "tui keychain mount: never exposes password in osascript argv"
check "$LAST_OSA_ENV" "URL=smb://10.150.10.12/Seedvault USER=alice PASS=s3cr3t-smb-pw" "tui keychain mount: passes URL, user, and password via env"
check "$LAST_OPEN" "" "tui keychain mount: skips Finder open when osascript succeeds"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "tui keychain mount: reports mounted path"
check "$(cat "$LAST_STATE/seedvault-keychain")" "10.150.10.12" "tui keychain mount: saves entry name for future runs"

# 9. Interactive TUI prompt -> fallback to generic Keychain entry
run_case tui_kc_generic "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":false,\"values\":{\"entry\":\"Seedvault\"}}'" "" 0 generic_only 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 0
check "$(printf '%s\n' "$LAST_SEC" | grep -c -- 'find-generic-password -s Seedvault -a alice -w')" 1 "tui generic fallback: falls back to generic password"
check "$LAST_OSA_ENV" "URL=smb://10.150.10.12/Seedvault USER=alice PASS=s3cr3t-gen-pw" "tui generic fallback: mounts with generic password"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "tui generic fallback: reports mounted path"

# 10. Interactive TUI prompt -> missing Keychain entry -> falls back to Finder open
run_case tui_kc_missing "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":false,\"values\":{\"entry\":\"10.150.10.12\"}}'" "" 0 missing 0 "" 0
check "$LAST_OSA" "" "missing keychain entry: does not call osascript"
check "$LAST_OPEN" "smb://alice@10.150.10.12/Seedvault" "missing keychain entry: falls back to Finder open"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:Connect to Server opened in Finder$')" 1 "missing keychain entry: reports Finder opened"

# 11. Interactive TUI prompt cancelled (Esc) -> falls back directly to Finder open
run_case tui_kc_cancel "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":true,\"values\":{}}'" "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 0
check "$LAST_SEC" "" "cancelled prompt: skips security lookup"
check "$LAST_OSA" "" "cancelled prompt: skips osascript"
check "$LAST_OPEN" "smb://alice@10.150.10.12/Seedvault" "cancelled prompt: falls back to Finder open"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "cancelled prompt: reports mounted path"

# 12. Interactive Finder fallback fails -> emits warning
run_case int_fail "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":true,\"values\":{}}'" "" 0 missing 1 "" 0
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^WARN:Seedvault SMB share:could not open smb://alice@10.150.10.12/Seedvault$')" 1 "open failure: emits warning"

# 13. Keychain access denied (security exit 128) -> stops after 1 call and falls back to Finder open
run_case tui_kc_denied "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":false,\"values\":{\"entry\":\"10.150.10.12\"}}'" "" 0 denied 0 "" 0
check "$(printf '%s\n' "$LAST_SEC" | grep -c .)" 1 "denied keychain (exit 128): stops after 1 security call"
check "$LAST_OSA" "" "denied keychain (exit 128): does not call osascript"
check "$LAST_OPEN" "smb://alice@10.150.10.12/Seedvault" "denied keychain (exit 128): falls back to Finder open"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:Connect to Server opened in Finder$')" 1 "denied keychain (exit 128): reports Finder opened"

# 14. osascript non-zero exit -> falls back to Finder open
run_case osa_fail "TUI_MODE=1; MOCK_TUI_REPLY='{\"cancelled\":false,\"values\":{\"entry\":\"10.150.10.12\"}}'" "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 1
check "$(printf '%s\n' "$LAST_OSA" | grep -c .)" 1 "osascript failure: attempts osascript once"
check "$LAST_OPEN" "smb://alice@10.150.10.12/Seedvault" "osascript failure: falls back to Finder open"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "osascript failure: reports mounted path after Finder fallback"

# 15. --plain interactive ask() path mounts via osascript (under a real PTY so /dev/tty is readable)
run_case plain_ask_mount "TUI_MODE=0; MOCK_ASK_REPLY='10.150.10.12'" "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 0 1
check "$(printf '%s\n' "$LAST_ASK" | grep -c 'Keychain entry name for alice')" 1 "plain ask path: prompts via ask()"
check "$(printf '%s\n' "$LAST_OSA" | grep -c 's3cr3t-smb-pw')" 0 "plain ask path: never exposes password in osascript argv"
check "$LAST_OSA_ENV" "URL=smb://10.150.10.12/Seedvault USER=alice PASS=s3cr3t-smb-pw" "plain ask path: mounts via osascript with env credentials"
check "$LAST_OPEN" "" "plain ask path: skips Finder open when osascript succeeds"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "plain ask path: reports mounted path"
check "$(cat "$LAST_STATE/seedvault-keychain")" "10.150.10.12" "plain ask path: saves entry name for future runs"

# 16. tui_detail and run_with_timeout hooks are invoked when defined
run_case tui_hooks 'TUI_MODE=1; MOCK_TUI_REPLY="{\"cancelled\":false,\"values\":{\"entry\":\"10.150.10.12\"}}"; tui_detail() { printf "DETAIL:%s\n" "$1"; }; run_with_timeout() { printf "%s:%s\n" "$1" "$2" >> "$TIMEOUT_FILE"; shift; "$@"; }' "" 0 internet_smb 0 "//alice@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)" 0
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DETAIL:Approve macOS Keychain access if prompted\.\.\.$')" 1 "hooks: emits Keychain approval tui_detail"
check "$LAST_TIMEOUT" "30:osascript" "hooks: wraps osascript in run_with_timeout 30"
check "$LAST_OSA_ENV" "URL=smb://10.150.10.12/Seedvault USER=alice PASS=s3cr3t-smb-pw" "hooks: preserves credentials in env through run_with_timeout"
check "$(printf '%s\n' "$LAST_OSA" | grep -c 's3cr3t-smb-pw')" 0 "hooks: never exposes password in osascript argv"

# 17. Structural assertions on install.sh and macos/settings.sh
check "$(grep -c 'curl --connect-timeout 15 --max-time 60' "$REPO/install.sh")" 1 "install.sh: Homebrew curl uses connect and max timeouts"
check "$(awk '/^# Auto-launch the full-screen Zen TUI/,/^fi$/' "$REPO/install.sh" | grep -c 'xcode-select -p >/dev/null 2>&1')" 1 "install.sh: auto-TUI guard requires xcode-select -p"
check "$(awk '/^clt\(\)/,/^}$/' "$REPO/install.sh" | grep -c '"\$waited" -ge 120')" 1 "install.sh: clt() times out when initial popup is never accepted"
check "$(grep -c 'run_with_timeout [0-9][0-9]* "\$DOTFILES/bin/second-brain-backup" --restore' "$REPO/install.sh")" 1 "install.sh: second-brain-backup --restore uses run_with_timeout"
check "$(grep -c 'run_with_timeout [0-9][0-9]* "\$DOTFILES/bin/second-brain-backup" --merge-onedrive' "$REPO/install.sh")" 1 "install.sh: second-brain-backup --merge-onedrive uses run_with_timeout"
fda_block="$(awk '/^# ---- Accessibility/,/^fi$/' "$REPO/macos/settings.sh")"
check "$(printf '%s\n' "$fda_block" | grep -c 'if \[ -z "\${DOTFILES_NONINTERACTIVE:-}" \]; then')" 1 "macos/settings.sh: FDA Settings open is gated on DOTFILES_NONINTERACTIVE"
check "$(printf '%s\n' "$fda_block" | grep -c 'MACOS_SETTINGS_NO_SUDO_PROMPT')" 0 "macos/settings.sh: FDA Settings open is decoupled from MACOS_SETTINGS_NO_SUDO_PROMPT"

if [ "$FAILS" -gt 0 ]; then
  printf '\n%d failure(s)\n' "$FAILS"
  exit 1
fi
printf 'All Seedvault mount tests passed.\n'
