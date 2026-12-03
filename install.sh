#!/usr/bin/env bash
# dotfiles installer for macOS. On a fresh Mac:
#   curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
#
#   1. Command Line Tools (git, compilers) and Homebrew
#   2. OneDrive (then waits while you finish its setup wizard)
#   3. Apps, command-line tools, fonts, and Lab VPN you pick from
#      Brewfile.apps and Brewfile (Rosetta first, for Steam), Chrome as the
#      default browser, and Mailspring as the default mail client
#   4. Creates ~/Developer and the XDG folders, links the configs into
#      ~/.config (and ~/.zshenv, VS Code's settings, ~/.local/bin/theme and
#      dots-sync), moves stray dotfiles out of ~/, installs the yazi and
#      Neovim plugins, and maps the Seedvault SMB share when reachable
#   5. Links ~/.ssh to the "dot-ssh" folder in OneDrive
#   6. Git identity, GitHub login and SSH keys on GitHub
#   7. macOS settings (macos/settings.sh)
#   8. Turns off Siri, suggestions, ads and Game Center and their background
#      agents (macos/debloat.sh)
#   9. Moves the removable Apple apps (GarageBand, iMovie, Keynote, Numbers,
#      Pages) and GarageBand's sound library to the Trash, after asking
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
#   ONEDRIVE_SSH_DIR     name of the ssh folder inside OneDrive (default: dot-ssh)
#   SEEDVAULT_HOST           Seedvault SMB server host/IP (default: 10.150.10.12)
#   SEEDVAULT_SHARE          Seedvault SMB share name (default: Seedvault)
#   SEEDVAULT_USER           Seedvault SMB username (default: current macOS user)
#   SEEDVAULT_KEYCHAIN_ENTRY Keychain entry name for Seedvault password lookup (optional)
#   DOTFILES_SKIP        space-separated steps to skip:
#                        onedrive brew configs seedvault ssh github macos debloat trash theme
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
      # Allow a short grace window for xcode-select -p to register after install finishes.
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
SECOND_BRAIN_REPO="${SECOND_BRAIN_REPO:-gmarques-x/second-brain}"
# Piped into bash, the script has no file of its own (BASH_SOURCE is empty).
HERE=""
[ -n "${BASH_SOURCE[0]:-}" ] && HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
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

DOTFILES="$HERE"
usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Options:
  --plain      Classic line-by-line output instead of the Zen TUI
  --demo       Preview the Zen-mode animated TUI without modifying the system
  -h, --help   Show this help

Environment variables:
  ONEDRIVE_SSH_DIR=name
      OneDrive folder name for ~/.ssh (default: dot-ssh)
  SEEDVAULT_HOST=host, SEEDVAULT_SHARE=name, SEEDVAULT_USER=user
      Seedvault SMB share target (default: smb://<current-user>@10.150.10.12/Seedvault)
  SEEDVAULT_KEYCHAIN_ENTRY=name
      Keychain entry name to read the Seedvault password from (prompted interactively)
  DOTFILES_SKIP="onedrive brew configs seedvault ssh github macos debloat trash theme"
      Space-separated steps to skip
  DOTFILES_PLAIN=1
      Disable the Zen TUI
  DOTFILES_NONINTERACTIVE=1
      Run without prompts (used by dots-sync)
EOF
}

PLAIN_FLAG=0 WORKER_FLAG=0 DEMO_FLAG=0
PASS_ARGS=()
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
  exec python3 "$DOTFILES/bin/install-tui.py" --dotfiles "$DOTFILES" --demo
fi

# Auto-launch the full-screen Zen TUI for interactive terminal sessions unless disabled.
if [ "$WORKER_FLAG" = 0 ] && [ "$PLAIN_FLAG" = 0 ] && [ -z "${DOTFILES_PLAIN:-}" ] && \
   [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -t 1 ] && (: </dev/tty) 2>/dev/null && \
   xcode-select -p >/dev/null 2>&1 && \
   command -v python3 >/dev/null 2>&1 && [ -f "$DOTFILES/bin/install-tui.py" ]; then
  if [ "${#PASS_ARGS[@]}" -gt 0 ]; then
    exec python3 "$DOTFILES/bin/install-tui.py" --dotfiles "$DOTFILES" "${PASS_ARGS[@]}"
  else
    exec python3 "$DOTFILES/bin/install-tui.py" --dotfiles "$DOTFILES"
  fi
fi

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
XSTATE="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE="$XSTATE/dotfiles"
BACKUP="$STATE/backup/$(date +%Y%m%d-%H%M%S)"
CLOUD="$HOME/Library/CloudStorage"
SSH_DIR_NAME="${ONEDRIVE_SSH_DIR:-dot-ssh}"
SEEDVAULT_HOST="${SEEDVAULT_HOST:-10.150.10.12}"
SEEDVAULT_SHARE="${SEEDVAULT_SHARE:-Seedvault}"
SEEDVAULT_USER="${SEEDVAULT_USER:-${USER:-$(id -un)}}"
SEEDVAULT_KEYCHAIN_ENTRY="${SEEDVAULT_KEYCHAIN_ENTRY:-}"
SKIP=" ${DOTFILES_SKIP:-} "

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

