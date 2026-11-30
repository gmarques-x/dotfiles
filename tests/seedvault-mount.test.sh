#!/usr/bin/env bash
# Fixture tests for Seedvault SMB share mapping in install.sh.
# Extracts seedvault_mounted_path and map_seedvault_share from install.sh and
# tests all branches with mocked mount/nc/security/open/sleep commands.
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

# Extract the exact functions from install.sh so tests always verify the real code.
FUNC_FILE="$ROOT/funcs.sh"
awk '
  /^seedvault_mounted_path\(\)/ { cap=1 }
  cap { print }
  cap && /^}$/ && prev_done { cap=0 }
  /^map_seedvault_share\(\)/ { prev_done=1 }
' "$REPO/install.sh" > "$FUNC_FILE"

run_case() {
  local name="$1" env_setup="$2" mount_out="$3" nc_rc="$4" kc_rc="$5" open_rc="$6" mount_after_open="$7"
  local fakebin="$ROOT/bin-$name"
  local state="$ROOT/state-$name"
  mkdir -p "$fakebin" "$state"
  printf '%s' "$mount_out" > "$state/mount_out"
  printf '%s' "$mount_after_open" > "$state/mount_after_open"
  : > "$state/open_calls"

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
exit $kc_rc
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

  PATH="$fakebin:$PATH" bash -c "
    set -u
    SEEDVAULT_HOST=10.150.10.12
    SEEDVAULT_SHARE=Seedvault
    SEEDVAULT_USER=gmarques
    SKIP=' '
    skip() { case \"\$SKIP\" in *\" \$1 \"*) return 0 ;; esac; return 1; }
    tui_task_start() { printf 'START:%s\n' \"\$1\"; }
    tui_task_done()  { printf 'DONE:%s:%s\n' \"\$1\" \"\${2:-}\"; }
    tui_task_warn()  { printf 'WARN:%s:%s\n' \"\$1\" \"\${2:-}\"; }
    tui_task_skip()  { printf 'SKIP:%s\n' \"\$1\"; }
    $env_setup
    source \"$FUNC_FILE\"
    map_seedvault_share
  " > "$state/output" 2>&1

  LAST_OUT="$(cat "$state/output")"
  LAST_OPEN="$(cat "$state/open_calls")"
}

# 1. Skipped via DOTFILES_SKIP=seedvault
run_case skip "SKIP=' seedvault '" "" 0 0 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "skip: emits task_skip"
check "$LAST_OPEN" "" "skip: never calls open"

# 2. Already mounted (with user@host)
run_case mounted_user "" "//gmarques@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs, nodev, nosuid)" 1 1 1 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "already mounted (user@host): detects mount"
check "$LAST_OPEN" "" "already mounted (user@host): does not call open"

# 3. Already mounted (without user@)
run_case mounted_nouser "" "//10.150.10.12/Seedvault on /Volumes/Seedvault-1 (smbfs, nodev)" 1 1 1 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault-1$')" 1 "already mounted (host only): detects mount"

# 4. Unreachable, interactive
run_case unreach_int "" "" 1 1 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^WARN:Seedvault SMB share:unreachable (connect Lab VPN, then run: open smb://gmarques@10.150.10.12/Seedvault)$')" 1 "unreachable interactive: warns with command"
check "$LAST_OPEN" "" "unreachable interactive: does not call open"

# 5. Unreachable, non-interactive (dots-sync)
run_case unreach_ni "DOTFILES_NONINTERACTIVE=1" "" 1 1 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "unreachable noninteractive: skips quietly"

# 6. Reachable, non-interactive, no Keychain entry
run_case ni_nokc "DOTFILES_NONINTERACTIVE=1" "" 0 44 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^SKIP:Seedvault SMB share$')" 1 "noninteractive without keychain: skips without prompting"
check "$LAST_OPEN" "" "noninteractive without keychain: never calls open"

# 7. Reachable, non-interactive, with Keychain entry -> mounts in background (-g)
run_case ni_kc "DOTFILES_NONINTERACTIVE=1" "" 0 0 0 "//gmarques@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "noninteractive with keychain: mounts silently"
check "$LAST_OPEN" "-g smb://gmarques@10.150.10.12/Seedvault" "noninteractive with keychain: uses open -g"

# 8. Reachable, interactive, auto-mounts (Keychain saved)
run_case int_mount "" "" 0 0 0 "//gmarques@10.150.10.12/Seedvault on /Volumes/Seedvault (smbfs)"
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:/Volumes/Seedvault$')" 1 "interactive auto-mount: reports /Volumes/Seedvault"
check "$LAST_OPEN" "smb://gmarques@10.150.10.12/Seedvault" "interactive auto-mount: calls open with smb URL"

# 9. Reachable, interactive, Finder prompts for password (not mounted yet)
run_case int_prompt "" "" 0 44 0 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^DONE:Seedvault SMB share:Connect to Server opened in Finder$')" 1 "interactive prompt: reports Finder opened"

# 10. Reachable, interactive, open fails
run_case int_fail "" "" 0 44 1 ""
check "$(printf '%s\n' "$LAST_OUT" | grep -c '^WARN:Seedvault SMB share:could not open smb://gmarques@10.150.10.12/Seedvault$')" 1 "open failure: emits warning"

if [ "$FAILS" -gt 0 ]; then
  printf '\n%d failure(s)\n' "$FAILS"
  exit 1
fi
printf 'All Seedvault mount tests passed.\n'
