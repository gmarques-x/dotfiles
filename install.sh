#!/usr/bin/env bash
# dotfiles installer for macOS. On a fresh Mac:
#   curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
#
#   0. Profile selection: Home Setup (Google Drive Mirror) or Pro Setup (OneDrive + Work GitHub)
#   1. Command Line Tools (git, compilers) and Homebrew
#   2. Cloud Storage (Home: Google Drive Mirror Files; Pro: detect existing OneDrive)
#   3. Apps, command-line tools, and fonts you pick from Brewfile.apps and Brewfile
#   4. Creates ~/Developer, XDG folders, ~/.config/dotfiles/{theme.d,doctor.d}, links configs
#      into ~/.config (with real ~/.config/git/ dir), installs yazi/Neovim plugins, and mounts
#      prompted LAN network-share (~/network-share) when reachable
#   5. Links ~/.ssh to $CLOUD_ROOT/dot-ssh and enforces 700/600 permissions
#   6. Git identity (~/.config/git/local & allowed_signers) and GitHub login
#   7. macOS settings (macos/settings.sh)
#   8. Turns off Siri, suggestions, ads, Game Center and their background agents (macos/debloat.sh)
#   9. Moves removable Apple apps (GarageBand, iMovie, Keynote, Numbers, Pages) to Trash, after asking
#  10. Applies your current theme (or Everforest Dark Medium on a fresh Mac)
#
# Safe to run again: anything already done is skipped. Anything replaced is
# moved (never deleted) to $XDG_STATE_HOME/dotfiles/backup/<timestamp>/
# (~/.local/state/dotfiles/backup/<timestamp>/).
#
# Flags:
#   --plain   Classic line-by-line terminal output (skip Zen TUI)
#   --demo    Preview the Zen-mode animated TUI without modifying the system
#   -h,--help Show this help
#
# Environment overrides:
#   DOTFILES_PROFILE     home | pro (skips interactive profile prompt)
#   CLOUD_SSH_DIR        name of the ssh folder inside Cloud Storage (default: dot-ssh)
#   NETWORK_SHARE_HOST   LAN network-share host/IP override (never hardcoded in repo)
#   NETWORK_SHARE_NAME   SMB share name (default: network-share)
#   DOTFILES_SKIP        space-separated steps to skip:
#                        profile cloud brew configs network-share ssh github macos debloat trash theme
#   DOTFILES_PLAIN=1     disable the Zen TUI

set -uo pipefail
export HOMEBREW_NO_ENV_HINTS=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_CLEANUP_MAX_AGE_DAYS=7
export GIT_TERMINAL_PROMPT=0

# clt: install Apple's Command Line Tools (git, compilers) if missing, and wait
# for them. macOS shows an install window; click Install there.
clt() {
  xcode-select -p >/dev/null 2>&1 && return 0
  if [ "${TUI_MODE:-0}" = 1 ]; then
    tui_detail "Waiting for Command Line Tools installation window (click Install)..."
  else
    printf '    Installing the Command Line Tools (git and compilers): click Install in the window that opens.\n'
  fi
  xcode-select --install >/dev/null 2>&1 || true
  local sentinel="/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress"
  local saw_sentinel=0 waited=0
  until xcode-select -p >/dev/null 2>&1; do
    if [ -e "$sentinel" ]; then
      saw_sentinel=1
    elif [ "$saw_sentinel" = 1 ]; then
      sleep 10
      xcode-select -p >/dev/null 2>&1 && break
      if [ "${TUI_MODE:-0}" = 1 ]; then
        die "Command Line Tools installation was cancelled or did not complete; re-run install.sh"
      else
        printf '    ! Command Line Tools installation was cancelled or did not complete. Re-run install.sh and click Install.\n' >&2
        exit 1
      fi
    elif [ "$waited" -ge 120 ]; then
      if [ "${TUI_MODE:-0}" = 1 ]; then
        die "Timed out waiting for Command Line Tools installation to start; re-run install.sh and click Install"
      else
        printf '    ! Timed out waiting for Command Line Tools installation to start. Re-run install.sh and click Install.\n' >&2
        exit 1
      fi
    elif [ "$waited" -gt 0 ] && [ $((waited % 60)) -eq 0 ]; then
      if [ "${TUI_MODE:-0}" = 1 ]; then
        tui_detail "Still waiting for Command Line Tools (click Install in the macOS popup)..."
      else
        printf '    Still waiting for Command Line Tools (click Install in the macOS popup)...\n'
      fi
    fi
    sleep 5
    waited=$((waited + 5))
  done
  if [ "${TUI_MODE:-0}" != 1 ]; then
    printf '    Command Line Tools installed.\n'
  fi
}

# Bootstrap. Run without a clone of the repo (curl ... | bash) or from a copy that
# isn't a git clone (a downloaded zip): install the Command Line Tools, clone
# the repo to ~/Developer/dotfiles, and start again from there.
REPO_URL="https://github.com/gmarques-x/dotfiles.git"
HERE=""
[ -n "${BASH_SOURCE[0]:-}" ] && HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [ "${DOTFILES_LIB_ONLY:-0}" != 1 ]; then
  if [ -z "$HERE" ] || [ ! -f "$HERE/Brewfile" ] || [ ! -e "$HERE/.git" ]; then
    DEST="$HOME/Developer/dotfiles"
    printf 'dotfiles: getting the repo into %s\n' "$DEST"
    clt
    if [ -e "$DEST/.git" ]; then
      GIT_SSH_COMMAND='ssh -o BatchMode=yes' git -C "$DEST" pull --ff-only --quiet \
        || printf '    ! could not update %s; using it as it is\n' "$DEST"
    else
      mkdir -p "$HOME/Developer"
      git clone --quiet "$REPO_URL" "$DEST" || { printf 'Could not clone %s\n' "$REPO_URL" >&2; exit 1; }
    fi
    if (: </dev/tty) 2>/dev/null; then exec bash "$DEST/install.sh" "$@" </dev/tty; fi
    exec bash "$DEST/install.sh" "$@"
  fi
fi

DOTFILES="${DOTFILES:-$HERE}"
usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Options:
  --plain      Classic line-by-line output instead of the Zen TUI
  --demo       Preview the Zen-mode animated TUI without modifying the system
  -h, --help   Show this help

Environment variables:
  DOTFILES_PROFILE=home|pro
      Select Home Setup (Google Drive Mirror) or Pro Setup (OneDrive + Work GitHub)
  CLOUD_SSH_DIR=name
      Cloud Storage folder name for ~/.ssh (default: dot-ssh)
  NETWORK_SHARE_HOST=host, NETWORK_SHARE_NAME=name
      LAN SMB share target (prompted interactively; saved in ~/.local/state/dotfiles/network-share-host)
  DOTFILES_SKIP="profile cloud brew configs network-share ssh github macos debloat trash theme"
      Space-separated steps to skip
  DOTFILES_PLAIN=1
      Disable the Zen TUI
  DOTFILES_NONINTERACTIVE=1
      Run without prompts (used by dots-sync)
EOF
}

PLAIN_FLAG="${PLAIN_FLAG:-0}" WORKER_FLAG="${WORKER_FLAG:-0}" DEMO_FLAG="${DEMO_FLAG:-0}"
PASS_ARGS=()
if [ "${DOTFILES_LIB_ONLY:-0}" != 1 ]; then
  for arg in "$@"; do
    case "$arg" in
      -h|--help) usage; exit 0 ;;
      --plain) PLAIN_FLAG=1 ;;
      --worker) WORKER_FLAG=1 ;;
      --demo) DEMO_FLAG=1 ;;
      *) PASS_ARGS+=("$arg") ;;
    esac
  done

  if [ "$DEMO_FLAG" = 1 ]; then
    command -v python3 >/dev/null 2>&1 || { printf 'python3 is required for --demo\n' >&2; exit 1; }
    exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "macOS Foundation Installer" --worker "$DOTFILES/install.sh" --demo
  fi

  # Auto-launch the full-screen Zen TUI for interactive terminal sessions unless disabled.
  if [ "$WORKER_FLAG" = 0 ] && [ "$PLAIN_FLAG" = 0 ] && [ -z "${DOTFILES_PLAIN:-}" ] && \
     [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -t 1 ] && (: </dev/tty) 2>/dev/null && \
     xcode-select -p >/dev/null 2>&1 && \
     command -v python3 >/dev/null 2>&1 && [ -f "$DOTFILES/bin/install-tui.py" ]; then
    if [ "${#PASS_ARGS[@]}" -gt 0 ]; then
      exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "macOS Foundation Installer" --worker "$DOTFILES/install.sh" "${PASS_ARGS[@]}"
    else
      exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "macOS Foundation Installer" --worker "$DOTFILES/install.sh"
    fi
  fi
fi

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
XSTATE="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE="$XSTATE/dotfiles"
BACKUP="$STATE/backup/$(date +%Y%m%d-%H%M%S)"
CLOUD="$HOME/Library/CloudStorage"
SSH_DIR_NAME="${CLOUD_SSH_DIR:-${ONEDRIVE_SSH_DIR:-dot-ssh}}"
NETWORK_SHARE_NAME="${NETWORK_SHARE_NAME:-network-share}"
NETWORK_SHARE_MOUNT="${NETWORK_SHARE_MOUNT:-/Volumes/$NETWORK_SHARE_NAME}"
SKIP=" ${DOTFILES_SKIP:-} "

# Tool seams for sandboxed unit tests
NC_BIN="${NC_BIN:-nc}"
MOUNT_BIN="${MOUNT_BIN:-mount}"
OPEN_BIN="${OPEN_BIN:-open}"
OSASCRIPT_BIN="${OSASCRIPT_BIN:-osascript}"
DEFAULTS_BIN="${DEFAULTS_BIN:-defaults}"
NETWORKSETUP_BIN="${NETWORKSETUP_BIN:-networksetup}"
SUDO_BIN="${SUDO_BIN:-sudo}"

# ---------------------------------------------------------------- TUI protocol

TUI_MODE=0
if [ "$WORKER_FLAG" = 1 ] && [ -n "${DOTFILES_EVENT_FD:-}" ] && [ -n "${DOTFILES_REPLY_FD:-}" ]; then
  case "$DOTFILES_EVENT_FD:$DOTFILES_REPLY_FD" in
    *[!0-9:]*) ;;
    *) TUI_MODE=1 ;;
  esac
fi

json_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

emit() {
  [ "$TUI_MODE" = 1 ] || return 0
  eval "printf '%s\n' \"\$1\" >&$DOTFILES_EVENT_FD"
}

tui_reply() {
  local line=""
  eval "IFS= read -r line <&$DOTFILES_REPLY_FD" || return 1
  printf '%s' "$line"
}

json_field() {
  local json="$1" expr="$2"
  python3 -c "import json,sys; d=json.loads(sys.stdin.read()); $expr" <<<"$json"
}

tui_task_start() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_start\",\"name\":\"$(json_esc "$1")\"}"
  else
    info "$1"
  fi
}

tui_task_done() {
  local name="$1" note="${2:-}"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_done\",\"name\":\"$(json_esc "$name")\",\"note\":\"$(json_esc "$note")\"}"
  else
    ok "${note:+$name ($note)}${note:-$name}"
  fi
}

tui_task_warn() {
  local name="$1" note="${2:-}"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_warn\",\"name\":\"$(json_esc "$name")\",\"note\":\"$(json_esc "$note")\"}"
    STEP_WARN=1
  else
    warn "${note:+$name: $note}${note:-$name}"
  fi
}

tui_task_skip() {
  local name="$1"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_skip\",\"name\":\"$(json_esc "$name")\"}"
  fi
}

tui_detail() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"detail\",\"text\":\"$(json_esc "$1")\"}"
  fi
}

MANUAL_TITLES=()
MANUAL_STEPS=()
MANUAL_VERIFIES=()

# add_manual_action TITLE VERIFY STEP1 [STEP2 ...]: record a highlighted manual
# action item emitted to the Zen TUI and rendered in the plain-mode summary box.
add_manual_action() {
  local title="$1" verify="$2"; shift 2
  local steps_json="" steps_joined="" s
  for s in "$@"; do
    [ -n "$steps_json" ] && steps_json+=","
    steps_json+="\"$(json_esc "$s")\""
    steps_joined="${steps_joined}${steps_joined:+$'\n'}$s"
  done
  MANUAL_TITLES+=("$title")
  MANUAL_STEPS+=("$steps_joined")
  MANUAL_VERIFIES+=("$verify")
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"manual_action\",\"title\":\"$(json_esc "$title")\",\"steps\":[$steps_json],\"verify\":\"$(json_esc "$verify")\"}"
  fi
}

with_tty() {
  local reason="$1"; shift
  local rc=0
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"tty_suspend\",\"reason\":\"$(json_esc "$reason")\"}"
    tui_reply >/dev/null || true
    (unset SUDO_ASKPASS DOTFILES_TUI_ASKPASS; "$@" </dev/tty >/dev/tty 2>&1) || rc=$?
    emit "{\"type\":\"tty_resume\"}"
    tui_reply >/dev/null || true
    return "$rc"
  else
    "$@" </dev/tty
  fi
}