with_tty() {
  local reason="$1"; shift
  local rc=0
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"tty_suspend\",\"reason\":\"$(json_esc "$reason")\"}"
    tui_reply >/dev/null || true
    # While the TUI is suspended it cannot render the in-TUI password modal or
    # read keypresses, so clear SUDO_ASKPASS to let commands prompt on /dev/tty.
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
    onedrive|font-sf-pro|wireshark-app|microsoft-teams) return 0 ;;
  esac
  return 1
}

# _casks_needing_sudo TOKENS...: print each cask token whose metadata includes a
# pkg, installer, preflight, or postflight artifact (which may invoke sudo).
# Homebrew 7+ resets the sudo timestamp on startup, so these must run under with_tty.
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

# run_brew_interactive REASON ARGS...: run a brew command that may invoke sudo.
# Uses the in-TUI password modal via SUDO_ASKPASS when active, otherwise suspends
# the TUI so Homebrew's password prompt works natively (or fails fast non-interactively).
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

STEPS=("Command Line Tools & Homebrew" "OneDrive" "Apps & Command-Line Tools" "Folders & Configs"
       "~/.ssh in OneDrive" "Git & GitHub" "macOS Settings"
       "Privacy & Debloat" "Remove Apple Apps" "Theme & Shell")
STATUS=() CUR=-1 STEP_WARN=0 STEP_SKIP=0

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

