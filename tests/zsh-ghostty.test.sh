#!/usr/bin/env bash
# Fixture tests for zsh/conf.d/00-ghostty.zsh.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZSH_GHOSTTY="$REPO/zsh/conf.d/00-ghostty.zsh"

if ! command -v zsh >/dev/null 2>&1; then
  echo "zsh not installed; skipping"
  exit 0
fi

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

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
  if ! grep -qF -- "$2" <<<"$1"; then
    fail "$3 (expected [$2])"
  fi
}

# Create stub Ghostty shell integration script matching Ghostty's idempotency guard.
STUB_RES="$ROOT/ghostty-res"
STUB_COUNT="$ROOT/stub-count.txt"
mkdir -p "$STUB_RES/shell-integration/zsh"
cat > "$STUB_RES/shell-integration/zsh/ghostty-integration" <<'EOF'
(( ! $+_ghostty_state )) || return 0
typeset -gi _ghostty_state=0
typeset -g _ghostty_stub_loaded=yes
if [[ -n "${STUB_COUNT_FILE:-}" ]]; then
  print -r -- "init" >> "$STUB_COUNT_FILE"
fi
EOF

# 1. Loads integration when GHOSTTY_RESOURCES_DIR points to a valid script.
: > "$STUB_COUNT"
out1="$(GHOSTTY_RESOURCES_DIR="$STUB_RES" STUB_COUNT_FILE="$STUB_COUNT" \
  zsh -fi -c "source '$ZSH_GHOSTTY' && print -r -- \"loaded=\${_ghostty_stub_loaded:-no}\"" 2>&1)"
rc=$?
check_eq "$rc" "0" "valid GHOSTTY_RESOURCES_DIR exits 0"
check_contains "$out1" "loaded=yes" "valid GHOSTTY_RESOURCES_DIR loads integration"
check_eq "$(wc -l < "$STUB_COUNT" | tr -d ' ')" "1" "stub initialized once"

# 2. Idempotent when already initialized in the same shell.
: > "$STUB_COUNT"
out2="$(GHOSTTY_RESOURCES_DIR="$STUB_RES" STUB_COUNT_FILE="$STUB_COUNT" \
  zsh -fi -c "source '$ZSH_GHOSTTY'; source '$ZSH_GHOSTTY'; print -r -- \"loaded=\${_ghostty_stub_loaded:-no}\"" 2>&1)"
rc=$?
check_eq "$rc" "0" "sourcing twice exits 0"
check_contains "$out2" "loaded=yes" "sourcing twice keeps marker"
check_eq "$(wc -l < "$STUB_COUNT" | tr -d ' ')" "1" "sourcing twice initializes stub only once"

# 3. No-op when GHOSTTY_RESOURCES_DIR is unset or empty (even with nounset).
err3a="$ROOT/err3a.txt"
(
  unset GHOSTTY_RESOURCES_DIR
  zsh -f -c "setopt nounset; source '$ZSH_GHOSTTY'"
) >/dev/null 2>"$err3a"
rc=$?
check_eq "$rc" "0" "unset GHOSTTY_RESOURCES_DIR exits 0 under nounset"
check_eq "$(cat "$err3a")" "" "unset GHOSTTY_RESOURCES_DIR produces no stderr"

err3b="$ROOT/err3b.txt"
GHOSTTY_RESOURCES_DIR="" zsh -f -c "setopt nounset; source '$ZSH_GHOSTTY'" >/dev/null 2>"$err3b"
rc=$?
check_eq "$rc" "0" "empty GHOSTTY_RESOURCES_DIR exits 0 under nounset"
check_eq "$(cat "$err3b")" "" "empty GHOSTTY_RESOURCES_DIR produces no stderr"

# 4. No-op when GHOSTTY_RESOURCES_DIR points to a missing/unreadable directory.
err4="$ROOT/err4.txt"
GHOSTTY_RESOURCES_DIR="$ROOT/nonexistent" zsh -f -c "source '$ZSH_GHOSTTY'" >/dev/null 2>"$err4"
rc=$?
check_eq "$rc" "0" "missing GHOSTTY_RESOURCES_DIR exits 0"
check_eq "$(cat "$err4")" "" "missing GHOSTTY_RESOURCES_DIR produces no stderr"

# 5. Real Ghostty integration smoke check (macOS when Ghostty.app is installed).
REAL_GHOSTTY_RES="/Applications/Ghostty.app/Contents/Resources/ghostty"
if [ -r "$REAL_GHOSTTY_RES/shell-integration/zsh/ghostty-integration" ]; then
  out5="$(
    GHOSTTY_RESOURCES_DIR="$REAL_GHOSTTY_RES" \
    GHOSTTY_SHELL_FEATURES="no-cursor,sudo,title" \
    TERMINFO="/Applications/Ghostty.app/Contents/Resources/terminfo" \
    zsh -fi -c "source '$ZSH_GHOSTTY'; _ghostty_deferred_init; which sudo" 2>&1
  )"
  rc=$?
  check_eq "$rc" "0" "real Ghostty integration smoke check exits 0"
  check_contains "$out5" "--preserve-env=TERMINFO" "real Ghostty sudo wrapper preserves TERMINFO"
fi

if [ "$FAILS" -eq 0 ]; then
  echo "all zsh-ghostty tests passed"
else
  echo "$FAILS failure(s)" >&2
  exit 1
fi