# run_with_timeout SECS CMD...: run CMD detached from /dev/tty with a wall-clock
# timeout, killing its entire process group on expiry (exit 124).
run_with_timeout() {
  local secs="$1"; shift
  if command -v python3 >/dev/null 2>&1; then
    python3 -B -c '
import os, signal, subprocess, sys
secs = float(sys.argv[1])
cmd = sys.argv[2:]
p = subprocess.Popen(cmd, start_new_session=True)
try:
    sys.exit(p.wait(timeout=secs))
except subprocess.TimeoutExpired:
    try:
        os.killpg(p.pid, signal.SIGTERM)
    except OSError:
        pass
    try:
        p.wait(timeout=3)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except OSError:
            pass
    sys.exit(124)
' "$secs" "$@"
  else
    "$@"
  fi
}

_known_sudo_cask() {
  case "$1" in
    google-drive|onedrive|font-sf-pro|wireshark-app|microsoft-teams) return 0 ;;
  esac
  return 1
}

_casks_needing_sudo() {
  [ "$#" -gt 0 ] || return 0
  local detected tok
  if detected="$("$BREW" info --cask --json=v2 "$@" 2>/dev/null | python3 -B -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for c in data.get("casks", []):
    tok = c.get("token") or ""
    if not tok:
        continue
    for art in c.get("artifacts", []):
        if isinstance(art, dict) and any(k in art for k in ("pkg", "installer", "preflight", "postflight")):
            print(tok)
            break
' 2>/dev/null)"; then
    for tok in "$@"; do
      if _known_sudo_cask "$tok" || printf '%s\n' "$detected" | grep -qx "$tok"; then
        printf '%s\n' "$tok"
      fi
    done
  else
    printf '%s\n' "$@"
  fi
}

_has_tui_askpass() {
  [ "$TUI_MODE" = 1 ] && [ "${DOTFILES_TUI_ASKPASS:-0}" = 1 ] && [ -n "${SUDO_ASKPASS:-}" ] && [ -x "${SUDO_ASKPASS:-}" ]
}

run_brew_interactive() {
  local reason="$1"; shift
  if _has_tui_askpass; then
    "$BREW" "$@"
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
    SUDO_ASKPASS=/usr/bin/false "$BREW" "$@"
  else
    with_tty "$reason" "$BREW" "$@"
  fi
}

# ---------------------------------------------------------------- helpers

if [ "$TUI_MODE" = 0 ] && [ -t 1 ]; then
  B=$'\033[1m' DIM=$'\033[2m' G=$'\033[32m' Y=$'\033[33m' R=$'\033[31m' C=$'\033[36m' N=$'\033[0m'
else
  B="" DIM="" G="" Y="" R="" C="" N=""
fi

STEPS=(
  "Profile"
  "Command Line Tools & Homebrew"
  "Cloud Storage"
  "Apps & Command-Line Tools"
  "Folders, Configs & Network Share"
  "~/.ssh in Cloud Storage"
  "Git & GitHub"
  "macOS Settings"
  "Privacy & Debloat"
  "Remove Apple Apps"
  "Theme & Shell"
)
STATUS=() CUR=-1 STEP_WARN=0 STEP_SKIP=0

emit_init() {
  [ "$TUI_MODE" = 1 ] || return 0
  local steps_json="" s
  for s in "${STEPS[@]}"; do
    [ -n "$steps_json" ] && steps_json+=","
    steps_json+="\"$(json_esc "$s")\""
  done
  emit "{\"type\":\"init\",\"title\":\"dotfiles\",\"subtitle\":\"macOS Foundation Installer\",\"steps\":[$steps_json]}"
}

close_step() {
  [ "$CUR" -ge 0 ] && [ "$CUR" -lt "${#STEPS[@]}" ] || return 0
  if [ "$STEP_SKIP" = 1 ]; then STATUS[$CUR]=skip
  elif [ "$STEP_WARN" = 1 ]; then STATUS[$CUR]=warn
  else STATUS[$CUR]=done; fi
}

checklist() {
  local i line
  for i in "${!STEPS[@]}"; do
    case "${STATUS[$i]:-}" in
      done) line="${G}✓$N ${STEPS[$i]}" ;;
      warn) line="$Y!$N ${STEPS[$i]} ${DIM}(see the warnings above)$N" ;;
      skip) line="${DIM}– ${STEPS[$i]} (skipped)$N" ;;
      fail) line="${R}✗ ${STEPS[$i]}$N" ;;
      *) if [ "$i" -eq "$CUR" ]; then line="$B${C}▸ ${STEPS[$i]}$N"; else line="${DIM}○ ${STEPS[$i]}$N"; fi ;;
    esac
    printf '    %s\n' "$line"
  done
}

step() {
  close_step
  CUR=$((CUR + 1)) STEP_WARN=0 STEP_SKIP=0
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"step\",\"index\":$CUR,\"title\":\"$(json_esc "$1")\"}"
  else
    printf '\n'
    checklist
    printf '\n%s==> [%d/%d] %s%s\n' "$B$C" "$((CUR + 1))" "${#STEPS[@]}" "$1" "$N"
  fi
}

print_plain_manual_summary() {
  [ "${#MANUAL_TITLES[@]}" -gt 0 ] || return 0
  local i line
  printf '\n%s%s╔══════════════════════════════════════════════════════════════╗%s\n' "$B" "$Y" "$N"
  printf '%s%s║  MANUAL STEPS REMAINING                                      ║%s\n' "$B" "$Y" "$N"
  printf '%s%s╚══════════════════════════════════════════════════════════════╝%s\n' "$B" "$Y" "$N"
  for i in "${!MANUAL_TITLES[@]}"; do
    printf '  %s%s%d. %s%s\n' "$B" "$Y" "$((i + 1))" "${MANUAL_TITLES[$i]}" "$N"
    while IFS= read -r line; do
      [ -n "$line" ] && printf '     • %s\n' "$line"
    done <<<"${MANUAL_STEPS[$i]}"
    if [ -n "${MANUAL_VERIFIES[$i]}" ]; then
      printf '     %sVerify: %s%s\n' "$DIM" "${MANUAL_VERIFIES[$i]}" "$N"
    fi
  done
  printf '\n'
}

finish() {
  close_step
  CUR=${#STEPS[@]}
  if [ "$TUI_MODE" = 1 ]; then
    local bp=""
    [ -d "$BACKUP" ] && bp="$(pretty "$BACKUP")"
    emit "{\"type\":\"done\",\"backup\":\"$(json_esc "$bp")\",\"reboot\":true,\"reboot_note\":\"$(json_esc "Reboot recommended — restart your Mac to apply all macOS settings, shortcuts & agents.")\"}"
  else
    printf '\n%s==> Done%s\n' "$B$C" "$N"
    checklist
    print_plain_manual_summary
  fi
}

info() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"log\",\"level\":\"info\",\"msg\":\"$(json_esc "$1")\"}"
  else
    printf '    %s\n' "$1"
  fi
}

ok() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"log\",\"level\":\"ok\",\"msg\":\"$(json_esc "$1")\"}"
  else
    printf '    %s✓%s %s\n' "$G" "$N" "$1"
  fi
}

warn() {
  STEP_WARN=1
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"log\",\"level\":\"warn\",\"msg\":\"$(json_esc "$1")\"}"
  else
    printf '    %s!%s %s\n' "$Y" "$N" "$1"
  fi
}

skipped() {
  STEP_SKIP=1
  if [ "$TUI_MODE" = 1 ]; then
    emit '{"type":"step_skip"}'
  else
    printf '    %s– skipped (DOTFILES_SKIP)%s\n' "$DIM" "$N"
  fi
}

die() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"fail\",\"msg\":\"$(json_esc "$1")\"}"
  else
    printf '\n%s✗ %s%s\n' "$R" "$1" "$N" >&2
    if [ "$CUR" -ge 0 ] && [ "$CUR" -lt "${#STEPS[@]}" ]; then STATUS[$CUR]=fail; printf '\n' >&2; checklist >&2; fi
  fi
  exit 1
}

pretty() { printf '%s' "${1/#"$HOME"/\~}"; }
skip() {
  case "$SKIP" in *" $1 "*) return 0 ;; esac
  if [ "$1" = "cloud" ]; then
    case "$SKIP" in *" onedrive "*) return 0 ;; esac
  fi
  return 1
}

ask() {
  local prompt="$1" def="${2-}" ans
  if [ -n "$def" ]; then
    printf '    %s %s[%s]%s: ' "$prompt" "$DIM" "$def" "$N" >/dev/tty
  else
    printf '    %s: ' "$prompt" >/dev/tty
  fi
  IFS= read -r ans </dev/tty || ans=""
  printf '%s' "${ans:-$def}"
}

pause() {
  printf '\n    %s%s%s ' "$B" "$1" "$N" >/dev/tty
  IFS= read -r REPLY </dev/tty || REPLY=""
}

backup() {
  local src="$1" rel dest n=1
  rel="${src#"$HOME"/}"
  rel="${rel#/}"
  dest="$BACKUP/$rel"
  while [ -e "$dest" ] || [ -L "$dest" ]; do
    n=$((n + 1))
    dest="$BACKUP/$rel.$n"
  done
  mkdir -p "$(dirname "$dest")" || return 1
  mv "$src" "$dest" || return 1
  info "${DIM}backed up $(pretty "$src") → $(pretty "$dest")${N}"
}

link() {
  local src="$1" dest="$2"
  if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then
    ok "$(pretty "$dest")"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    backup "$dest" || die "could not back up $dest"
  fi
  ln -s "$src" "$dest" || die "could not link $dest"
  ok "$(pretty "$dest") → $(pretty "$src")"
}

# ---------------------------------------------------------------- Profile & Cloud helpers

PROFILE_FILE="$CONFIG/dotfiles/profile"
PROFILE=""
CLOUD_PROVIDER=""
CLOUD_ROOT=""

read_profile_var() {
  local file="$1" key="$2"
  awk -F= -v k="$key" '
    $1 == k {
      v = substr($0, length(k) + 2)
      gsub(/^[[:space:]]*["'\'']|["'\''][[:space:]]*$/, "", v)
      print v
      exit
    }
  ' "$file" 2>/dev/null || true
}

load_saved_profile() {
  local pf="${1:-$PROFILE_FILE}"
  [ -f "$pf" ] || return 1
  PROFILE="$(read_profile_var "$pf" PROFILE)"
  CLOUD_PROVIDER="$(read_profile_var "$pf" CLOUD_PROVIDER)"
  CLOUD_ROOT="$(read_profile_var "$pf" CLOUD_ROOT)"
  [ -n "$PROFILE" ]
}

write_profile() {
  local prof="$1" provider="$2" root="$3" pf="${4:-$PROFILE_FILE}"
  mkdir -p "$(dirname "$pf")" || return 1
  local tmp="$pf.tmp.$$"
  cat > "$tmp" <<EOF
PROFILE="$prof"
CLOUD_PROVIDER="$provider"
CLOUD_ROOT="$root"
EOF
  mv -f "$tmp" "$pf"
}

normalize_profile() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    home|personal) printf 'home' ;;
    pro|work) printf 'pro' ;;
    *) return 1 ;;
  esac
}

onedrive_folders() {
  local d
  for d in "$CLOUD"/OneDrive*; do
    [ -d "$d" ] && printf '%s\n' "$d"
  done
}

gdrive_stream_folders() {
  local d
  for d in "$CLOUD"/GoogleDrive*; do
    [ -d "$d" ] && printf '%s\n' "$d"
  done
}

# is_real_apfs_dir PATH: returns 0 iff PATH is a real local directory outside
# ~/Library/CloudStorage/GoogleDrive* where chmod 600 works on a local probe file.
is_real_apfs_dir() {
  local dir="$1" real="" probe="" mode=""
  [ -d "$dir" ] || return 1
  real="$(cd -P "$dir" 2>/dev/null && pwd -P)" || return 1
  case "$real" in
    "$CLOUD"/GoogleDrive*|*/Library/CloudStorage/GoogleDrive*) return 1 ;;
  esac
  # Reject virtual/network filesystems when stat/df can identify them.
  local fstype=""
  fstype="$(df -T "$real" 2>/dev/null | awk 'NR==2{print $2}' || true)"
  case "$fstype" in
    smbfs|osxfuse|macfuse|fuse*|webdav) return 1 ;;
  esac
  probe="$real/.dotfiles-apfs-probe.$$"
  if : > "$probe" 2>/dev/null && chmod 600 "$probe" 2>/dev/null; then
    if stat -f '%Lp' "$probe" >/dev/null 2>&1; then
      mode="$(stat -f '%Lp' "$probe")"
    else
      mode="$(stat -c '%a' "$probe" 2>/dev/null || true)"
    fi
    rm -f "$probe" 2>/dev/null || true
    [ "$mode" = "600" ] && return 0
  else
    rm -f "$probe" 2>/dev/null || true
  fi
  return 1
}