finish() {
  close_step
  CUR=${#STEPS[@]}
  if [ "$TUI_MODE" = 1 ]; then
    local bp=""
    [ -d "$BACKUP" ] && bp="$(pretty "$BACKUP")"
    emit "{\"type\":\"finish\",\"backup\":\"$(json_esc "$bp")\",\"reboot\":true,\"reboot_note\":\"$(json_esc "Reboot recommended — restart your Mac to apply all macOS settings, shortcuts & agents.")\"}"
  else
    printf '\n%s==> Done%s\n' "$B$C" "$N"
    checklist
    printf '\n'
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
skip() { case "$SKIP" in *" $1 "*) return 0 ;; esac; return 1; }

# ask PROMPT [DEFAULT]: read an answer from the terminal (works under curl | bash).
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

# backup PATH: move PATH into this run's backup folder, keeping its place under $HOME.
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

# link SRC DEST: make DEST a symlink to SRC, backing up whatever was there.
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

onedrive_folders() {
  local d
  for d in "$CLOUD"/OneDrive*; do
    [ -d "$d" ] && printf '%s\n' "$d"
  done
}

# pick_onedrive: set OD to the OneDrive folder to use, asking once if there are
# several. Returns 1 (OD empty) when there is none.
OD=""
pick_onedrive() {
  [ -n "$OD" ] && return 0
  local folders count i n d reply opts_json=""
  folders="$(onedrive_folders)"
  count="$(printf '%s' "$folders" | grep -c . || true)"
  [ "$count" -eq 0 ] && return 1
  if [ "$count" -eq 1 ]; then
    OD="$folders"
  elif [ "$TUI_MODE" = 1 ]; then
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      [ -n "$opts_json" ] && opts_json+=","
      opts_json+="\"$(json_esc "$(pretty "$d")")\""
    done <<<"$folders"
    emit "{\"type\":\"request_select\",\"id\":\"onedrive-pick\",\"title\":\"Choose OneDrive Folder\",\"subtitle\":\"Which folder holds your $SSH_DIR_NAME directory?\",\"options\":[$opts_json]}"
    reply="$(tui_reply)" || die "OneDrive selection cancelled"
    n="$(json_field "$reply" 'print(int(d.get("index", 0)) + 1)')"
    OD="$(sed -n "${n}p" <<<"$folders")"
    [ -n "$OD" ] || die "not a choice: $n"
  else
    info "More than one OneDrive folder:"
    i=0
    while IFS= read -r d; do i=$((i + 1)); info "  $i  $(pretty "$d")"; done <<<"$folders"
    n="$(ask "Which one holds your $SSH_DIR_NAME folder?" 1)"
    OD="$(sed -n "${n}p" <<<"$folders")"
    [ -n "$OD" ] || die "not a choice: $n"
  fi
}

# link_to_onedrive DEST FOLDER: make DEST (a full path) a symlink to OneDrive/FOLDER.
# Files only on this Mac are copied across (never overwriting OneDrive's), and
# the old DEST goes to the backup.
link_to_onedrive() {
  local home="$1" target="$OD/$2" shown
  shown="$(pretty "$home")"
  if [ ! -d "$target" ]; then
    warn "$(pretty "$target") doesn't exist yet; creating it"
    mkdir -p "$target" || die "could not create $target"
  fi
  # Make sure the files are downloaded, not just placeholders.
  if ! run_with_timeout 30 find "$target" -type f -exec cat {} + >/dev/null 2>&1; then
    warn "timed out waiting for $(pretty "$target") to download from OneDrive; ensure files are synced"
  fi
  mkdir -p "$(dirname "$home")"
  if [ -d "$home" ] && [ ! -L "$home" ]; then
    cp -Rn "$home/." "$target/" 2>/dev/null \
      || info "files OneDrive already had were kept; the old $shown is in the backup"
    backup "$home" || die "could not back up $shown"
  elif [ -L "$home" ]; then
    backup "$home" || die "could not move the old $shown link"
  fi
  ln -s "$target" "$home" || die "could not link $shown"
  ok "$shown → $(pretty "$target")"
  info "${DIM}Tip: in Finder, right-click that folder › Always Keep on This Device.${N}"
}

# ---------------------------------------------------------------- preflight

[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS"
[ "$(id -u)" -ne 0 ] || die "run this as yourself, not with sudo"

if [ "$TUI_MODE" = 0 ]; then
  printf '%sdotfiles%s  %s\n' "$B" "$N" "$(pretty "$DOTFILES")"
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

# ---------------------------------------------------------------- 2. OneDrive

step "OneDrive"
if skip onedrive; then
  skipped
else
  tui_task_start "OneDrive app"
  if [ -d /Applications/OneDrive.app ]; then
    tui_task_done "OneDrive app" "installed"
  else
    od_brew_cmd=install
    "$BREW" list --cask onedrive >/dev/null 2>&1 && od_brew_cmd=reinstall
    run_brew_interactive "Installing OneDrive (administrator password required)" \
      "$od_brew_cmd" --cask onedrive || die "could not install OneDrive"
    tui_task_done "OneDrive app" "installed"
  fi

  tui_task_start "OneDrive sync folder"
  if [ -n "$(onedrive_folders)" ] && [ -f "$STATE/onedrive-done" ]; then
    tui_task_done "OneDrive sync folder" "ready"
  else
    open -a OneDrive || warn "could not open OneDrive; open it from Applications"
    if [ "$TUI_MODE" = 1 ]; then
      emit "{\"type\":\"request_onedrive\",\"id\":\"onedrive\",\"title\":\"OneDrive Setup\",\"ssh_dir\":\"$(json_esc "$SSH_DIR_NAME")\"}"
      reply="$(tui_reply)" || die "OneDrive step cancelled"
      od_action="$(json_field "$reply" 'print(d.get("action", "skip"))')"
      if [ "$od_action" = "skip" ]; then
        tui_task_warn "OneDrive sync folder" "skipped; ~/.ssh stays local"
      else
        mkdir -p "$STATE" && date +%F > "$STATE/onedrive-done"
        tui_task_done "OneDrive sync folder" "$(onedrive_folders | head -1 | sed "s|$HOME|~|")"
      fi
    elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
      warn "skipped (non-interactive); ~/.ssh will not be linked"
    else
      info "OneDrive is opening. In its wizard:"
      info "  • sign in"
      info "  • let your OneDrive folder finish syncing (your $SSH_DIR_NAME folder must be downloaded)"
      info "  • optionally turn on Desktop and Documents backup"
      while :; do
        pause "Press Return when the OneDrive wizard is finished (or type skip):"
        case "$REPLY" in skip|SKIP|Skip) warn "skipped; ~/.ssh will not be linked"; break ;; esac
        if [ -n "$(onedrive_folders)" ]; then
          mkdir -p "$STATE" && date +%F > "$STATE/onedrive-done"
          ok "OneDrive folder found: $(onedrive_folders | head -1 | sed "s|$HOME|~|")"
          break
        fi
        warn "no OneDrive folder in ~/Library/CloudStorage yet; give it a moment"
      done
    fi
  fi
fi

# ---------------------------------------------------------------- 3. Apps and tools

step "Apps & Command-Line Tools"
# Unified selection across Brewfile.apps, Brewfile (CLI tools & fonts), and Lab VPN.
# The first time everything is marked except Anthropic and OpenAI apps; after that,
# the last saved choice in $PACKAGES_CHOICE is marked (migrating legacy $APPS_CHOICE
# if present). Homebrew and OneDrive are mandatory and installed in steps 1-2.
PACKAGES_CHOICE="$STATE/packages"
APPS_CHOICE="$STATE/apps"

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

all_cli_tokens() {
  _brewfile_tokens "$DOTFILES/Brewfile"
  if [ -f "$DOTFILES/lab-vpn/install.sh" ]; then
    printf '%s\n' "lab-vpn"
  fi
}

load_saved_packages() {
  if [ -f "$PACKAGES_CHOICE" ]; then
    cat "$PACKAGES_CHOICE"
  elif [ -f "$APPS_CHOICE" ]; then
    cat "$APPS_CHOICE"
    all_cli_tokens
  else
    all_cli_tokens
  fi
}

pick_apps() {
  local lines name desc i=0 binds="start:" legacy_cli=""
  lines="$(
    _brewfile_entries "$DOTFILES/Brewfile.apps"
    _brewfile_entries "$DOTFILES/Brewfile"
    if [ -f "$DOTFILES/lab-vpn/install.sh" ]; then
      printf 'lab-vpn\tLab VPN: WireGuard menu bar app (requires wireguard-tools)\n'
    fi
  )"
  if [ ! -f "$PACKAGES_CHOICE" ] && [ -f "$APPS_CHOICE" ]; then
    legacy_cli="$(all_cli_tokens)"
  fi
  while IFS=$'\t' read -r name desc; do
    [ -n "$name" ] || continue
    i=$((i + 1))
    if [ -f "$PACKAGES_CHOICE" ]; then
      if grep -qx "$name" "$PACKAGES_CHOICE"; then binds="${binds}pos($i)+toggle+"; fi
    elif [ -f "$APPS_CHOICE" ]; then
      if grep -qx "$name" "$APPS_CHOICE" || printf '%s\n' "$legacy_cli" | grep -qx "$name"; then
        binds="${binds}pos($i)+toggle+"
      fi
    else
      case "$name" in
        claude|claude-code|chatgpt|codex) ;;
        *) binds="${binds}pos($i)+toggle+" ;;
      esac
    fi
  done <<<"$lines"
  printf '%s\n' "$lines" | fzf --multi --no-sort --cycle --layout reverse --height '~100%' \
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
    emit '{"type":"request_apps","id":"apps","title":"Apps & Tools to Install","subtitle":"Space toggles · / filters · Enter installs (saved for dots-sync)"}'
    reply="$(tui_reply)" || die "App & tool picker cancelled"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 1 ]; then
      chosen="$(load_saved_packages)"
      tui_task_done "Choosing apps & tools" "kept previous selection"
    else
      chosen="$(json_field "$reply" 'print("\n".join(d.get("chosen", [])))')"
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
    # No questions (dots-sync): use the saved choice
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
    tui_task_skip "CLI tools & fonts (Brewfile)" "none selected"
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
      # One item failing shouldn't stop the rest of the setup.
      tui_task_warn "CLI tools & fonts (Brewfile)" "some items failed"
    fi
  fi

  # Lab VPN (optional custom menu bar app)
  if has_app lab-vpn; then
    tui_task_start "Lab VPN"
    if ! command -v wg >/dev/null 2>&1 && ! "$BREW" list --formula wireguard-tools >/dev/null 2>&1; then
      tui_task_warn "Lab VPN" "requires wireguard-tools"
    elif "$DOTFILES/lab-vpn/install.sh" "$HOME/Applications" "$BACKUP/Applications"; then
      tui_task_done "Lab VPN" "~/Applications/Lab VPN.app"
    else
      tui_task_warn "Lab VPN" "build/install failed"
    fi
  else
    tui_task_skip "Lab VPN" "not selected"
  fi

  # Selected GUI apps & agent CLIs (Brewfile.apps)
  app_catalog_tokens="$(_brewfile_tokens "$DOTFILES/Brewfile.apps")"
  chosen_apps=""
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    if printf '%s\n' "$app_catalog_tokens" | grep -qx "$pkg"; then
      chosen_apps="${chosen_apps}${pkg}"$'\n'
    fi
  done <<<"$chosen"

  if [ -z "$(printf '%s' "$chosen_apps" | tr -d '[:space:]')" ]; then
    info "No apps chosen"
  else
    # Steam is an Intel app: on Apple silicon it needs Rosetta.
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

    # An app installed outside Homebrew (dragged in, or from its own installer)
    # makes `brew install --cask` fail, so those are left as they are.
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

  # Chrome as the default browser (macOS asks you to confirm, once).
  if has_app google-chrome && [ -d "/Applications/Google Chrome.app" ] && command -v defaultbrowser >/dev/null; then
    if defaultbrowser 2>/dev/null | grep -q '^\* chrome$'; then
      ok "Chrome is the default browser"
    else
      defaultbrowser chrome >/dev/null 2>&1 && info "Choose \"Use Chrome\" in the dialog to make it the default browser." \
        || warn "could not make Chrome the default browser"
    fi
  fi

  # Mailspring as the default mail client (mailto: handler via LaunchServices).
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

  # Blender MCP: install uv (for uvx), register the blender MCP server in
  # Antigravity, and install/enable the Blender addon when Blender is selected and installed.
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

  # Reclaim downloaded Homebrew bottles/casks left behind by installation.
  tui_task_start "Cleaning Homebrew download cache"
  if "$BREW" cleanup --prune=all >/dev/null 2>&1; then
    tui_task_done "Cleaning Homebrew download cache" "done"
  else
    tui_task_warn "Cleaning Homebrew download cache" "partial"
  fi
