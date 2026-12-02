#!/usr/bin/env bash
# Stop Apple background agents that aren't used. For your user only, no sudo,
# System Integrity Protection stays on.
#   agents.sh            turn them off (they stop at your next login; SIP blocks stopping them sooner)
#   agents.sh enable     undo: turn them all back on
#   agents.sh status     show each one's state
#   agents.sh check      print <disabled>/<total> and exit 0 only when all are disabled
set -uo pipefail

LAUNCHCTL_BIN="${LAUNCHCTL_BIN:-launchctl}"
LAUNCHCTL_DOMAIN="${LAUNCHCTL_DOMAIN:-gui/$(id -u)}"

AGENTS=(
  # Siri (switched off in debloat.sh; these are its helpers)
  com.apple.campo               # Siri AI.app
  com.apple.siriknowledged
  com.apple.siriactionsd
  com.apple.siriinferenced
  com.apple.sirittsd
  com.apple.SiriTTSTrainingAgent
  com.apple.assistantd          # also used by dictation
  com.apple.assistant_cdmd
  # Apps and features not used
  com.apple.newsd
  com.apple.tipsd
  com.apple.gamed               # Game Center (not needed by Steam)
  # Suggestions
  com.apple.suggestd            # Siri suggestions in Spotlight, Mail, contacts
  com.apple.parsecd             # Spotlight web suggestions
  com.apple.knowledge-agent
  # Ads
  com.apple.ap.adprivacyd
  com.apple.ap.promotedcontentd
)

_is_disabled() {
  grep -qF "\"$1\" => disabled" <<<"$2" || grep -qF "\"$1\" => true" <<<"$2"
}

self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
domain="$LAUNCHCTL_DOMAIN"
case ${1:-disable} in
  disable)
    failed=0
    for a in "${AGENTS[@]}"; do
      if ! "$LAUNCHCTL_BIN" disable "$domain/$a"; then
        printf '    ! could not disable %s\n' "$a" >&2
        failed=1
      fi
    done
    if disabled="$("$LAUNCHCTL_BIN" print-disabled "$domain" 2>/dev/null)"; then
      for a in "${AGENTS[@]}"; do
        if ! _is_disabled "$a" "$disabled"; then
          printf '    ! %s still enabled after launchctl disable\n' "$a" >&2
          failed=1
        fi
      done
    else
      printf '    ! could not verify disabled agents via launchctl print-disabled\n' >&2
      failed=1
    fi
    if [ "$failed" -eq 0 ]; then
      echo "    Turned off ${#AGENTS[@]} Apple agents; they stop at your next login. Undo: $self enable"
    fi
    exit "$failed" ;;
  enable)
    failed=0
    for a in "${AGENTS[@]}"; do
      if ! "$LAUNCHCTL_BIN" enable "$domain/$a"; then
        printf '    ! could not enable %s\n' "$a" >&2
        failed=1
      fi
    done
    if [ "$failed" -eq 0 ]; then
      echo "    Turned ${#AGENTS[@]} Apple agents back on; they return at your next login."
    fi
    exit "$failed" ;;
  status)
    disabled="$("$LAUNCHCTL_BIN" print-disabled "$domain" 2>/dev/null)" || {
      printf '    ! could not query disabled agents via launchctl print-disabled\n' >&2
      exit 1
    }
    for a in "${AGENTS[@]}"; do
      _is_disabled "$a" "$disabled" && d=off || d=on
      r="$("$LAUNCHCTL_BIN" print "$domain/$a" 2>/dev/null | grep -q 'state = running' && echo running || echo stopped)"
      printf '  %-34s %-4s %s\n' "$a" "$d" "$r"
    done ;;
  check)
    disabled="$("$LAUNCHCTL_BIN" print-disabled "$domain" 2>/dev/null)" || exit 2
    off_n=0
    total_n="${#AGENTS[@]}"
    for a in "${AGENTS[@]}"; do
      _is_disabled "$a" "$disabled" && off_n=$((off_n + 1))
    done
    printf '%d/%d\n' "$off_n" "$total_n"
    [ "$off_n" -eq "$total_n" ] ;;
  *) echo "Usage: agents.sh [disable|enable|status|check]"; exit 2 ;;
esac