# detect_gdrive_mirror: prints the verified local Mirror Files My Drive directory,
# or returns 1 if absent / Stream-only.
detect_gdrive_mirror() {
  local cand
  for cand in "${CLOUD_ROOT:-}" "$HOME/My Drive" "$HOME/Google Drive/My Drive"; do
    [ -n "$cand" ] || continue
    if is_real_apfs_dir "$cand"; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

pick_onedrive() {
  local folders count i n d reply opts_json=""
  folders="$(onedrive_folders)"
  count="$(printf '%s' "$folders" | grep -c . || true)"
  [ "$count" -eq 0 ] && return 1
  if [ "$count" -eq 1 ]; then
    CLOUD_ROOT="$folders"
    return 0
  elif [ "$TUI_MODE" = 1 ]; then
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      [ -n "$opts_json" ] && opts_json+=","
      opts_json+="\"$(json_esc "$(pretty "$d")")\""
    done <<<"$folders"
    emit "{\"type\":\"request_select\",\"id\":\"onedrive-pick\",\"title\":\"Choose OneDrive Folder\",\"subtitle\":\"Which folder holds your $SSH_DIR_NAME directory?\",\"options\":[$opts_json]}"
    reply="$(tui_reply)" || return 1
    n="$(json_field "$reply" 'print(int(d.get("index", 0)) + 1)')"
    CLOUD_ROOT="$(sed -n "${n}p" <<<"$folders")"
    [ -n "$CLOUD_ROOT" ]
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
    CLOUD_ROOT="$(printf '%s\n' "$folders" | head -n 1)"
    [ -n "$CLOUD_ROOT" ]
  else
    info "More than one OneDrive folder:"
    i=0
    while IFS= read -r d; do i=$((i + 1)); info "  $i  $(pretty "$d")"; done <<<"$folders"
    n="$(ask "Which one holds your $SSH_DIR_NAME folder?" 1)"
    CLOUD_ROOT="$(sed -n "${n}p" <<<"$folders")"
    [ -n "$CLOUD_ROOT" ]
  fi
}

# link_to_cloud DEST FOLDER: symlink DEST -> $CLOUD_ROOT/FOLDER, copying local files
# over without overwriting cloud files and backing up the old DEST.
link_to_cloud() {
  local home="$1" target="$CLOUD_ROOT/$2" shown
  shown="$(pretty "$home")"
  if [ ! -d "$target" ]; then
    warn "$(pretty "$target") doesn't exist yet; creating it"
    mkdir -p "$target" || die "could not create $target"
  fi
  if ! run_with_timeout 30 find "$target" -type f -exec cat {} + >/dev/null 2>&1; then
    warn "timed out waiting for $(pretty "$target") to sync from cloud storage; ensure files are available locally"
  fi
  mkdir -p "$(dirname "$home")"
  if [ -d "$home" ] && [ ! -L "$home" ]; then
    cp -Rn "$home/." "$target/" 2>/dev/null \
      || info "files already in cloud storage were kept; the old $shown is in the backup"
    backup "$home" || die "could not back up $shown"
  elif [ -L "$home" ]; then
    backup "$home" || die "could not move the old $shown link"
  fi
  ln -s "$target" "$home" || die "could not link $shown"
  ok "$shown → $(pretty "$target")"
}

# ---------------------------------------------------------------- Brewfile & Profile catalog helpers

_brewfile_tokens() {
  awk '
    /^[[:space:]]*(brew|cask)[[:space:]]+"/ {
      line = $0
      sub(/^[[:space:]]*(brew|cask)[[:space:]]+"/, "", line)
      sub(/".*$/, "", line)
      if (line != "") print line
    }
  ' "$1" 2>/dev/null || true
}

_brewfile_entries() {
  awk '
    /^[[:space:]]*(brew|cask)[[:space:]]+"/ {
      line = $0
      sub(/^[[:space:]]*(brew|cask)[[:space:]]+"/, "", line)
      tok = line
      sub(/".*$/, "", tok)
      desc = ""
      if (match(line, /#[[:space:]]*/)) {
        desc = substr(line, RSTART + RLENGTH)
      }
      if (desc == "") desc = tok
      if (tok != "") print tok "\t" desc
    }
  ' "$1" 2>/dev/null || true
}

_brewfile_match_line() {
  awk -v tok="$2" '
    /^[[:space:]]*(brew|cask)[[:space:]]+"/ {
      line = $0
      sub(/^[[:space:]]*(brew|cask)[[:space:]]+"/, "", line)
      sub(/".*$/, "", line)
      if (line == tok) { print $0; exit }
    }
  ' "$1"
}

is_excluded_for_profile() {
  local tok="$1" prof="${2:-${PROFILE:-home}}"
  if [ "$prof" = "pro" ]; then
    case "$tok" in
      google-drive|wireguard-tools|wireguard-go) return 0 ;;
    esac
  fi
  if [ "$prof" = "home" ] && [ "$tok" = "jordanbaird-ice" ]; then
    return 0
  fi
  return 1
}

is_default_unmarked_for_profile() {
  local tok="$1" prof="${2:-${PROFILE:-home}}"
  case "$tok" in
    claude|claude-code|chatgpt|codex|onedrive) return 0 ;;
  esac
  if [ "$prof" = "pro" ]; then
    case "$tok" in
      google-chrome|mailspring|microsoft-teams|google-drive) return 0 ;;
    esac
  fi
  return 1
}

# default_selected_tokens_for_profile [home|pro]: prints all tokens selected on a fresh run.
default_selected_tokens_for_profile() {
  local prof="${1:-${PROFILE:-home}}" tok
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    is_excluded_for_profile "$tok" "$prof" && continue
    is_default_unmarked_for_profile "$tok" "$prof" && continue
    printf '%s\n' "$tok"
  done < <(
    _brewfile_tokens "$DOTFILES/Brewfile.apps"
    _brewfile_tokens "$DOTFILES/Brewfile"
  )
}

# build_checklist_items_json PROF SAVED_FILE: emits JSON array for request_checklist
build_checklist_items_json() {
  local prof="${1:-home}" saved_file="${2:-}"
  python3 -B - "$DOTFILES/Brewfile.apps" "$DOTFILES/Brewfile" "$prof" "$saved_file" <<'PY'
import json, os, re, sys

apps_path, cli_path, prof, saved_file = sys.argv[1:5]
line_re = re.compile(r'^\s*(brew|cask)\s+"([^"]+)"(?:\s*#\s*(.*))?$')
cat_re = re.compile(r'^\s*#\s*[─-]+\s*(.+?)\s*$')

saved = None
if saved_file and os.path.isfile(saved_file):
    with open(saved_file, "r", encoding="utf-8") as f:
        saved = {ln.strip() for ln in f if ln.strip()}

base_unmarked = {"claude", "claude-code", "chatgpt", "codex", "onedrive"}
pro_unmarked = base_unmarked | {"google-chrome", "mailspring", "microsoft-teams", "google-drive"}

items = []
for path, default_cat in ((apps_path, "Apps"), (cli_path, "CLI Tools")):
    if not os.path.isfile(path):
        continue
    cur_cat = default_cat
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            mc = cat_re.match(raw)
            if mc:
                cur_cat = mc.group(1).strip()
                continue
            m = line_re.match(raw)
            if not m:
                continue
            tok = m.group(2).strip()
            desc = (m.group(3) or tok).strip()
            if prof == "pro" and tok in {"google-drive", "wireguard-tools", "wireguard-go"}:
                continue
            if prof == "home" and tok == "jordanbaird-ice":
                continue
            if saved is not None:
                checked = tok in saved
            else:
                unmarked = pro_unmarked if prof == "pro" else base_unmarked
                checked = tok not in unmarked
            items.append({
                "id": tok,
                "label": tok,
                "description": desc,
                "category": cur_cat,
                "selected": checked,
            })

print(json.dumps(items))
PY
}

# ---------------------------------------------------------------- Git config helpers

# setup_git_config_dir: ensure ~/.config/git is a real directory (not a repo symlink)
# with file symlinks for config, ignore, and theme, keeping local & allowed_signers
# strictly machine-local outside the dotfiles checkout.
setup_git_config_dir() {
  local git_dir="$CONFIG/git"
  if [ -L "$git_dir" ]; then
    backup "$git_dir" || die "could not back up legacy $git_dir symlink"
  fi
  mkdir -p "$git_dir" || die "could not create $git_dir"
  # Migrate legacy repo-internal git/local and git/allowed_signers once if present.
  if [ ! -f "$git_dir/local" ] && [ -f "$DOTFILES/git/local" ]; then
    cp "$DOTFILES/git/local" "$git_dir/local" 2>/dev/null || true
  fi
  if [ ! -f "$git_dir/allowed_signers" ] && [ -f "$DOTFILES/git/allowed_signers" ]; then
    cp "$DOTFILES/git/allowed_signers" "$git_dir/allowed_signers" 2>/dev/null || true
  fi
  link "$DOTFILES/git/config" "$git_dir/config"
  link "$DOTFILES/git/ignore" "$git_dir/ignore"
  [ -f "$DOTFILES/git/theme" ] || : > "$DOTFILES/git/theme"
  link "$DOTFILES/git/theme" "$git_dir/theme"
}

append_allowed_signer() {
  local signers_file="$1" email="$2" pub_file="$3" ktype="" kbody="" line=""
  [ -f "$pub_file" ] || return 1
  read -r ktype kbody _ < "$pub_file" || return 1
  [ -n "$ktype" ] && [ -n "$kbody" ] || return 1
  line="$email $ktype $kbody"
  mkdir -p "$(dirname "$signers_file")"
  touch "$signers_file"
  if ! grep -qxF "$line" "$signers_file" 2>/dev/null; then
    printf '%s\n' "$line" >> "$signers_file"
  fi
}

# write_git_identity LOCAL_FILE SIGNERS_FILE NAME EMAIL PUB_KEY
write_git_identity() {
  local local_file="$1" signers_file="$2" name="$3" email="$4" pub_key="$5"
  mkdir -p "$(dirname "$local_file")"
  git config -f "$local_file" user.name "$name"
  git config -f "$local_file" user.email "$email"
  if [ -n "$pub_key" ] && [ -f "$pub_key" ]; then
    git config -f "$local_file" user.signingkey "$pub_key"
    append_allowed_signer "$signers_file" "$email" "$pub_key" || true
  fi
}

# ---------------------------------------------------------------- Network Share helpers

network_share_mounted_path() {
  local host="$1" share="${2:-$NETWORK_SHARE_NAME}"
  "$MOUNT_BIN" 2>/dev/null | awk -v host="$host" -v share="$share" '
    {
      # Match //guest@<host>/<share> on <path> or //<host>/<share> on <path>
      pat = "/" host "/" share " on "
      idx = index($0, pat)
      if (idx > 0 && substr($0, 1, 2) == "//") {
        s = substr($0, idx + length(pat))
        sub(/ \(.*/, "", s)
        print s
        exit
      }
    }'
}

network_share_valid_host() {
  local h="$1"
  [ -n "$h" ] || return 1
  case "$h" in
    *[[:space:]]*|*/*|*\\*|*@*) return 1 ;;
  esac
  return 0
}

# setup_network_share: runs on BOTH Home and Pro. Prompts for LAN share IP
# (defaulting to ~/.local/state/dotfiles/network-share-host, never hardcoded in
# repo, skippable), saves it locally, mounts smb://guest:@<IP>/network-share ->
# /Volumes/network-share, and links ~/network-share -> mount point.
setup_network_share() {
  local host_file="$STATE/network-share-host"
  local saved_host="" share_host="" reply="" cancelled=0 mnt="" url="" i
  local share_name="${NETWORK_SHARE_NAME:-network-share}"

  tui_task_start "LAN network-share"
  if skip network-share; then
    tui_task_skip "LAN network-share"
    return 0
  fi

  if [ -s "$host_file" ]; then
    saved_host="$(head -n 1 "$host_file" 2>/dev/null | tr -d '\r\n' || true)"
  fi

  if [ -n "${NETWORK_SHARE_HOST:-}" ]; then
    share_host="$NETWORK_SHARE_HOST"
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    share_host="$saved_host"
  elif [ "${TUI_MODE:-0}" = 1 ]; then
    emit "{\"type\":\"request_prompt\",\"id\":\"network-share-host\",\"title\":\"LAN Network Share (Optional)\",\"subtitle\":\"Enter LAN IP/host for smb://guest:@<IP>/$(json_esc "$share_name") (leave blank or Esc to skip)\",\"fields\":[{\"key\":\"host\",\"label\":\"Share IP or hostname\",\"default\":\"$(json_esc "$saved_host")\"}]}"
    reply="$(tui_reply)" || reply='{"cancelled":true}'
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 0 ]; then
      share_host="$(json_field "$reply" 'print(d.get("values", {}).get("host", "").strip())')"
    fi
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    share_host="$(ask "LAN network-share IP/host (leave blank to skip)" "$saved_host")"
  else
    share_host="$saved_host"
  fi

  if [ -z "$share_host" ]; then
    tui_task_skip "LAN network-share"
    return 0
  fi
  if ! network_share_valid_host "$share_host"; then
    tui_task_warn "LAN network-share" "invalid host '$share_host' (skipped)"
    return 0
  fi

  mkdir -p "$STATE"
  printf '%s\n' "$share_host" > "$host_file"

  url="smb://guest:@${share_host}/${share_name}"
  mnt="$(network_share_mounted_path "$share_host" "$share_name")"
  if [ -z "$mnt" ]; then
    if ! "$NC_BIN" -z -G 2 -w 2 "$share_host" 445 >/dev/null 2>&1; then
      tui_task_warn "LAN network-share" "unreachable at $share_host:445 (saved for later)"
      add_manual_action \
        "Mount LAN network-share when on home network / VPN" \
        "dots-doctor" \
        "Connect to your home Wi-Fi or Lab VPN" \
        "Mount the share in Finder: open $url" \
        "Or re-run install.sh to mount /Volumes/$share_name and link ~/network-share"
      return 0
    fi

    # Mount guest SMB share via AppleScript mount volume (falls back to open).
    if ! NETWORK_SHARE_URL="$url" run_with_timeout 20 "$OSASCRIPT_BIN" -e 'mount volume (system attribute "NETWORK_SHARE_URL")' >/dev/null 2>&1; then
      "$OPEN_BIN" -g "$url" >/dev/null 2>&1 || "$OPEN_BIN" "$url" >/dev/null 2>&1 || true
    fi
    for i in 1 2 3 4 5 6; do
      mnt="$(network_share_mounted_path "$share_host" "$share_name")"
      [ -n "$mnt" ] && break
      if [ -d "$NETWORK_SHARE_MOUNT" ] && [ "$NETWORK_SHARE_MOUNT" != "/" ]; then
        # Fallback if mount output format differs on test host
        mnt="$NETWORK_SHARE_MOUNT"
        break
      fi
      sleep 0.5
    done
  fi

  if [ -n "$mnt" ] && [ -d "$mnt" ]; then
    link "$mnt" "$HOME/network-share"
    tui_task_done "LAN network-share" "~/network-share → $mnt"
  else
    tui_task_warn "LAN network-share" "could not mount $url"
    add_manual_action \
      "Finish mounting LAN network-share" \
      "dots-doctor" \
      "Open Finder -> Go -> Connect to Server (Cmd+K) -> $url" \
      "Then link it: ln -sfn /Volumes/$share_name ~/network-share"
  fi
}

# ---------------------------------------------------------------- Pro Wi-Fi static route

_valid_ipv4() {
  local ip="$1" o1 o2 o3 o4 extra
  [ -n "$ip" ] || return 1
  IFS='.' read -r o1 o2 o3 o4 extra <<<"$ip"
  [ -z "${extra:-}" ] || return 1
  local o
  for o in "${o1:-}" "${o2:-}" "${o3:-}" "${o4:-}"; do
    case "$o" in
      ''|*[!0-9]*) return 1 ;;
    esac
    [ "$o" -ge 0 ] && [ "$o" -le 255 ] || return 1
  done
  return 0
}

# setup_pro_wifi_route: Pro-only persistent macOS Wi-Fi static route via
# `networksetup -setadditionalroutes` (zero hardcoded IPs in Git).
# Reads from env overrides (PRO_ROUTE_*), optional cloud file
# `$CLOUD_ROOT/$SSH_DIR_NAME/wifi-route`, local state
# `~/.local/state/dotfiles/pro-wifi-route`, or interactive prompt.
setup_pro_wifi_route() {
  [ "${PROFILE:-home}" = "pro" ] || return 0
  if skip wifi-route; then
    tui_task_skip "Pro Wi-Fi static route"
    return 0
  fi
  if ! command -v "$NETWORKSETUP_BIN" >/dev/null 2>&1; then
    return 0
  fi

  tui_task_start "Pro Wi-Fi static route"

  local route_file="$STATE/pro-wifi-route"
  local cloud_route=""
  [ -n "${CLOUD_ROOT:-}" ] && cloud_route="$CLOUD_ROOT/$SSH_DIR_NAME/wifi-route"

  local saved_svc="Wi-Fi" saved_net="" saved_mask="" saved_gw=""
  local src_file=""
  if [ -n "$cloud_route" ] && [ -s "$cloud_route" ]; then
    src_file="$cloud_route"
  elif [ -s "$route_file" ]; then
    src_file="$route_file"
  fi
  if [ -n "$src_file" ]; then
    local line f1 f2 f3 f4
    line="$(grep -v '^[[:space:]]*#' "$src_file" 2>/dev/null | grep -v '^[[:space:]]*$' | head -n 1 || true)"
    read -r f1 f2 f3 f4 <<<"$line"
    if [ -n "${f4:-}" ]; then
      saved_svc="$f1"; saved_net="$f2"; saved_mask="$f3"; saved_gw="$f4"
    elif [ -n "${f3:-}" ]; then
      saved_net="$f1"; saved_mask="$f2"; saved_gw="$f3"
    fi
  fi

  local svc="${PRO_ROUTE_SERVICE:-$saved_svc}"
  local net="${PRO_ROUTE_SUBNET:-}"
  local mask="${PRO_ROUTE_MASK:-}"
  local gw="${PRO_ROUTE_GATEWAY:-}"

  if [ -n "$net" ] && [ -n "$mask" ] && [ -n "$gw" ]; then
    :
  elif [ -n "$cloud_route" ] && [ -s "$cloud_route" ] && [ -n "$saved_net" ] && [ -n "$saved_mask" ] && [ -n "$saved_gw" ]; then
    net="$saved_net"; mask="$saved_mask"; gw="$saved_gw"
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    net="$saved_net"; mask="$saved_mask"; gw="$saved_gw"
  elif [ "${TUI_MODE:-0}" = 1 ]; then
    local reply="" cancelled=0
    emit "{\"type\":\"request_prompt\",\"id\":\"pro-wifi-route\",\"title\":\"Pro Wi-Fi Static Route (Optional)\",\"subtitle\":\"Direct LAN route on $(json_esc "$svc") without VPN (leave blank or Esc to skip)\",\"fields\":[{\"key\":\"subnet\",\"label\":\"Destination subnet (e.g. 10.x.0.0)\",\"default\":\"$(json_esc "$saved_net")\"},{\"key\":\"mask\",\"label\":\"Subnet mask (e.g. 255.255.0.0)\",\"default\":\"$(json_esc "${saved_mask:-255.255.0.0}")\"},{\"key\":\"gateway\",\"label\":\"Wi-Fi gateway IP\",\"default\":\"$(json_esc "$saved_gw")\"}]}"
    reply="$(tui_reply)" || reply='{"cancelled":true}'
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 0 ]; then
      net="$(json_field "$reply" 'print(d.get("values", {}).get("subnet", "").strip())')"
      mask="$(json_field "$reply" 'print(d.get("values", {}).get("mask", "").strip())')"
      gw="$(json_field "$reply" 'print(d.get("values", {}).get("gateway", "").strip())')"
    fi
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    net="$(ask "Pro Wi-Fi static route subnet (leave blank to skip)" "$saved_net")"
    if [ -n "$net" ]; then
      mask="$(ask "Subnet mask" "${saved_mask:-255.255.0.0}")"
      gw="$(ask "Wi-Fi gateway IP" "$saved_gw")"
    fi
  else
    net="$saved_net"; mask="$saved_mask"; gw="$saved_gw"
  fi

  if [ -z "$net" ] || [ -z "$gw" ]; then
    tui_task_skip "Pro Wi-Fi static route"
    return 0
  fi
  [ -n "$mask" ] || mask="255.255.0.0"
  if ! _valid_ipv4 "$net" || ! _valid_ipv4 "$mask" || ! _valid_ipv4 "$gw"; then
    tui_task_warn "Pro Wi-Fi static route" "invalid IPv4 route '$net $mask $gw' (skipped)"
    return 0
  fi

  mkdir -p "$STATE"
  printf '%s %s %s %s\n' "$svc" "$net" "$mask" "$gw" > "$route_file"

  local existing_out="" already=0
  local route_args=() r_net r_mask r_gw
  existing_out="$("$NETWORKSETUP_BIN" -getadditionalroutes "$svc" 2>/dev/null || true)"
  while read -r r_net r_mask r_gw _; do
    _valid_ipv4 "${r_net:-}" && _valid_ipv4 "${r_mask:-}" && _valid_ipv4 "${r_gw:-}" || continue
    if [ "$r_net" = "$net" ] && [ "$r_mask" = "$mask" ] && [ "$r_gw" = "$gw" ]; then
      already=1
    fi
    route_args+=("$r_net" "$r_mask" "$r_gw")
  done <<<"$existing_out"

  if [ "$already" = 1 ]; then
    tui_task_done "Pro Wi-Fi static route" "$net/$mask via $gw (already configured)"
    return 0
  fi

  route_args+=("$net" "$mask" "$gw")
  local rc=1
  if "$SUDO_BIN" -n true 2>/dev/null; then
    "$SUDO_BIN" "$NETWORKSETUP_BIN" -setadditionalroutes "$svc" "${route_args[@]}" >/dev/null 2>&1 && rc=0 || rc=$?
  elif _has_tui_askpass; then
    "$SUDO_BIN" -A "$NETWORKSETUP_BIN" -setadditionalroutes "$svc" "${route_args[@]}" >/dev/null 2>&1 && rc=0 || rc=$?
  elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    with_tty "Configure Wi-Fi static route (administrator password required)" \
      "$SUDO_BIN" "$NETWORKSETUP_BIN" -setadditionalroutes "$svc" "${route_args[@]}" && rc=0 || rc=$?
  fi

  if [ "$rc" -eq 0 ]; then
    tui_task_done "Pro Wi-Fi static route" "$net/$mask via $gw on $svc"
  else
    tui_task_warn "Pro Wi-Fi static route" "requires sudo (saved for manual apply)"
    add_manual_action \
      "Add persistent Pro Wi-Fi static route" \
      "networksetup -getadditionalroutes \"$svc\"" \
      "sudo networksetup -setadditionalroutes \"$svc\" $net $mask $gw"
  fi
}

# ---------------------------------------------------------------- Home Lab CLI helpers

resolve_home_lab_repo() {
  local candidates=()
  if [ -n "${HOME_LAB_REPO:-}" ]; then
    candidates+=("$HOME_LAB_REPO")
  else
    candidates+=(
      "$(dirname "$DOTFILES")/home-lab"
      "$HOME/Developer/home-lab"
    )
  fi
  local candidate=""
  for candidate in "${candidates[@]}"; do
    if [ -x "$candidate/cli/install.sh" ] || [ -f "$candidate/cli/install.sh" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

resolve_home_lab_clone_url() {
  if [ -n "${HOME_LAB_REPO_URL:-}" ]; then
    printf '%s' "$HOME_LAB_REPO_URL"
    return 0
  fi
  local origin=""
  origin="$(git -C "$DOTFILES" remote get-url origin 2>/dev/null || true)"
  if [ -n "$origin" ]; then
    case "$origin" in
      */dotfiles.git) printf '%s' "${origin%/dotfiles.git}/home-lab.git"; return 0 ;;
      */dotfiles)     printf '%s' "${origin%/dotfiles}/home-lab"; return 0 ;;
    esac
  fi
  printf '%s' "https://github.com/gmarques-x/home-lab.git"
}

# setup_home_lab_cli [ALLOW_CLONE]: link home-lab-cli & home-lab-web into ~/.local/bin
# from the companion ~/Developer/home-lab repo (cloning it when ALLOW_CLONE=1).
setup_home_lab_cli() {
  local allow_clone="${1:-0}"
  if skip home-lab-cli; then
    tui_task_skip "Home Lab CLI (home-lab-cli & home-lab-web)"
    return 0
  fi

  local home_lab_repo=""
  if home_lab_repo="$(resolve_home_lab_repo 2>/dev/null)"; then
    tui_task_start "Home Lab CLI (home-lab-cli & home-lab-web)"
    if bash "$home_lab_repo/cli/install.sh" >/dev/null 2>&1; then
      tui_task_done "Home Lab CLI (home-lab-cli & home-lab-web)" "~/.local/bin"
    else
      tui_task_warn "Home Lab CLI (home-lab-cli & home-lab-web)" "cli/install.sh failed"
    fi
    return 0
  fi

  [ "$allow_clone" = 1 ] || return 0
  if [ "${DOTFILES_SKIP_HOME_LAB_CLONE:-0}" = 1 ]; then
    tui_task_skip "Home Lab CLI (home-lab-cli & home-lab-web)"
    return 0
  fi

  tui_task_start "Home Lab CLI (home-lab-cli & home-lab-web)"
  if ! command -v git >/dev/null 2>&1; then
    tui_task_warn "Home Lab CLI (home-lab-cli & home-lab-web)" "git unavailable"
    return 0
  fi

  local clone_url="" clone_dest=""
  clone_url="$(resolve_home_lab_clone_url)"
  clone_dest="${HOME_LAB_REPO:-$HOME/Developer/home-lab}"
  tui_detail "Cloning $clone_url → $(pretty "$clone_dest")"
  if [ ! -e "$clone_dest" ] && mkdir -p "$(dirname "$clone_dest")" && \
     git clone --depth 1 "$clone_url" "$clone_dest" >/dev/null 2>&1 && \
     [ -f "$clone_dest/cli/install.sh" ] && \
     bash "$clone_dest/cli/install.sh" >/dev/null 2>&1; then
    tui_task_done "Home Lab CLI (home-lab-cli & home-lab-web)" "cloned & installed"
  else
    tui_task_warn "Home Lab CLI (home-lab-cli & home-lab-web)" "could not clone $clone_url"
    add_manual_action \
      "Install home-lab-cli & home-lab-web" \
      "dots-doctor" \
      "Ensure this GitHub account has access to $clone_url" \
      "Run: git clone $clone_url ~/Developer/home-lab && bash ~/Developer/home-lab/cli/install.sh"
  fi
}

# ---------------------------------------------------------------- Pulse start page helpers

PULSE_SETUP_DONE=0

resolve_pulse_repo() {
  local candidates=()
  if [ -n "${PULSE_REPO:-}" ]; then
    candidates+=("$PULSE_REPO")
  else
    candidates+=(
      "$HOME/Developer/pulse"
      "$(dirname "$DOTFILES")/pulse"
    )
  fi
  local candidate=""
  for candidate in "${candidates[@]}"; do
    if [ -x "$candidate/install.sh" ] || [ -f "$candidate/install.sh" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

resolve_pulse_clone_url() {
  if [ -n "${PULSE_REPO_URL:-}" ]; then
    printf '%s' "$PULSE_REPO_URL"
    return 0
  fi
  local origin=""
  origin="$(git -C "$DOTFILES" remote get-url origin 2>/dev/null || true)"
  if [ -n "$origin" ]; then
    case "$origin" in
      */dotfiles.git) printf '%s' "${origin%/dotfiles.git}/pulse.git"; return 0 ;;
      */dotfiles)     printf '%s' "${origin%/dotfiles}/pulse"; return 0 ;;
    esac
  fi
  printf '%s' "https://github.com/gmarques-x/pulse.git"
}

# setup_pulse [ALLOW_CLONE]: install Pulse LaunchAgent, Chrome homepage, and dotfiles hooks
# from the companion ~/Developer/pulse repo (cloning it when ALLOW_CLONE=1).
setup_pulse() {
  local allow_clone="${1:-0}"
  [ "${PULSE_SETUP_DONE:-0}" = 1 ] && return 0

  if skip pulse; then
    tui_task_skip "Pulse browser start page"
    PULSE_SETUP_DONE=1
    return 0
  fi

  local pulse_repo=""
  if pulse_repo="$(resolve_pulse_repo 2>/dev/null)"; then
    tui_task_start "Pulse browser start page"
    if bash "$pulse_repo/install.sh" --non-interactive --plain >/dev/null 2>&1; then
      PULSE_SETUP_DONE=1
      tui_task_done "Pulse browser start page" "127.0.0.1:8765 + Chrome"
    else
      tui_task_warn "Pulse browser start page" "install.sh failed"
    fi
    return 0
  fi

  [ "$allow_clone" = 1 ] || return 0
  if [ "${DOTFILES_SKIP_PULSE_CLONE:-0}" = 1 ]; then
    tui_task_skip "Pulse browser start page"
    return 0
  fi

  tui_task_start "Pulse browser start page"
  if ! command -v git >/dev/null 2>&1; then
    tui_task_warn "Pulse browser start page" "git unavailable"
    return 0
  fi

  local clone_url="" clone_dest=""
  clone_url="$(resolve_pulse_clone_url)"
  clone_dest="${PULSE_REPO:-$HOME/Developer/pulse}"
  tui_detail "Cloning $clone_url → $(pretty "$clone_dest")"
  if [ ! -e "$clone_dest" ] && mkdir -p "$(dirname "$clone_dest")" && \
     git clone --depth 1 "$clone_url" "$clone_dest" >/dev/null 2>&1 && \
     [ -f "$clone_dest/install.sh" ] && \
     bash "$clone_dest/install.sh" --non-interactive --plain >/dev/null 2>&1; then
    PULSE_SETUP_DONE=1
    tui_task_done "Pulse browser start page" "cloned & installed"
  else
    tui_task_warn "Pulse browser start page" "could not clone $clone_url"
    add_manual_action \
      "Install Pulse browser start page" \
      "dots-doctor" \
      "Ensure this GitHub account has access to $clone_url" \
      "Run: git clone $clone_url ~/Developer/pulse && bash ~/Developer/pulse/install.sh"
  fi
}

# Stop here when sourced by fixture tests.
if [ "${DOTFILES_LIB_ONLY:-0}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi

# ---------------------------------------------------------------- preflight

[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS"
[ "$(id -u)" -ne 0 ] || die "run this as yourself, not with sudo"

emit_init
if [ "$TUI_MODE" = 0 ]; then
  printf '%sdotfiles%s  %s\n' "$B" "$N" "$(pretty "$DOTFILES")"
fi

# ---------------------------------------------------------------- 0. Profile

step "Profile"
load_saved_profile || true
prev_profile="$PROFILE"

if skip profile; then
  if [ -z "$PROFILE" ]; then
    PROFILE="home"
    CLOUD_PROVIDER="gdrive"
  fi
  skipped
else
  tui_task_start "Setup profile"
  if [ -n "${DOTFILES_PROFILE:-}" ]; then
    PROFILE="$(normalize_profile "$DOTFILES_PROFILE")" || die "Invalid DOTFILES_PROFILE '$DOTFILES_PROFILE' (expected: home or pro)"
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    [ -n "$PROFILE" ] || PROFILE="home"
  elif [ "$TUI_MODE" = 1 ]; then
    emit '{"type":"request_select","id":"profile-select","title":"Choose MacBook Setup Profile","subtitle":"Select Home Setup (personal + Google Drive Mirror) or Pro Setup (work + OneDrive + Work GitHub)","options":["Home Setup — Personal MacBook + Google Drive Mirror","Pro Setup — Work MacBook Pro + OneDrive + Work GitHub"]}'
    reply="$(tui_reply)" || die "Profile selection cancelled"
    p_idx="$(json_field "$reply" 'print(int(d.get("index", 0)))')"
    if [ "$p_idx" = "1" ]; then PROFILE="pro"; else PROFILE="home"; fi
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    info "Choose setup profile:"
    info "  1  Home Setup (Personal MacBook + Google Drive Mirror)"
    info "  2  Pro Setup  (Work MacBook Pro + OneDrive + Work GitHub)"
    p_def=1
    [ "$PROFILE" = "pro" ] && p_def=2
    case "$(ask "Profile [1/2]" "$p_def")" in
      2|pro|Pro|PRO) PROFILE="pro" ;;
      *) PROFILE="home" ;;
    esac
  else
    [ -n "$PROFILE" ] || PROFILE="home"
  fi

  if [ "$PROFILE" = "pro" ]; then
    CLOUD_PROVIDER="onedrive"
  else
    CLOUD_PROVIDER="gdrive"
  fi
  # Reset stale CLOUD_ROOT when switching profiles
  if [ -n "$prev_profile" ] && [ "$prev_profile" != "$PROFILE" ]; then
    CLOUD_ROOT=""
  fi
  write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT" || die "could not write $PROFILE_FILE"
  tui_task_done "Setup profile" "$PROFILE ($CLOUD_PROVIDER)"
fi

# ---------------------------------------------------------------- 1. Homebrew

step "Command Line Tools & Homebrew"
tui_task_start "Command Line Tools"
clt
tui_task_done "Command Line Tools" "installed"

tui_task_start "Homebrew"
if [ -x /opt/homebrew/bin/brew ]; then
  BREW=/opt/homebrew/bin/brew
elif [ -x /usr/local/bin/brew ]; then
  BREW=/usr/local/bin/brew
else
  BREW=""
fi
if [ -n "$BREW" ]; then
  tui_task_done "Homebrew" "ready"
else
  info "Installing Homebrew (it asks for your Mac password and installs the Command Line Tools)."
  hb_tmp="$(mktemp)" || die "Could not create temporary file for Homebrew installer"
  if ! curl --connect-timeout 15 --max-time 60 -fsSL \
      https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$hb_tmp" || [ ! -s "$hb_tmp" ]; then
    rm -f "$hb_tmp"
    die "Could not download Homebrew installer"
  fi
  hb_rc=0
  with_tty "Homebrew installation (password required)" /bin/bash "$hb_tmp" || hb_rc=$?
  rm -f "$hb_tmp"
  [ "$hb_rc" -eq 0 ] || die "Homebrew install failed"
  if [ -x /opt/homebrew/bin/brew ]; then BREW=/opt/homebrew/bin/brew; else BREW=/usr/local/bin/brew; fi
  [ -x "$BREW" ] || die "Homebrew binary not found after installation"
  tui_task_done "Homebrew" "installed"
fi
eval "$("$BREW" shellenv)"

# ---------------------------------------------------------------- 2. Cloud Storage

step "Cloud Storage"
if skip cloud; then
  skipped
elif [ "$PROFILE" = "home" ]; then
  tui_task_start "Google Drive app"
  if [ -d "/Applications/Google Drive.app" ]; then
    tui_task_done "Google Drive app" "installed"
  else
    gd_brew_cmd=install
    "$BREW" list --cask google-drive >/dev/null 2>&1 && gd_brew_cmd=reinstall
    run_brew_interactive "Installing Google Drive (administrator password required)" \
      "$gd_brew_cmd" --cask google-drive || die "could not install Google Drive"
    tui_task_done "Google Drive app" "installed"
  fi

  tui_task_start "Google Drive preferences"
  "$DEFAULTS_BIN" write com.google.drivefs.settings AutoStartOnLogin -bool true 2>/dev/null || true
  "$DEFAULTS_BIN" write com.google.drivefs.settings PromptToBackupDevices -bool false 2>/dev/null || true
  tui_task_done "Google Drive preferences" "AutoStartOnLogin=true"

  tui_task_start "Google Drive Mirror Files folder"
  if detected_gd="$(detect_gdrive_mirror)"; then
    CLOUD_ROOT="$detected_gd"
    write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT"
    tui_task_done "Google Drive Mirror Files folder" "$(pretty "$CLOUD_ROOT")"
  else
    "$OPEN_BIN" -a "Google Drive" >/dev/null 2>&1 || warn "could not open Google Drive; open it from Applications"
    if [ "$TUI_MODE" = 1 ]; then
      while :; do
        emit '{"type":"request_manual","id":"gdrive-mirror","title":"Manual Step — Google Drive Mirror Files","subtitle":"Google Drive cannot force Mirror mode from CLI before sign-in","steps":["Sign in to Google Drive in the window that just opened","Open Settings -> Preferences -> Google Drive -> Mirror files","Confirm local folder (e.g. ~/My Drive) and wait for dot-ssh to appear"],"continue_label":"Verify & Continue","skip_label":"Skip for now"}'
        reply="$(tui_reply)" || reply='{"skipped":true}'
        gd_skip="$(json_field "$reply" 'print(1 if d.get("skipped") or d.get("cancelled") else 0)')"
        if [ "$gd_skip" = 1 ]; then
          tui_task_warn "Google Drive Mirror Files folder" "skipped; ~/.ssh stays local until configured"
          add_manual_action \
            "Enable Google Drive Mirror Files" \
            "dots-doctor" \
            "Open Google Drive -> Settings -> Preferences -> Google Drive -> Mirror files (e.g. ~/My Drive)" \
            "Re-run install.sh to link ~/.ssh -> ~/My Drive/dot-ssh"
          break
        fi
        if detected_gd="$(detect_gdrive_mirror)"; then
          CLOUD_ROOT="$detected_gd"
          write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT"
          tui_task_done "Google Drive Mirror Files folder" "$(pretty "$CLOUD_ROOT")"
          break
        fi
        if [ -n "$(gdrive_stream_folders)" ]; then
          warn "Detected Google Drive Stream-only stub ($(pretty "$(gdrive_stream_folders | head -1)")). Switch from Stream files -> Mirror files (e.g. ~/My Drive) so ~/.ssh gets real APFS chmod 600 permissions."
        else
          warn "No local APFS ~/My Drive folder found yet. Finish enabling Mirror files in Google Drive Preferences, or click Skip for now."
        fi
      done
    elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
      warn "skipped (non-interactive); Google Drive Mirror folder not detected yet"
    else
      info "Google Drive is opening. Please complete:"
      info "  1. Sign in to Google Drive"
      info "  2. Open Settings -> Preferences -> Google Drive -> Mirror files"
      info "  3. Confirm local folder (e.g. ~/My Drive) and wait for $SSH_DIR_NAME"
      while :; do
        pause "Press Return to verify ~/My Drive (or type skip):"
        case "$REPLY" in
          skip|SKIP|Skip)
            warn "skipped; ~/.ssh stays local until Google Drive Mirror is enabled"
            add_manual_action \
              "Enable Google Drive Mirror Files" \
              "dots-doctor" \
              "Open Google Drive -> Settings -> Preferences -> Google Drive -> Mirror files (e.g. ~/My Drive)" \
              "Re-run install.sh to link ~/.ssh -> ~/My Drive/dot-ssh"
            break ;;
        esac
        if detected_gd="$(detect_gdrive_mirror)"; then
          CLOUD_ROOT="$detected_gd"
          write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT"
          ok "Verified local APFS Mirror folder: $(pretty "$CLOUD_ROOT")"
          break
        fi
        if [ -n "$(gdrive_stream_folders)" ]; then
          warn "Stream-only folder found at $(pretty "$(gdrive_stream_folders | head -1)"). Switch Google Drive to Mirror files (~/My Drive) — Stream stubs cannot hold APFS chmod 600 SSH keys."
        else
          warn "No real local ~/My Drive folder found yet; give it a moment or type skip"
        fi
      done
    fi
  fi