fi

# ---------------------------------------------------------------- 4. Folders and configs

SB_SYNCED_DONE=0
# sync_second_brain MODE: clone/pull ~/Developer/second-brain from private GitHub
# (or restore from OneDrive fallback in full mode), then wire agent configs,
# Obsidian vault registration, project index, and OneDrive backup agent.
sync_second_brain() {
  local mode="${1:-full}" sb_dir="$HOME/Developer/second-brain"

  if [ ! -e "$sb_dir/.git" ]; then
    if command -v gh >/dev/null 2>&1 && gh auth status -h github.com >/dev/null 2>&1; then
      if [ ! -d "$sb_dir" ] || [ -z "$(ls -A "$sb_dir" 2>/dev/null || true)" ]; then
        tui_task_start "Cloning Second Brain from GitHub"
        if GIT_SSH_COMMAND='ssh -o BatchMode=yes' run_with_timeout 60 gh repo clone "$SECOND_BRAIN_REPO" "$sb_dir" -- --quiet >/dev/null 2>&1; then
          tui_task_done "Cloning Second Brain from GitHub" "$SECOND_BRAIN_REPO"
        else
          tui_task_warn "Cloning Second Brain from GitHub" "could not clone $SECOND_BRAIN_REPO"
        fi
      fi
    fi

    if [ ! -e "$sb_dir/.git" ] && { [ "$mode" = "full" ] || skip github; }; then
      if [ ! -d "$sb_dir" ] || [ -z "$(ls -A "$sb_dir" 2>/dev/null || true)" ]; then
        tui_task_start "Restoring Second Brain from OneDrive"
        if run_with_timeout 60 "$DOTFILES/bin/second-brain-backup" --restore >/dev/null 2>&1 && [ -d "$sb_dir" ]; then
          tui_task_done "Restoring Second Brain from OneDrive" "restored"
        else
          tui_task_skip "Restoring Second Brain from OneDrive"
        fi
      fi
    fi
  elif [ -z "$(git -C "$sb_dir" status --porcelain 2>/dev/null || true)" ] && \
       git -C "$sb_dir" rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then
    tui_task_start "Updating Second Brain from GitHub"
    if GIT_SSH_COMMAND='ssh -o BatchMode=yes' run_with_timeout 30 git -C "$sb_dir" pull --ff-only --quiet >/dev/null 2>&1; then
      tui_task_done "Updating Second Brain from GitHub" "up to date"
    else
      tui_task_warn "Updating Second Brain from GitHub" "skipped (check git status)"
    fi
  fi

  if [ -d "$sb_dir" ]; then
    run_with_timeout 60 "$DOTFILES/bin/second-brain-backup" --merge-onedrive >/dev/null 2>&1 || true
    declare -F apply_antigravity_config >/dev/null 2>&1 || . "$DOTFILES/macos/app-configs.sh"
    apply_antigravity_config
    apply_obsidian_vault_config
    python3 -B "$DOTFILES/bin/second-brain-sync.py" --scan-developer >/dev/null 2>&1 || true
    tui_task_start "Second Brain OneDrive backup agent"
    if "$DOTFILES/bin/second-brain-backup" --install-agent >/dev/null 2>&1; then
      tui_task_done "Second Brain OneDrive backup agent"
    else
      tui_task_warn "Second Brain OneDrive backup agent" "could not load LaunchAgent"
    fi
    SB_SYNCED_DONE=1
  fi
}

