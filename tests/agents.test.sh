#!/usr/bin/env bash
# Fixture tests for macos/agents.sh using a stubbed launchctl binary.
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENTS_SH="$REPO/macos/agents.sh"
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
  if ! grep -qF "$2" <<<"$1"; then
    fail "$3 (expected [$2])"
  fi
}

STATE_FILE="$ROOT/disabled.txt"
: > "$STATE_FILE"
STUB="$ROOT/launchctl-stub"
cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
set -u
state="${STUB_STATE:?}"
mode="${STUB_MODE:-normal}"
fmt="${STUB_FMT:-disabled}"
cmd="${1:-}"
shift || true

case "$cmd" in
  disable)
    [ "$mode" = "fail_disable" ] && exit 1
    label="${1##*/}"
    if [ "$mode" = "drop_campo" ] && [ "$label" = "com.apple.campo" ]; then
      exit 0
    fi
    grep -qxF "$label" "$state" 2>/dev/null || printf '%s\n' "$label" >> "$state"
    exit 0 ;;
  enable)
    [ "$mode" = "fail_enable" ] && exit 1
    label="${1##*/}"
    if [ -f "$state" ]; then
      grep -vxF "$label" "$state" > "$state.tmp" || true
      mv "$state.tmp" "$state"
    fi
    exit 0 ;;
  print-disabled)
    [ "$mode" = "fail_print" ] && exit 1
    printf 'disabled services = {\n'
    while IFS= read -r label; do
      [ -n "$label" ] || continue
      printf '\t"%s" => %s\n' "$label" "$fmt"
    done < "$state"
    printf '}\n'
    exit 0 ;;
  print)
    printf '\tstate = stopped\n'
    exit 0 ;;
esac
exit 1
EOF
chmod +x "$STUB"

run_agents() {
  STUB_STATE="$STATE_FILE" LAUNCHCTL_BIN="$STUB" LAUNCHCTL_DOMAIN="gui/501" \
    bash "$AGENTS_SH" "$@"
}

# 1. disable succeeds and marks all 16 agents (including com.apple.campo) disabled.
out="$(run_agents disable 2>&1)"
rc=$?
check_eq "$rc" "0" "disable exits 0"
check_contains "$out" "Turned off 16 Apple agents" "disable summary count"
check_contains "$(cat "$STATE_FILE")" "com.apple.campo" "com.apple.campo recorded disabled"

# 2. check prints 16/16 and exits 0.
chk="$(run_agents check 2>&1)"
rc=$?
check_eq "$rc" "0" "check exits 0 when all disabled"
check_eq "$chk" "16/16" "check output 16/16"

# 3. status shows com.apple.campo as off under both `=> disabled` and `=> true` formats.
st_disabled="$(run_agents status 2>&1)"
check_eq "$?" "0" "status exits 0 (disabled format)"
if ! grep -qE '^  com\.apple\.campo +off +stopped$' <<<"$st_disabled"; then
  fail "status reports com.apple.campo off (disabled format)"
fi

st_true="$(STUB_FMT=true run_agents status 2>&1)"
check_eq "$?" "0" "status exits 0 (true format)"
if ! grep -qE '^  com\.apple\.campo +off +stopped$' <<<"$st_true"; then
  fail "status reports com.apple.campo off (true format)"
fi

# 4. disable exits non-zero when launchctl disable fails.
rc=0
STUB_MODE=fail_disable run_agents disable >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "disable must exit non-zero when launchctl disable fails"

# 5. disable exits non-zero when print-disabled does not reflect an agent (silent drop).
: > "$STATE_FILE"
rc=0
STUB_MODE=drop_campo run_agents disable >/dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "disable must exit non-zero when agent remains enabled in print-disabled"

# 6. enable re-enables and exits 0; subsequent check exits 1 with 0/16.
run_agents disable >/dev/null 2>&1
out_en="$(run_agents enable 2>&1)"
rc=$?
check_eq "$rc" "0" "enable exits 0"
check_contains "$out_en" "Turned 16 Apple agents back on" "enable summary"

rc=0
chk_after="$(run_agents check 2>&1)" || rc=$?
check_eq "$rc" "1" "check exits 1 after enable"
check_eq "$chk_after" "0/16" "check output 0/16 after enable"

if [ "$FAILS" -eq 0 ]; then
  echo "all agents tests passed"
else
  echo "$FAILS failure(s)" >&2
  exit 1
fi