else
  # Pro Setup: skip installing Google Drive & OneDrive; detect existing OneDrive
  tui_task_start "Detecting existing OneDrive folder (Pro)"
  if [ -n "$CLOUD_ROOT" ] && [ -d "$CLOUD_ROOT" ]; then
    write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT"
    tui_task_done "Detecting existing OneDrive folder (Pro)" "$(pretty "$CLOUD_ROOT")"
  elif pick_onedrive; then
    write_profile "$PROFILE" "$CLOUD_PROVIDER" "$CLOUD_ROOT"
    tui_task_done "Detecting existing OneDrive folder (Pro)" "$(pretty "$CLOUD_ROOT")"
  else
    tui_task_warn "Detecting existing OneDrive folder (Pro)" "no ~/Library/CloudStorage/OneDrive* found"
    add_manual_action \
      "Sign in to work OneDrive" \
      "dots-doctor" \
      "Open pre-installed OneDrive and sign in with your work account" \
      "Once ~/Library/CloudStorage/OneDrive* appears, re-run install.sh to link ~/.ssh"
  fi
fi

# ---------------------------------------------------------------- 3. Apps and tools

step "Apps & Command-Line Tools"
PACKAGES_CHOICE="$STATE/packages"
APPS_CHOICE="$STATE/apps"