step "Folders & Configs"
if skip configs; then
  skipped
else
tui_task_start "XDG folders & ~/Developer"
mkdir -p "$CONFIG" "$CACHE" "$DATA" "$XSTATE" "$HOME/.local/bin" "$HOME/Developer"
touch "$HOME/.hushlogin"   # no "Last login" line at the top of new terminals
tui_task_done "XDG folders & ~/Developer"

tui_task_start "Linking dotfiles into ~/.config"
link "$DOTFILES/zsh/.zshenv"  "$HOME/.zshenv"
for tool in zsh ghostty starship eza bat yazi git fastfetch atuin htop glow lazygit nvim vim wget trippy rectangle hyperkey; do
  link "$DOTFILES/$tool" "$CONFIG/$tool"
done
link "$DOTFILES/vscode/settings.json" "$HOME/Library/Application Support/Code/User/settings.json"
link "$DOTFILES/bin/theme"               "$HOME/.local/bin/theme"
link "$DOTFILES/bin/dots-sync"           "$HOME/.local/bin/dots-sync"
link "$DOTFILES/bin/dots-doctor"         "$HOME/.local/bin/dots-doctor"
link "$DOTFILES/bin/second-brain-backup" "$HOME/.local/bin/second-brain-backup"
link "$DOTFILES/bin/second-brain-sync.py" "$HOME/.local/bin/second-brain-sync"
link "$DOTFILES/bin/agy-statusline.py"   "$HOME/.local/bin/agy-statusline"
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

tui_task_start "App configs (Thor, Rectangle, Hyperkey, BetterCmdTab, VS Code)"
. "$DOTFILES/macos/app-configs.sh"
apply_thor_config
apply_rectangle_config
apply_hyperkey_config
apply_bettercmdtab_config
apply_vscode_xdg_link
apply_agy_statusline_config
apply_dak_config
apply_login_items
tui_task_done "App configs (Thor, Rectangle, Hyperkey, BetterCmdTab, VS Code)"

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