load_saved_packages() {
  if [ -f "$PACKAGES_CHOICE" ]; then
    cat "$PACKAGES_CHOICE"
  elif [ -f "$APPS_CHOICE" ]; then
    cat "$APPS_CHOICE"
    _brewfile_tokens "$DOTFILES/Brewfile"
  else
    default_selected_tokens_for_profile "$PROFILE"
  fi
}

pick_apps() {
  local lines name desc i=0 binds="start:" legacy_cli=""
  lines="$(
    _brewfile_entries "$DOTFILES/Brewfile.apps"
    _brewfile_entries "$DOTFILES/Brewfile"
  )"
  if [ ! -f "$PACKAGES_CHOICE" ] && [ -f "$APPS_CHOICE" ]; then
    legacy_cli="$(_brewfile_tokens "$DOTFILES/Brewfile")"
  fi
  local filtered_lines=""
  while IFS=$'\t' read -r name desc; do
    [ -n "$name" ] || continue
    is_excluded_for_profile "$name" "$PROFILE" && continue
    filtered_lines="${filtered_lines}${name}"$'\t'"${desc}"$'\n'
    i=$((i + 1))
    if [ -f "$PACKAGES_CHOICE" ]; then
      if grep -qx "$name" "$PACKAGES_CHOICE"; then binds="${binds}pos($i)+toggle+"; fi
    elif [ -f "$APPS_CHOICE" ]; then
      if grep -qx "$name" "$APPS_CHOICE" || printf '%s\n' "$legacy_cli" | grep -qx "$name"; then
        binds="${binds}pos($i)+toggle+"
      fi
    else
      if ! is_default_unmarked_for_profile "$name" "$PROFILE"; then
        binds="${binds}pos($i)+toggle+"
      fi
    fi
  done <<<"$lines"
  printf '%s' "$filtered_lines" | fzf --multi --no-sort --cycle --layout reverse --height '~100%' \
    --delimiter '\t' --with-nth 2 --prompt '  apps & tools ❯ ' --marker '✓' --pointer '▸' \
    --header $'  space: mark or unmark · ctrl-a: mark all · return: install the marked ones\n' \
    --bind 'space:toggle+down' --bind 'ctrl-a:select-all' --bind "${binds}first" \
    --bind 'enter:become([ "$FZF_SELECT_COUNT" -gt 0 ] && cat {+f} || true)' \
    | cut -f1
}

if skip brew; then
  skipped
else
  tui_task_start "Choosing apps & tools"
  if [ "$TUI_MODE" = 1 ]; then
    items_json="$(build_checklist_items_json "$PROFILE" "$PACKAGES_CHOICE")"
    emit "{\"type\":\"request_checklist\",\"id\":\"apps\",\"title\":\"Apps & Tools to Install ($PROFILE)\",\"subtitle\":\"Space toggles · / filters · Enter installs (saved for dots-sync)\",\"items\":$items_json}"
    reply="$(tui_reply)" || die "App & tool picker cancelled"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 1 ]; then
      chosen="$(load_saved_packages)"
      tui_task_done "Choosing apps & tools" "kept previous selection"
    else
      chosen="$(json_field "$reply" 'print("\n".join(d.get("selected", d.get("chosen", []))))')"
      mkdir -p "$STATE"
      if [ -n "$chosen" ]; then
        printf '%s\n' "$chosen" > "$PACKAGES_CHOICE"
      else
        : > "$PACKAGES_CHOICE"
      fi
      chosen_count="$(printf '%s\n' "$chosen" | grep -c . || true)"
      tui_task_done "Choosing apps & tools" "$chosen_count selected"
    fi
  elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && command -v fzf >/dev/null && [ -r /dev/tty ]; then
    if chosen="$(pick_apps)"; then
      mkdir -p "$STATE"
      if [ -n "$chosen" ]; then
        printf '%s\n' "$chosen" > "$PACKAGES_CHOICE"
      else
        : > "$PACKAGES_CHOICE"
      fi
      chosen_count="$(printf '%s\n' "$chosen" | grep -c . || true)"
      tui_task_done "Choosing apps & tools" "$chosen_count selected"
    else
      chosen="$(load_saved_packages)"
      tui_task_done "Choosing apps & tools" "kept previous choice"
    fi
  else
    chosen="$(load_saved_packages)"
    tui_task_done "Choosing apps & tools" "saved choice"
  fi
  has_app() { printf '%s\n' "$chosen" | grep -qx "$1"; }

  # Selected CLI tools & fonts (Brewfile)
  tui_task_start "CLI tools & fonts (Brewfile)"
  cli_brewfile="$STATE/Brewfile.chosen"
  mkdir -p "$STATE"; : > "$cli_brewfile"
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    _brewfile_match_line "$DOTFILES/Brewfile" "$pkg" >> "$cli_brewfile"
  done <<<"$chosen"
  if [ ! -s "$cli_brewfile" ]; then
    tui_task_skip "CLI tools & fonts (Brewfile)"
  elif "$BREW" bundle check --file="$cli_brewfile" >/dev/null 2>&1; then
    tui_task_done "CLI tools & fonts (Brewfile)" "all installed"
  else
    cli_bundle_rc=0
    installed_cli_casks="$("$BREW" list --cask 2>/dev/null || true)"
    cli_uninstalled_casks=()
    while IFS= read -r ctok; do
      [ -n "$ctok" ] || continue
      if ! printf '%s\n' "$installed_cli_casks" | grep -qx "$ctok"; then
        cli_uninstalled_casks+=("$ctok")
      fi
    done < <(awk '/^[[:space:]]*cask[[:space:]]+"/{s=$0; sub(/^[[:space:]]*cask[[:space:]]+"/,"",s); sub(/".*$/,"",s); if (s!="") print s}' "$cli_brewfile")

    cli_sudo_casks=()
    if [ "${#cli_uninstalled_casks[@]}" -gt 0 ]; then
      while IFS= read -r stok; do
        [ -n "$stok" ] && cli_sudo_casks+=("$stok")
      done < <(_casks_needing_sudo "${cli_uninstalled_casks[@]}")
    fi

    if [ "${#cli_sudo_casks[@]}" -gt 0 ]; then
      cli_regular_brewfile="$STATE/Brewfile.chosen.regular"
      : > "$cli_regular_brewfile"
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        skip_line=0
        for stok in "${cli_sudo_casks[@]}"; do
          case "$line" in
            *"cask \"$stok\""*) skip_line=1; break ;;
          esac
        done
        [ "$skip_line" = 0 ] && printf '%s\n' "$line" >> "$cli_regular_brewfile"
      done < "$cli_brewfile"
      if [ -s "$cli_regular_brewfile" ] && ! "$BREW" bundle check --file="$cli_regular_brewfile" >/dev/null 2>&1; then
        "$BREW" bundle --file="$cli_regular_brewfile" || cli_bundle_rc=$?
      fi
      run_brew_interactive "Installing system fonts & packages (${cli_sudo_casks[*]})" \
        install --cask "${cli_sudo_casks[@]}" || cli_bundle_rc=$?
    else
      "$BREW" bundle --file="$cli_brewfile" || cli_bundle_rc=$?
    fi

    if [ "$cli_bundle_rc" -eq 0 ]; then
      tui_task_done "CLI tools & fonts (Brewfile)" "installed"
    else
      tui_task_warn "CLI tools & fonts (Brewfile)" "some items failed"
    fi
  fi

  # Selected GUI apps & agent CLIs (Brewfile.apps)
  app_catalog_tokens="$(_brewfile_tokens "$DOTFILES/Brewfile.apps")"
  chosen_apps=""
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    is_excluded_for_profile "$pkg" "$PROFILE" && continue
    if printf '%s\n' "$app_catalog_tokens" | grep -qx "$pkg"; then
      chosen_apps="${chosen_apps}${pkg}"$'\n'
    fi
  done <<<"$chosen"

  if [ -z "$(printf '%s' "$chosen_apps" | tr -d '[:space:]')" ]; then
    info "No apps chosen"
  else
    if has_app steam && [ "$(uname -m)" = arm64 ] && ! arch -x86_64 /usr/bin/true 2>/dev/null; then
      tui_task_start "Rosetta (for Steam)"
      if sudo -n true 2>/dev/null; then
        sudo softwareupdate --install-rosetta --agree-to-license >/dev/null \
          && tui_task_done "Rosetta (for Steam)" || tui_task_warn "Rosetta (for Steam)" "Steam won't open without it"
      elif _has_tui_askpass; then
        sudo -A softwareupdate --install-rosetta --agree-to-license >/dev/null \
          && tui_task_done "Rosetta (for Steam)" || tui_task_warn "Rosetta (for Steam)" "Steam won't open without it"
      elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
        with_tty "Rosetta installation for Steam (password required)" \
          sudo softwareupdate --install-rosetta --agree-to-license >/dev/null \
          && tui_task_done "Rosetta (for Steam)" || tui_task_warn "Rosetta (for Steam)" "Steam won't open without it"
      else
        tui_task_warn "Rosetta (for Steam)" "needs administrator password (skipped non-interactively)"
      fi
    fi

    tui_task_start "Installing selected apps"
    installed_casks="$("$BREW" list --cask 2>/dev/null || true)"
    to_query=()
    while IFS= read -r cask; do
      [ -n "$cask" ] || continue
      if ! printf '%s\n' "$installed_casks" | grep -qx "$cask"; then
        to_query+=("$cask")
      fi
    done <<<"$chosen_apps"

    cask_apps=""
    cask_info_ok=1
    if [ "${#to_query[@]}" -gt 0 ]; then
      if ! cask_apps="$("$BREW" info --cask --json=v2 "${to_query[@]}" 2>/dev/null | python3 -B -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for c in data.get("casks", []):
    tok = c.get("token") or ""
    app = ""
    needs_sudo = 0
    for art in c.get("artifacts", []):
        if isinstance(art, dict):
            if any(k in art for k in ("pkg", "installer", "preflight", "postflight")):
                needs_sudo = 1
            if not app and isinstance(art.get("app"), list):
                for item in art["app"]:
                    if isinstance(item, str) and item.endswith(".app"):
                        app = item
                        break
    if tok and (app or needs_sudo):
        print(f"{tok}\t{app}\t{needs_sudo}")
' 2>/dev/null)"; then
        cask_apps=""
        cask_info_ok=0
      fi
    fi

    apps_brewfile="$STATE/Brewfile.apps.chosen"
    sudo_apps=()
    mkdir -p "$STATE"; : > "$apps_brewfile"
    while IFS= read -r cask; do
      [ -n "$cask" ] || continue
      app="$(printf '%s\n' "$cask_apps" | awk -F '\t' -v c="$cask" '$1 == c { print $2; exit }')"
      needs_sudo="$(printf '%s\n' "$cask_apps" | awk -F '\t' -v c="$cask" '$1 == c { print $3; exit }')"
      if [ -n "$app" ] && [ -d "/Applications/$app" ] && ! printf '%s\n' "$installed_casks" | grep -qx "$cask"; then
        info "${DIM}${app%.app} is already installed outside Homebrew; leaving it as it is${N}"
        continue
      fi
      if { [ "$needs_sudo" = 1 ] || _known_sudo_cask "$cask"; } && ! printf '%s\n' "$installed_casks" | grep -qx "$cask"; then
        sudo_apps+=("$cask")
        continue
      fi
      _brewfile_match_line "$DOTFILES/Brewfile.apps" "$cask" >> "$apps_brewfile"
    done <<<"$chosen_apps"

    need_regular_apps=0
    if [ -s "$apps_brewfile" ] && ! "$BREW" bundle check --file="$apps_brewfile" >/dev/null 2>&1; then
      need_regular_apps=1
    fi
    if [ "$need_regular_apps" = 0 ] && [ "${#sudo_apps[@]}" -eq 0 ]; then
      tui_task_done "Installing selected apps" "all ready"
    else
      apps_rc=0
      if [ "$need_regular_apps" = 1 ]; then
        if [ "$cask_info_ok" = 1 ]; then
          "$BREW" bundle --file="$apps_brewfile" || apps_rc=$?
        else
          run_brew_interactive "Installing selected apps" bundle --file="$apps_brewfile" || apps_rc=$?
        fi
      fi
      if [ "${#sudo_apps[@]}" -gt 0 ]; then
        run_brew_interactive "Installing apps requiring administrator password (${sudo_apps[*]})" \
          install --cask "${sudo_apps[@]}" || apps_rc=$?
      fi
      if [ "$apps_rc" -eq 0 ]; then
        tui_task_done "Installing selected apps" "installed"
      else
        tui_task_warn "Installing selected apps" "some apps failed"
      fi
    fi
  fi

  if has_app google-chrome && [ -d "/Applications/Google Chrome.app" ] && command -v defaultbrowser >/dev/null; then
    if defaultbrowser 2>/dev/null | grep -q '^\* chrome$'; then
      ok "Chrome is the default browser"
    else
      defaultbrowser chrome >/dev/null 2>&1 && info "Choose \"Use Chrome\" in the dialog to make it the default browser." \
        || warn "could not make Chrome the default browser"
    fi
  fi

  if has_app mailspring && [ -d "/Applications/Mailspring.app" ] && command -v python3 >/dev/null; then
    mailto_status="$(python3 - <<'PY' 2>/dev/null || true