# The tools' own downloads, with the same folders zsh gives them (zsh/.zshenv).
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
sync_second_brain early

# seedvault_mounted_path: print the mount point if Seedvault is already mounted.
seedvault_mounted_path() {
  mount 2>/dev/null | awk -v user="$SEEDVAULT_USER" -v host="$SEEDVAULT_HOST" -v share="$SEEDVAULT_SHARE" '
    {
      src1 = "//" user "@" host "/" share " on "
      src2 = "//" host "/" share " on "
      if (index($0, src1) == 1) {
        s = substr($0, length(src1) + 1)
      } else if (index($0, src2) == 1) {
        s = substr($0, length(src2) + 1)
      } else {
        next
      }
      sub(/ \(.*/, "", s)
      print s
      exit
    }'
}

# seedvault_keychain_password ENTRY: look up the Seedvault password for
# $SEEDVAULT_USER in macOS Keychain (network SMB password first, then any
# matching internet or generic password). Stops immediately on exit 128
# (user denied/cancelled Keychain prompt) so we never trigger repeated prompts.
seedvault_keychain_password() {
  local entry="$1" pw="" rc=0
  [ -n "$entry" ] || return 1

  pw="$(security find-internet-password -s "$entry" -a "$SEEDVAULT_USER" -r "smb " -w 2>/dev/null)" || rc=$?
  if [ "$rc" -eq 0 ] && [ -n "$pw" ]; then
    printf '%s' "$pw"
    return 0
  fi
  [ "$rc" -eq 128 ] && return 1

  rc=0
  pw="$(security find-internet-password -s "$entry" -a "$SEEDVAULT_USER" -w 2>/dev/null)" || rc=$?
  if [ "$rc" -eq 0 ] && [ -n "$pw" ]; then
    printf '%s' "$pw"
    return 0
  fi
  [ "$rc" -eq 128 ] && return 1

  rc=0
  pw="$(security find-generic-password -s "$entry" -a "$SEEDVAULT_USER" -w 2>/dev/null)" || rc=$?
  if [ "$rc" -eq 0 ] && [ -n "$pw" ]; then
    printf '%s' "$pw"
    return 0
  fi
  return 1
}

# seedvault_mount_with_password PASS: mount the SMB share automatically via
# osascript without placing credentials in process arguments or logs.
seedvault_mount_with_password() {
  local mount_url="smb://${SEEDVAULT_HOST}/${SEEDVAULT_SHARE}"
  local script='mount volume (system attribute "SEEDVAULT_MOUNT_URL") as user name (system attribute "SEEDVAULT_MOUNT_USER") with password (system attribute "SEEDVAULT_MOUNT_PASS")'
  (
    export SEEDVAULT_MOUNT_URL="$mount_url"
    export SEEDVAULT_MOUNT_USER="$SEEDVAULT_USER"
    export SEEDVAULT_MOUNT_PASS="$1"
    if declare -F run_with_timeout >/dev/null 2>&1; then
      run_with_timeout 30 osascript -e "$script" >/dev/null 2>&1
    else
      osascript -e "$script" >/dev/null 2>&1
    fi
  )
}

# map_seedvault_share: mount smb://<user>@10.150.10.12/Seedvault when reachable
# (Lab VPN or O&M VLAN). Interactively prompts for the Keychain entry name
# (e.g. 10.150.10.12) to mount automatically for $SEEDVAULT_USER, falling back
# to Finder's Connect to Server dialog if unavailable. Safe to re-run and
# non-blocking in DOTFILES_NONINTERACTIVE mode (dots-sync).
map_seedvault_share() {
  local url="smb://${SEEDVAULT_USER}@${SEEDVAULT_HOST}/${SEEDVAULT_SHARE}"
  local mnt="" i kc_entry="" cur_kc_entry="" kc_pass="" reply="" cancelled=0

  tui_task_start "Seedvault SMB share"
  if skip seedvault; then
    tui_task_skip "Seedvault SMB share"
    return 0
  fi

  mnt="$(seedvault_mounted_path)"
  if [ -n "$mnt" ]; then
    tui_task_done "Seedvault SMB share" "$mnt"
    return 0
  fi

  # Port 445 is only reachable over Lab VPN (10.150.99.0/24) or O&M VLAN (10.150.10.0/24).
  if ! nc -z -G 2 -w 2 "$SEEDVAULT_HOST" 445 >/dev/null 2>&1; then
    if [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
      tui_task_skip "Seedvault SMB share"
    else
      tui_task_warn "Seedvault SMB share" "unreachable (connect Lab VPN, then run: open $url)"
    fi
    return 0
  fi

  cur_kc_entry="${SEEDVAULT_KEYCHAIN_ENTRY:-}"
  if [ -z "$cur_kc_entry" ] && [ -n "${STATE:-}" ] && [ -s "$STATE/seedvault-keychain" ]; then
    cur_kc_entry="$(head -n 1 "$STATE/seedvault-keychain" 2>/dev/null || true)"
  fi

  # In non-interactive mode (dots-sync), only auto-mount silently if Keychain
  # already holds the SMB credentials so we never pop up an unexpected prompt.
  if [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    kc_entry="${cur_kc_entry:-$SEEDVAULT_HOST}"
    if security find-internet-password -s "$kc_entry" -a "$SEEDVAULT_USER" -r "smb " >/dev/null 2>&1; then
      open -g "$url" >/dev/null 2>&1 || true
      for i in 1 2 3 4 5; do
        mnt="$(seedvault_mounted_path)"
        [ -n "$mnt" ] && break
        sleep 0.5
      done
      if [ -n "$mnt" ]; then
        tui_task_done "Seedvault SMB share" "$mnt"
      else
        tui_task_skip "Seedvault SMB share"
      fi
    else
      tui_task_skip "Seedvault SMB share"
    fi
    return 0
  fi

  if [ -n "${SEEDVAULT_KEYCHAIN_ENTRY:-}" ]; then
    kc_entry="$SEEDVAULT_KEYCHAIN_ENTRY"
  elif [ "${TUI_MODE:-0}" = 1 ]; then
    emit "{\"type\":\"request_prompt\",\"id\":\"seedvault-kc\",\"title\":\"Seedvault Keychain Entry\",\"subtitle\":\"Keychain entry for $(json_esc "$SEEDVAULT_USER") (e.g. $(json_esc "$SEEDVAULT_HOST") · Esc for Finder)\",\"fields\":[{\"key\":\"entry\",\"label\":\"Keychain entry name\",\"default\":\"$(json_esc "$cur_kc_entry")\"}]}"
    reply="$(tui_reply)" || reply="{}"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 0 ]; then
      kc_entry="$(json_field "$reply" 'print(d.get("values", {}).get("entry", ""))')"
    fi
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    kc_entry="$(ask "Keychain entry name for $SEEDVAULT_USER (e.g. $SEEDVAULT_HOST, blank for Finder)" "$cur_kc_entry")"
  else
    kc_entry="$cur_kc_entry"
  fi

  if [ -n "$kc_entry" ]; then
    if [ -n "${STATE:-}" ]; then
      mkdir -p "$STATE" 2>/dev/null || true
      printf '%s\n' "$kc_entry" > "$STATE/seedvault-keychain" 2>/dev/null || true
    fi
    if declare -F tui_detail >/dev/null 2>&1; then
      tui_detail "Approve macOS Keychain access if prompted..."
    fi
    if kc_pass="$(seedvault_keychain_password "$kc_entry")"; then
      if seedvault_mount_with_password "$kc_pass"; then
        kc_pass=""
        for i in 1 2 3 4 5 6; do
          mnt="$(seedvault_mounted_path)"
          [ -n "$mnt" ] && break
          sleep 0.5
        done
        if [ -n "$mnt" ]; then
          tui_task_done "Seedvault SMB share" "$mnt"
          return 0
        fi
      fi
      kc_pass=""
      info "Keychain mount for '$kc_entry' did not complete; opening Connect to Server in Finder"
    else
      info "No Keychain password found for '$kc_entry' ($SEEDVAULT_USER); opening Connect to Server in Finder"
    fi
  fi

  if open "$url" >/dev/null 2>&1; then
    for i in 1 2 3 4 5 6; do
      mnt="$(seedvault_mounted_path)"
      [ -n "$mnt" ] && break
      sleep 0.5
    done
    if [ -n "$mnt" ]; then
      tui_task_done "Seedvault SMB share" "$mnt"
    else
      tui_task_done "Seedvault SMB share" "Connect to Server opened in Finder"
    fi
  else
    tui_task_warn "Seedvault SMB share" "could not open $url"
  fi
}

# start_lab_vpn_for_seedvault: if Seedvault isn't already reachable and Lab VPN
# is installed, open Lab VPN and prompt the user to connect before mapping.
# Returns 0 to proceed with map_seedvault_share, or 1 if the user chose to skip.
start_lab_vpn_for_seedvault() {
  local lab_vpn_app="" reply action
  skip seedvault && return 0
  [ -n "$(seedvault_mounted_path)" ] && return 0
  nc -z -G 2 -w 2 "$SEEDVAULT_HOST" 445 >/dev/null 2>&1 && return 0
  [ -n "${DOTFILES_NONINTERACTIVE:-}" ] && return 0

  if [ -d "$HOME/Applications/Lab VPN.app" ]; then
    lab_vpn_app="$HOME/Applications/Lab VPN.app"
  elif [ -d "/Applications/Lab VPN.app" ]; then
    lab_vpn_app="/Applications/Lab VPN.app"
  else
    return 0
  fi

  open -a "$lab_vpn_app" >/dev/null 2>&1 || true
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"request_labvpn\",\"id\":\"labvpn\",\"title\":\"Lab VPN\",\"host\":\"$(json_esc "$SEEDVAULT_HOST")\",\"port\":445}"
    reply="$(tui_reply)" || return 0
    action="$(json_field "$reply" 'print(d.get("action", "continue"))')"
    if [ "$action" = "skip" ]; then
      tui_task_skip "Seedvault SMB share"
      return 1
    fi
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    info "Lab VPN is opening. Connect your Home Lab tunnel in the menu bar to reach Seedvault ($SEEDVAULT_HOST)."
    pause "Press Return once Lab VPN is connected (or type skip):"
    case "$REPLY" in
      skip|SKIP|Skip)
        info "${DIM}– skipped Seedvault SMB share${N}"
        return 1
        ;;
    esac
  fi
  return 0
}

if start_lab_vpn_for_seedvault; then
  map_seedvault_share
fi
fi

# ---------------------------------------------------------------- 5. ~/.ssh → OneDrive

step "~/.ssh in OneDrive"
if skip ssh; then
  skipped
else
  tui_task_start "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME"
  if [ -L "$HOME/.ssh" ] && [ -d "$HOME/.ssh" ] && [ "$(basename "$(readlink "$HOME/.ssh")")" = "$SSH_DIR_NAME" ]; then
    tui_task_done "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME" "already linked"
  elif ! pick_onedrive; then
    tui_task_warn "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME" "no OneDrive folder found"
  else
    link_to_onedrive "$HOME/.ssh" "$SSH_DIR_NAME"
    tui_task_done "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME"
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
  LOCAL="$DOTFILES/git/local"
  cur_name="$(git config -f "$LOCAL" user.name 2>/dev/null || true)"
  cur_email="$(git config -f "$LOCAL" user.email 2>/dev/null || true)"

  tui_task_start "Git identity"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"request_prompt\",\"id\":\"git-id\",\"title\":\"Git Identity\",\"subtitle\":\"Used for commits and SSH commit signing\",\"fields\":[{\"key\":\"name\",\"label\":\"Full name\",\"default\":\"$(json_esc "$cur_name")\"},{\"key\":\"email\",\"label\":\"Email address\",\"default\":\"$(json_esc "$cur_email")\"}]}"
    reply="$(tui_reply)" || die "Git identity cancelled"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    [ "$cancelled" = 0 ] || die "git needs a name and an email"
    NAME="$(json_field "$reply" 'print(d.get("values", {}).get("name", ""))')"
    EMAIL="$(json_field "$reply" 'print(d.get("values", {}).get("email", ""))')"
  else
    NAME="$(ask "Your name for git commits" "$cur_name")"
    EMAIL="$(ask "Your email for git commits" "$cur_email")"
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
      warn "~/.ssh isn't linked to OneDrive/$SSH_DIR_NAME, so a key you already have may not be here."
      if [ "$TUI_MODE" = 1 ]; then
        emit "{\"type\":\"request_confirm\",\"id\":\"ssh-new\",\"title\":\"Create New SSH Key?\",\"subtitle\":\"~/.ssh is not linked to OneDrive/$SSH_DIR_NAME\",\"items\":[\"Key path: ~/.ssh/id_ed25519\"],\"confirm_label\":\"Create key\",\"cancel_label\":\"Abort\"}"
        reply="$(tui_reply)" || die "Aborted"
        ok_new="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
        [ "$ok_new" = 1 ] || die "run install.sh again once OneDrive has synced your $SSH_DIR_NAME folder"
      else
        case "$(ask "Create a new SSH key anyway? [y/N]")" in
          [Yy]*) ;;
          *) die "run install.sh again once OneDrive has synced your $SSH_DIR_NAME folder" ;;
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

  mkdir -p "$(dirname "$LOCAL")"
  git config -f "$LOCAL" user.name "$NAME"
  git config -f "$LOCAL" user.email "$EMAIL"
  git config -f "$LOCAL" user.signingkey "$KEY.pub"
  read -r ktype kbody _ < "$KEY.pub"
  printf '%s %s %s\n' "$EMAIL" "$ktype" "$kbody" > "$DOTFILES/git/allowed_signers"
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
  if [ "$SB_SYNCED_DONE" = 0 ]; then
    sync_second_brain full
  fi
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
  if MACOS_SETTINGS_NO_SUDO_PROMPT="$settings_no_prompt" "$DOTFILES/macos/settings.sh"; then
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

finish
if [ "$TUI_MODE" = 0 ]; then
  [ -d "$BACKUP" ] && info "Replaced files are in $(pretty "$BACKUP")"
  info "macOS Permissions (System Settings > Privacy & Security):"
  info "  · Full Disk Access: Terminal / Ghostty (Accessibility settings) and /bin/bash (Second Brain backup agent)"
  info "  · Accessibility: Hyperkey, Rectangle, BetterCmdTab"
  info "  · Automation -> System Events: Terminal / Ghostty (Login Items & theme dark mode)"
  info "Open Ghostty (or run: exec zsh) to start using the new setup. Run dots-doctor anytime to verify."
  info "Reboot recommended: restart your Mac so all macOS settings, shortcuts, and background agents take full effect."
fi