import ctypes
cs = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
cf.CFStringCreateWithCString.restype = ctypes.c_void_p
cf.CFStringGetCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_long, ctypes.c_uint32]
cf.CFStringGetCString.restype = ctypes.c_bool
cf.CFRelease.argtypes = [ctypes.c_void_p]
cs.LSCopyDefaultHandlerForURLScheme.argtypes = [ctypes.c_void_p]
cs.LSCopyDefaultHandlerForURLScheme.restype = ctypes.c_void_p
cs.LSSetDefaultHandlerForURLScheme.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
cs.LSSetDefaultHandlerForURLScheme.restype = ctypes.c_int32
enc = 0x08000100
target = "com.mailspring.mailspring"
scheme = cf.CFStringCreateWithCString(None, b"mailto", enc)
cur_ref = cs.LSCopyDefaultHandlerForURLScheme(scheme)
cur = ""
if cur_ref:
    buf = ctypes.create_string_buffer(256)
    if cf.CFStringGetCString(cur_ref, buf, 256, enc):
        cur = buf.value.decode("utf-8", errors="ignore").lower()
    cf.CFRelease(cur_ref)
if cur == target:
    print("already")
else:
    bid = cf.CFStringCreateWithCString(None, target.encode("utf-8"), enc)
    rc = cs.LSSetDefaultHandlerForURLScheme(scheme, bid)
    cf.CFRelease(bid)
    print("set" if rc == 0 else f"err:{rc}")
cf.CFRelease(scheme)
PY
)"
    case "$mailto_status" in
      already) ok "Mailspring is the default mail client" ;;
      set)     ok "Mailspring set as the default mail client" ;;
      *)       warn "could not make Mailspring the default mail client" ;;
    esac
  fi

  if has_app blender && [ -d "/Applications/Blender.app" ]; then
    if ! command -v uvx >/dev/null && ! "$BREW" list --formula uv >/dev/null 2>&1; then
      tui_task_start "Installing uv (for Blender MCP)"
      if "$BREW" install uv; then
        tui_task_done "Installing uv (for Blender MCP)"
      else
        tui_task_warn "Installing uv (for Blender MCP)" "failed"
      fi
    fi
    declare -F apply_blender_mcp_config >/dev/null 2>&1 || . "$DOTFILES/macos/app-configs.sh"
    apply_blender_mcp_config
    apply_blender_mcp_addon
  fi

  tui_task_start "Cleaning Homebrew download cache"
  if "$BREW" cleanup --prune=all >/dev/null 2>&1; then
    tui_task_done "Cleaning Homebrew download cache" "done"
  else
    tui_task_warn "Cleaning Homebrew download cache" "partial"
  fi
fi

# ---------------------------------------------------------------- 4. Folders, Configs & Network Share

step "Folders, Configs & Network Share"
if skip configs; then
  skipped
else
  tui_task_start "XDG folders, ~/Developer & bonding hook dirs"
  mkdir -p "$CONFIG" "$CACHE" "$DATA" "$XSTATE" "$HOME/.local/bin" "$HOME/Developer" \
           "$CONFIG/dotfiles/theme.d" "$CONFIG/dotfiles/doctor.d"
  touch "$HOME/.hushlogin"
  tui_task_done "XDG folders, ~/Developer & bonding hook dirs"

  tui_task_start "Linking dotfiles into ~/.config"
  link "$DOTFILES/zsh/.zshenv"  "$HOME/.zshenv"
  for tool in zsh ghostty starship eza bat yazi fastfetch atuin htop glow lazygit nvim vim wget trippy rectangle hyperkey; do
    link "$DOTFILES/$tool" "$CONFIG/$tool"
  done
  setup_git_config_dir
  link "$DOTFILES/vscode/settings.json" "$HOME/Library/Application Support/Code/User/settings.json"
  link "$DOTFILES/bin/theme"            "$HOME/.local/bin/theme"
  link "$DOTFILES/bin/dots-sync"        "$HOME/.local/bin/dots-sync"
  link "$DOTFILES/bin/dots-doctor"      "$HOME/.local/bin/dots-doctor"
  link "$DOTFILES/bin/agy-statusline.py" "$HOME/.local/bin/agy-statusline"
  for f in starship.toml starship-plain.toml; do
    if [ -L "$CONFIG/$f" ]; then backup "$CONFIG/$f"; fi
  done
  mkdir -p "$DOTFILES/atuin/themes" "$DATA/atuin"
  link "$DOTFILES/atuin/themes" "$DATA/atuin/themes"
  mkdir -p "$CONFIG/vscode"
  ws_target="$CONFIG/vscode/home.code-workspace"
  ws_content="$(printf '{\n  "folders": [{ "name": "Home", "path": "%s" }],\n  "settings": {}\n}\n' "$HOME")"
  if [ ! -f "$ws_target" ] || [ "$(cat "$ws_target" 2>/dev/null || true)" != "$ws_content" ]; then
    printf '%s\n' "$ws_content" > "$ws_target"
  fi
  tui_task_done "Linking dotfiles into ~/.config"

  tui_task_start "App configs (Thor, Rectangle, Hyperkey, BetterCmdTab, VS Code, Dots Sync)"
  . "$DOTFILES/macos/app-configs.sh"
  apply_thor_config
  apply_rectangle_config
  apply_hyperkey_config
  apply_bettercmdtab_config
  apply_vscode_xdg_link
  apply_agy_statusline_config
  apply_dots_sync_app
  apply_login_items
  tui_task_done "App configs (Thor, Rectangle, Hyperkey, BetterCmdTab, VS Code, Dots Sync)"

  tui_task_start "Cleaning legacy ~/ dotfiles"
  for f in .zprofile .zshrc .zlogin; do
    if [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ]; then backup "$HOME/$f"; fi
  done
  GHOSTTY_APP_SUPPORT="$HOME/Library/Application Support/com.mitchellh.ghostty/config"
  if [ -f "$GHOSTTY_APP_SUPPORT" ] && [ ! -L "$GHOSTTY_APP_SUPPORT" ]; then backup "$GHOSTTY_APP_SUPPORT"; fi
  mkdir -p "$XSTATE/zsh" "$XSTATE/less" "$XSTATE/python" "$XSTATE/vim" "$CACHE/zsh"
  if [ -f "$HOME/.zsh_history" ] && [ ! -e "$XSTATE/zsh/history" ]; then
    mv "$HOME/.zsh_history" "$XSTATE/zsh/history" && ok "moved ~/.zsh_history → $(pretty "$XSTATE/zsh/history")"
  fi
  for f in .zsh_history .zsh_sessions .zcompdump* .lesshst .python_history .vimrc .vim .viminfo .wget-hsts .atuin; do
    for p in "$HOME"/$f; do
      [ -e "$p" ] || [ -L "$p" ] || continue
      backup "$p"
    done
  done
  tui_task_done "Cleaning legacy ~/ dotfiles"

  export XDG_CONFIG_HOME="$CONFIG" XDG_CACHE_HOME="$CACHE" XDG_DATA_HOME="$DATA" XDG_STATE_HOME="$XSTATE"
  export ATUIN_HOME="$DATA/atuin"

  if command -v atuin >/dev/null && [ ! -e "$ATUIN_HOME/data/history.db" ] && [ -s "$XSTATE/zsh/history" ]; then
    tui_task_start "Importing zsh history into atuin"
    HISTFILE="$XSTATE/zsh/history" atuin import zsh >/dev/null 2>&1 \
      && tui_task_done "Importing zsh history into atuin" || tui_task_warn "Importing zsh history into atuin"
  fi

  if command -v ya >/dev/null; then
    tui_task_start "Yazi plugins & flavors"
    run_with_timeout 60 ya pkg install >/dev/null 2>&1 && tui_task_done "Yazi plugins & flavors" || tui_task_warn "Yazi plugins & flavors"
  fi

  if command -v nvim >/dev/null; then
    tui_task_start "Neovim plugins (LazyVim)"
    tui_detail "Syncing plugins headlessly (this takes a minute the first time)..."
    run_with_timeout 180 nvim --headless "+Lazy! sync" +qa </dev/null >/dev/null 2>&1 && tui_task_done "Neovim plugins (LazyVim)" \
      || tui_task_warn "Neovim plugins (LazyVim)" "finishes on first start"
  fi

  setup_pro_wifi_route
  setup_network_share
  setup_home_lab_cli 0
  setup_pulse 0
fi

# ---------------------------------------------------------------- 5. ~/.ssh → Cloud Storage

step "~/.ssh in Cloud Storage"
if skip ssh; then
  skipped
else
  [ -n "$CLOUD_ROOT" ] || load_saved_profile || true
  if [ -z "$CLOUD_ROOT" ]; then
    if [ "$PROFILE" = "pro" ]; then
      pick_onedrive || true
    else
      CLOUD_ROOT="$(detect_gdrive_mirror 2>/dev/null || true)"
    fi
  fi

  tui_task_start "Linking ~/.ssh → Cloud/$SSH_DIR_NAME"
  if [ -n "$CLOUD_ROOT" ] && [ -L "$HOME/.ssh" ] && [ -d "$HOME/.ssh" ] && [ "$HOME/.ssh" -ef "$CLOUD_ROOT/$SSH_DIR_NAME" ]; then
    tui_task_done "Linking ~/.ssh → Cloud/$SSH_DIR_NAME" "already linked"
  elif [ -z "$CLOUD_ROOT" ] || [ ! -d "$CLOUD_ROOT" ]; then
    tui_task_warn "Linking ~/.ssh → Cloud/$SSH_DIR_NAME" "cloud root not configured yet"
    add_manual_action \
      "Link ~/.ssh to cloud storage" \
      "dots-doctor" \
      "Ensure Cloud Storage ($CLOUD_PROVIDER) is synced locally" \
      "Re-run install.sh to link ~/.ssh -> <CLOUD_ROOT>/$SSH_DIR_NAME"
  else
    link_to_cloud "$HOME/.ssh" "$SSH_DIR_NAME"
    tui_task_done "Linking ~/.ssh → Cloud/$SSH_DIR_NAME" "$(pretty "$CLOUD_ROOT/$SSH_DIR_NAME")"
  fi

  tui_task_start "SSH config & key permissions"
  [ -d "$HOME/.ssh" ] || mkdir -m 700 "$HOME/.ssh"
  chmod 700 "$HOME/.ssh/" 2>/dev/null || true
  if [ ! -f "$HOME/.ssh/config" ]; then
    if cp "$DOTFILES/ssh/config" "$HOME/.ssh/config" && chmod 600 "$HOME/.ssh/config"; then
      ok "added ssh config"
    else
      warn "could not add the ssh config; copy $(pretty "$DOTFILES/ssh/config") to ~/.ssh/config yourself"
    fi
  fi
  mkdir -p "$HOME/.ssh/config.d"
  for k in "$HOME"/.ssh/id_*; do
    [ -f "$k" ] && case "$k" in *.pub) ;; *) chmod 600 "$k" ;; esac
  done
  tui_task_done "SSH config & key permissions"
fi

# ---------------------------------------------------------------- 6. Git & GitHub

step "Git & GitHub"
if skip github; then
  skipped
else
  mkdir -p "$CONFIG/git"
  LOCAL="$CONFIG/git/local"
  SIGNERS="$CONFIG/git/allowed_signers"
  cur_name="$(git config -f "$LOCAL" user.name 2>/dev/null || true)"
  cur_email="$(git config -f "$LOCAL" user.email 2>/dev/null || true)"

  if [ "$PROFILE" = "pro" ]; then
    id_title="Work Git Identity"
    id_sub="Used for commits, SSH commit signing, and work GitHub CLI"
  else
    id_title="Git Identity"
    id_sub="Used for commits and SSH commit signing"
  fi

  tui_task_start "Git identity"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"request_prompt\",\"id\":\"git-id\",\"title\":\"$(json_esc "$id_title")\",\"subtitle\":\"$(json_esc "$id_sub")\",\"fields\":[{\"key\":\"name\",\"label\":\"Full name\",\"default\":\"$(json_esc "$cur_name")\"},{\"key\":\"email\",\"label\":\"Email address\",\"default\":\"$(json_esc "$cur_email")\"}]}"
    reply="$(tui_reply)" || die "Git identity cancelled"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    [ "$cancelled" = 0 ] || die "git needs a name and an email"
    NAME="$(json_field "$reply" 'print(d.get("values", {}).get("name", ""))')"
    EMAIL="$(json_field "$reply" 'print(d.get("values", {}).get("email", ""))')"
  else
    NAME="$(ask "$id_title — Full name" "$cur_name")"
    EMAIL="$(ask "$id_title — Email" "$cur_email")"
  fi
  [ -n "$NAME" ] && [ -n "$EMAIL" ] || die "git needs a name and an email"
  tui_task_done "Git identity" "$NAME <$EMAIL>"

  GH_READY=0
  tui_task_start "GitHub CLI login"
  if ! command -v gh >/dev/null 2>&1; then
    tui_task_warn "GitHub CLI login" "skipped (gh not installed)"
    keys=""
  elif gh auth status -h github.com >/dev/null 2>&1; then
    if ! gh auth status -h github.com 2>&1 | grep -q 'admin:ssh_signing_key'; then
      with_tty "GitHub CLI key scope refresh" \
        gh auth refresh -h github.com -s admin:public_key,admin:ssh_signing_key \
        || tui_task_warn "GitHub CLI login" "could not add key scopes"
    fi
    GH_READY=1
    tui_task_done "GitHub CLI login" "authenticated"
  else
    with_tty "Logging in to GitHub in your browser" \
      gh auth login --hostname github.com --git-protocol https --web \
      --scopes admin:public_key,admin:ssh_signing_key,workflow \
      || die "gh auth login failed"
    GH_READY=1
    tui_task_done "GitHub CLI login" "authenticated"
  fi
  if [ "$GH_READY" = 1 ]; then
    gh config set git_protocol https -h github.com >/dev/null 2>&1 || true
    keys="$(gh ssh-key list 2>/dev/null || true)"
  fi

  on_github() {
    local t b
    read -r t b _ < "$1" || return 1
    printf '%s\n' "$keys" | awk -F '\t' -v k="$t $b" -v t="$2" \
      '{ split($2, a, " "); if (a[1] " " a[2] == k && $5 == t) f = 1 } END { exit !f }'
  }

  tui_task_start "SSH key & commit signing"
  KEY=""
  if [ -f "$HOME/.ssh/id_ed25519" ]; then
    KEY="$HOME/.ssh/id_ed25519"
    if [ ! -f "$KEY.pub" ]; then
      tmp_pub="$KEY.pub.tmp.$$"
      with_tty "Recreating $(pretty "$KEY.pub") (enter key passphrase if prompted)" \
        sh -c 'ssh-keygen -y -f "$1" > "$2"' _ "$KEY" "$tmp_pub" \
        && mv "$tmp_pub" "$KEY.pub" || { rm -f "$tmp_pub"; die "could not read $KEY"; }
    fi
  else
    for pub in "$HOME"/.ssh/*.pub; do
      [ -f "$pub" ] && [ -f "${pub%.pub}" ] || continue
      if on_github "$pub" authentication; then KEY="${pub%.pub}"; break; fi
    done
  fi
  if [ -n "$KEY" ]; then
    ok "using existing SSH key $(pretty "$KEY")"
  else
    if [ ! -L "$HOME/.ssh" ]; then
      warn "~/.ssh isn't linked to Cloud/$SSH_DIR_NAME, so a key you already have may not be here."
      if [ "$TUI_MODE" = 1 ]; then
        emit "{\"type\":\"request_confirm\",\"id\":\"ssh-new\",\"title\":\"Create New SSH Key?\",\"subtitle\":\"~/.ssh is not linked to Cloud/$SSH_DIR_NAME\",\"items\":[\"Key path: ~/.ssh/id_ed25519\"],\"confirm_label\":\"Create key\",\"cancel_label\":\"Abort\"}"
        reply="$(tui_reply)" || die "Aborted"
        ok_new="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
        [ "$ok_new" = 1 ] || die "run install.sh again once Cloud Storage has synced your $SSH_DIR_NAME folder"
      else
        case "$(ask "Create a new SSH key anyway? [y/N]")" in
          [Yy]*) ;;
          *) die "run install.sh again once Cloud Storage has synced your $SSH_DIR_NAME folder" ;;
        esac
      fi
    fi
    KEY="$HOME/.ssh/id_ed25519"
    with_tty "Creating SSH key $(pretty "$KEY") (choose a passphrase)" \
      ssh-keygen -t ed25519 -C "$EMAIL" -f "$KEY" || die "ssh-keygen failed"
  fi
  if [ "$KEY" != "$HOME/.ssh/id_ed25519" ]; then
    mkdir -p "$HOME/.ssh/config.d"
    printf 'Host github.com\n    IdentityFile %s\n    IdentitiesOnly yes\n' "$KEY" > "$HOME/.ssh/config.d/github"
    chmod 600 "$HOME/.ssh/config.d/github" 2>/dev/null || true
    ok "github.com uses $(pretty "$KEY") (~/.ssh/config.d/github)"
  fi
  if SSH_ASKPASS=/usr/bin/false SSH_ASKPASS_REQUIRE=force ssh-add --apple-use-keychain "$KEY" </dev/null >/dev/null 2>&1; then
    ok "key in the agent and Keychain"
  elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null && \
       with_tty "Adding SSH key to macOS Keychain" ssh-add --apple-use-keychain "$KEY"; then
    ok "key in the agent and Keychain"
  else
    warn "could not add the key to the agent; ssh will ask for it on first use"
  fi

  write_git_identity "$LOCAL" "$SIGNERS" "$NAME" "$EMAIL" "$KEY.pub"
  if [ -f "$HOME/.gitconfig" ] && [ ! -L "$HOME/.gitconfig" ]; then backup "$HOME/.gitconfig"; fi

  if [ "$GH_READY" = 1 ]; then
    title="$(scutil --get ComputerName 2>/dev/null || hostname -s)"
    for type in authentication signing; do
      if on_github "$KEY.pub" "$type"; then
        ok "SSH key on GitHub ($type)"
      else
        gh ssh-key add "$KEY.pub" --type "$type" --title "$title" >/dev/null \
          && ok "uploaded SSH key to GitHub ($type)" \
          || warn "could not upload the SSH key ($type)"
      fi
    done
  fi
  tui_task_done "SSH key & commit signing" "$(pretty "$KEY")"
  setup_home_lab_cli 1
  setup_pulse 1
fi

# ---------------------------------------------------------------- 7. macOS settings

step "macOS Settings"
if skip macos; then
  skipped
else
  tui_task_start "System preferences, Finder, Dock & Displays"
  need_sudo=0
  pmset_custom="$(pmset -g custom 2>/dev/null || true)"
  _pmset_differs() {
    local val
    val="$(awk -v sec="$1" -v key="$2" '
      $0 ~ "^"sec":" { in_sec=1; next }
      /^[A-Za-z].*:$/ { in_sec=0 }
      in_sec && $1 == key { print $2; exit }
    ' <<<"$pmset_custom")"
    [ -n "$val" ] && [ "$val" != "$3" ]
  }
  if _pmset_differs "Battery Power" displaysleep 10 ||
     _pmset_differs "Battery Power" powernap 0 ||
     _pmset_differs "Battery Power" lowpowermode 1 ||
     _pmset_differs "AC Power" womp 0; then
    need_sudo=1
  fi
  if [ "$(defaults read /Library/Preferences/.GlobalPreferences com.apple.mouse.tapBehavior 2>/dev/null || true)" != 1 ]; then need_sudo=1; fi
  fw="/usr/libexec/ApplicationFirewall/socketfilterfw"
  if [ -x "$fw" ]; then
    if ! "$fw" --getglobalstate 2>/dev/null | grep -q 'State = [12]'; then need_sudo=1; fi
    if ! "$fw" --getstealthmode 2>/dev/null | grep -qiE 'stealth mode is on|stealth mode enabled'; then need_sudo=1; fi
  fi
  if [ "$need_sudo" = 1 ] && ! sudo -n true 2>/dev/null; then
    if _has_tui_askpass; then
      sudo -A -v >/dev/null 2>&1 || true
    elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
      with_tty "Administrator password for macOS power, firewall & login settings" sudo -v || true
    fi
  fi
  if [ "$TUI_MODE" = 1 ] || [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    settings_no_prompt=1
  else
    settings_no_prompt=0
  fi
  if CLOUD_PROVIDER="$CLOUD_PROVIDER" MACOS_SETTINGS_NO_SUDO_PROMPT="$settings_no_prompt" "$DOTFILES/macos/settings.sh"; then
    tui_task_done "System preferences, Finder, Dock & Displays" "applied"
  else
    tui_task_warn "System preferences, Finder, Dock & Displays" "check warnings"
  fi
fi

# ---------------------------------------------------------------- 8. Debloat

step "Privacy & Debloat"
if skip debloat; then
  skipped
else
  tui_task_start "Siri, suggestions, ads & background agents"
  if "$DOTFILES/macos/debloat.sh"; then
    tui_task_done "Siri, suggestions, ads & background agents" "disabled"
  else
    tui_task_warn "Siri, suggestions, ads & background agents" "partial"
  fi
fi

# ---------------------------------------------------------------- 9. Apple apps

step "Remove Apple Apps"

trash() {
  local src="$1" dest="$HOME/.Trash/${1##*/}"
  [ -e "$dest" ] && dest="$dest $(date +%H%M%S)"
  mv "$src" "$dest" 2>/dev/null && return 0
  if _has_tui_askpass; then
    sudo -A mv "$src" "$dest"
  else
    with_tty "Administrator password to move ${src##*/} to Trash" sudo mv "$src" "$dest"
  fi
}

if skip trash; then
  skipped
else
  tui_task_start "Scanning removable Apple apps"
  found=()
  found_labels=()
  for app in GarageBand iMovie Keynote Numbers Pages; do
    [ -d "/Applications/$app.app" ] && found+=("/Applications/$app.app")
  done
  if [ -d "/Applications/GarageBand.app" ] && [ ! -d "/Applications/Logic Pro.app" ]; then
    for dir in "/Library/Application Support/GarageBand" "/Library/Application Support/Logic" \
               "/Library/Audio/Apple Loops" "/Library/Audio/Impulse Responses"; do
      [ -d "$dir" ] && found+=("$dir")
    done
  fi

  if [ "${#found[@]}" -eq 0 ]; then
    tui_task_done "Scanning removable Apple apps" "none installed"
  else
    for f in "${found[@]}"; do
      sz="$(du -sh "$f" 2>/dev/null | awk '{print $1}')"
      found_labels+=("$f (${sz:-?})")
      [ "$TUI_MODE" = 0 ] && info "$f ${DIM}(${sz:-?})${N}"
    done
    tui_task_done "Scanning removable Apple apps" "${#found[@]} found"

    do_trash=0
    if [ "$TUI_MODE" = 1 ]; then
      items_json=""
      for lbl in "${found_labels[@]}"; do
        [ -n "$items_json" ] && items_json+=","
        items_json+="\"$(json_esc "$lbl")\""
      done
      emit "{\"type\":\"request_confirm\",\"id\":\"trash\",\"title\":\"Move Apple Apps to Trash?\",\"subtitle\":\"They can be reinstalled anytime from the App Store\",\"items\":[$items_json],\"confirm_label\":\"Move to Trash\",\"cancel_label\":\"Keep\"}"
      reply="$(tui_reply)" || reply="{}"
      do_trash="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
    else
      case "$(ask "Move these to the Trash? (they can be reinstalled from the App Store) [y/N]")" in
        [Yy]*) do_trash=1 ;;
      esac
    fi

    if [ "$do_trash" = 1 ]; then
      tui_task_start "Moving Apple apps to Trash"
      trash_fail=0
      for f in "${found[@]}"; do
        trash "$f" && ok "moved ${f##*/} to the Trash" || { warn "could not move $f"; trash_fail=1; }
      done
      if [ "$trash_fail" = 0 ]; then
        tui_task_done "Moving Apple apps to Trash" "empty Trash to free space"
      else
        tui_task_warn "Moving Apple apps to Trash" "some failed"
      fi
    else
      tui_task_skip "Moving Apple apps to Trash"
    fi
  fi
fi

# ---------------------------------------------------------------- 10. Theme & Shell

step "Theme & Shell"
if skip theme; then
  skipped
else
  theme_applied=0
  if [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    tui_task_start "Choose theme & wallpaper"
    rc=0
    with_tty "Choose your theme & wallpaper" zsh "$DOTFILES/bin/theme" --select-once || rc=$?
    if [ "$rc" -eq 0 ]; then
      chosen_theme="$(cat "$STATE/theme" 2>/dev/null || true)"
      [ -z "$chosen_theme" ] && chosen_theme="applied"
      tui_task_done "Choose theme & wallpaper" "$chosen_theme"
      theme_applied=1
    else
      tui_task_skip "Choose theme & wallpaper"
    fi
  fi

  if [ "$theme_applied" -eq 0 ]; then
    tui_task_start "Applying theme & wallpaper"
    cur_theme=""
    [ -s "$STATE/theme" ] && cur_theme="$(cat "$STATE/theme" 2>/dev/null || true)"
    if [ -n "$cur_theme" ] && [ -f "$DOTFILES/themes/$cur_theme.sh" ]; then
      if zsh "$DOTFILES/bin/theme" apply; then
        tui_task_done "Applying theme & wallpaper" "$cur_theme"
      else
        tui_task_warn "Applying theme & wallpaper" "run: theme apply"
      fi
    elif zsh "$DOTFILES/bin/theme" everforest-dark; then
      tui_task_done "Applying theme & wallpaper" "everforest-dark"
    else
      tui_task_warn "Applying theme & wallpaper" "run: theme everforest-dark"
    fi
  fi
fi

if [ "${SHELL##*/}" != "zsh" ]; then
  tui_task_start "Default shell (zsh)"
  if [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null && \
     with_tty "Set zsh as default shell" chsh -s /bin/zsh; then
    tui_task_done "Default shell (zsh)"
  else
    tui_task_warn "Default shell (zsh)" "run: chsh -s /bin/zsh"
  fi
fi

# ---------------------------------------------------------------- done

add_manual_action \
  "Enable macOS Accessibility permissions" \
  "dots-doctor" \
  "System Settings -> Privacy & Security -> Accessibility -> enable Rectangle, Hyperkey, Thor, BetterCmdTab"
add_manual_action \
  "Enable macOS Full Disk Access & Automation (optional)" \
  "dots-doctor" \
  "System Settings -> Privacy & Security -> Full Disk Access -> enable Ghostty / Terminal (for pointer colour & Live Captions)" \
  "System Settings -> Privacy & Security -> Automation -> allow Ghostty / Terminal to control System Events"

finish
if [ "$TUI_MODE" = 0 ]; then
  [ -d "$BACKUP" ] && info "Replaced files are in $(pretty "$BACKUP")"
  info "Open Ghostty (or run: exec zsh) to start using the new setup. Run dots-doctor anytime to verify."
  info "Reboot recommended: restart your Mac so all macOS settings, shortcuts, and background agents take full effect."
fi
