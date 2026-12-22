#!/usr/bin/env bash
# dotfiles installer for macOS. On a fresh Mac:
#   curl -fsSL https://raw.githubusercontent.com/gmarques-x/dotfiles/main/install.sh | bash
#
# Pre-TUI Bootstrap (plain terminal):
#   A. Apple Command Line Tools (git, compilers, python3)
#   B. Clone/update ~/Developer/dotfiles (if run outside a git clone)
#   C. Homebrew installation
#   D. Optional OneDrive install (with GUI setup pause) & ~/.ssh source selection
#
# Zen TUI Stages:
#   1. Apps & Command-Line Tools (Ghostty, Rex, Fastfetch, Starship + curated Brewfile)
#   2. Core & VPN Apps (builds & installs native Swift Core.app & VPN.app)
#   3. XDG Folders, Config Symlinks (into ~/Developer/dotfiles) & Legacy ~/ Cleanup
#   4. ~/.ssh setup (OneDrive dot-ssh, custom source folder, or local ~/.ssh)
#   5. Git & GitHub (machine-local identity, gh web login, SSH Keychain & GitHub keys)
#   6. macOS Settings (macos/settings.sh)
#   7. Privacy & Debloat (macos/debloat.sh + macos/agents.sh)
#   8. Remove Apple Apps (GarageBand, iMovie, Keynote, Numbers, Pages -> Trash, after asking)
#   9. Shell & Finish (default zsh, Rex as default terminal + manual reminders)
#
# Safe to run again: anything already done is skipped. Anything replaced is
# moved (never deleted) to $XDG_STATE_HOME/dotfiles/backup/<timestamp>/.
#
# Flags:
#   --uninstall    Revert symlinks, restore backups, reset macOS settings & agents to defaults
#   --purge-brew   With --uninstall: also uninstall Brewfile & Brewfile.apps packages
#   -y, --yes      With --uninstall: skip confirmation prompt (ideal for VM reset loops)
#   --plain        Classic line-by-line terminal output (skip Zen TUI)
#   --demo         Preview the Zen-mode animated TUI without modifying the system
#   -h, --help     Show this help
#
# Environment overrides:
#   CLOUD_ROOT               OneDrive sync root override (auto-detected under ~/Library/CloudStorage/OneDrive* or ~/OneDrive*)
#   CLOUD_SSH_DIR            Folder name inside OneDrive for ~/.ssh (default: dot-ssh)
#   DOTFILES_SKIP            Space-separated steps to skip:
#                            cloud brew apps configs ssh github macos debloat trash shell
#   DOTFILES_PLAIN=1         Disable the Zen TUI
#   DOTFILES_NONINTERACTIVE=1  Run without interactive prompts

set -uo pipefail
export HOMEBREW_NO_ENV_HINTS=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_CLEANUP_MAX_AGE_DAYS=7
export GIT_TERMINAL_PROMPT=0

# ---------------------------------------------------------------- Pre-TUI helpers

clt() {
  xcode-select -p >/dev/null 2>&1 && return 0
  printf '    Installing Apple Command Line Tools (git, compilers, python3): click Install in the window that opens.\n'
  xcode-select --install >/dev/null 2>&1 || true
  local sentinel="/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress"
  local saw_sentinel=0 waited=0
  until xcode-select -p >/dev/null 2>&1; do
    if [ -e "$sentinel" ]; then
      saw_sentinel=1
    elif [ "$saw_sentinel" = 1 ]; then
      sleep 10
      xcode-select -p >/dev/null 2>&1 && break
      printf '    ! Command Line Tools installation was cancelled or did not complete. Re-run install.sh and click Install.\n' >&2
      exit 1
    elif [ "$waited" -ge 120 ]; then
      printf '    ! Timed out waiting for Command Line Tools installation to start. Re-run install.sh and click Install.\n' >&2
      exit 1
    elif [ "$waited" -gt 0 ] && [ $((waited % 60)) -eq 0 ]; then
      printf '    Still waiting for Command Line Tools (click Install in the macOS popup)...\n'
    fi
    sleep 5
    waited=$((waited + 5))
  done
  printf '    ✓ Command Line Tools installed.\n'
}

# Bootstrap: if run via `curl ... | bash` or outside a git clone, install CLT,
# clone to ~/Developer/dotfiles, and re-exec from there.
REPO_URL="${DOTFILES_REPO_URL:-https://github.com/gmarques-x/dotfiles.git}"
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
  --uninstall    Revert symlinks, restore backups, reset macOS settings & re-enable agents
  --purge-brew   With --uninstall: also uninstall Brewfile & Brewfile.apps packages
  -y, --yes      With --uninstall: skip confirmation prompt (fast VM reset)
  --plain        Classic line-by-line output instead of the Zen TUI
  --demo         Preview the Zen-mode animated TUI without modifying the system
  -h, --help     Show this help

Environment variables:
  DOTFILES_INSTALL_ONEDRIVE=1|0
      Pre-answer the OneDrive installation prompt when OneDrive is not installed
  DOTFILES_SSH_MODE=onedrive|custom|local
      Skip the ~/.ssh source prompt (onedrive, custom folder, or local ~/.ssh)
  DOTFILES_SSH_SOURCE=path
      Custom SSH source folder path when DOTFILES_SSH_MODE=custom
  CLOUD_ROOT=path
      OneDrive sync root override (auto-detected at ~/Library/CloudStorage/OneDrive* or ~/OneDrive*)
  CLOUD_SSH_DIR=name
      OneDrive folder name for ~/.ssh (default: dot-ssh)
  OBSIDIAN_VAULT=path
      Obsidian Markdown vault path whose .obsidian links to ~/.config/obsidian (default: ~/Notes)
  DOTFILES_SKIP="cloud brew apps configs ssh github macos debloat trash shell"
      Space-separated steps to skip
  DOTFILES_PLAIN=1
      Disable the Zen TUI
  DOTFILES_NONINTERACTIVE=1
      Run without interactive prompts
EOF
}

PLAIN_FLAG="${PLAIN_FLAG:-0}" WORKER_FLAG="${WORKER_FLAG:-0}" DEMO_FLAG="${DEMO_FLAG:-0}"
UNINSTALL_FLAG="${UNINSTALL_FLAG:-0}" PURGE_BREW_FLAG="${PURGE_BREW_FLAG:-0}" YES_FLAG="${YES_FLAG:-0}"
PASS_ARGS=()
if [ "${DOTFILES_LIB_ONLY:-0}" != 1 ]; then
  for arg in "$@"; do
    case "$arg" in
      -h|--help) usage; exit 0 ;;
      --plain) PLAIN_FLAG=1 ;;
      --worker) WORKER_FLAG=1 ;;
      --demo) DEMO_FLAG=1 ;;
      --uninstall) UNINSTALL_FLAG=1; PASS_ARGS+=("--uninstall") ;;
      --purge-brew) PURGE_BREW_FLAG=1; PASS_ARGS+=("--purge-brew") ;;
      -y|--yes) YES_FLAG=1; PASS_ARGS+=("--yes") ;;
      *) PASS_ARGS+=("$arg") ;;
    esac
  done

  if [ "$DEMO_FLAG" = 1 ]; then
    command -v python3 >/dev/null 2>&1 || { printf 'python3 is required for --demo\n' >&2; exit 1; }
    exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "macOS Foundation Installer" --worker "$DOTFILES/install.sh" --demo
  fi
fi

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
XSTATE="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE="$XSTATE/dotfiles"
BACKUP="$STATE/backup/$(date +%Y%m%d-%H%M%S)"
CLOUD="$HOME/Library/CloudStorage"
CLOUD_ROOT="${CLOUD_ROOT:-}"
ONEDRIVE_APP="${ONEDRIVE_APP:-/Applications/OneDrive.app}"
REX_APP="${REX_APP:-/Applications/Rex.app}"
SSH_DIR_NAME="${CLOUD_SSH_DIR:-dot-ssh}"
SSH_MODE="${DOTFILES_SSH_MODE:-}"
SSH_SOURCE="${DOTFILES_SSH_SOURCE:-}"
SKIP=" ${DOTFILES_SKIP:-} "

# Tool seams for sandboxed unit tests
OPEN_BIN="${OPEN_BIN:-open}"
DEFAULTS_BIN="${DEFAULTS_BIN:-defaults}"
SUDO_BIN="${SUDO_BIN:-sudo}"
SWIFT_BIN="${SWIFT_BIN:-swift}"
SSH_ADD_BIN="${SSH_ADD_BIN:-ssh-add}"
SSH_AGENT_PROBE_TIMEOUT="${SSH_AGENT_PROBE_TIMEOUT:-5}"
SSH_ADD_TIMEOUT="${SSH_ADD_TIMEOUT:-10}"
BUILD_APP_BIN="${BUILD_APP_BIN:-$DOTFILES/apps/build-app.sh}"
APPS_INSTALL_DIR="${APPS_INSTALL_DIR:-/Applications}"
OBSIDIAN_VAULT="${OBSIDIAN_VAULT:-$HOME/Notes}"
OBSIDIAN_APP_SUPPORT="${OBSIDIAN_APP_SUPPORT:-$HOME/Library/Application Support/obsidian}"
OBSIDIAN_APP="${OBSIDIAN_APP:-/Applications/Obsidian.app}"

pretty() { printf '%s' "${1/#"$HOME"/\~}"; }
expand_user_path() {
  local p="$1"
  # Trim leading/trailing whitespace
  p="${p#"${p%%[![:space:]]*}"}"
  p="${p%"${p##*[![:space:]]}"}"
  case "$p" in
    "~") p="$HOME" ;;
    "~/"*) p="$HOME/${p#"~/"}" ;;
  esac
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do
    p="${p%/}"
  done
  printf '%s' "$p"
}
skip() {
  local s="${DOTFILES_SKIP:-}"
  [ -z "$s" ] && [ "${DOTFILES_SKIP+x}" != "x" ] && s="${SKIP:-}"
  case " $s " in *" $1 "*) return 0 ;; esac
  return 1
}

# macos_accessibility_pane [PRODUCT_VERSION]: returns the Privacy & Security pane
# name for global hotkey / event-tap permissions across macOS releases:
#   macOS <= 26     -> Accessibility
#   macOS 27.0-27.2 -> Device Control and Data Access
#   macOS 27.3+     -> System & App Protection Override
macos_accessibility_pane() {
  local ver="${1:-}" major="" minor="0"
  if [ -z "$ver" ] && command -v sw_vers >/dev/null 2>&1; then
    ver="$(sw_vers -productVersion 2>/dev/null || true)"
  fi
  major="${ver%%.*}"
  case "$ver" in
    *.*) minor="${ver#*.}"; minor="${minor%%.*}" ;;
  esac
  [ -n "$minor" ] || minor="0"
  case "$major:$minor" in
    *[!0-9:]*) printf 'Accessibility'; return 0 ;;
  esac
  if [ -z "$major" ] || [ "$major" -lt 27 ]; then
    printf 'Accessibility'
  elif [ "$major" -eq 27 ] && [ "$minor" -lt 3 ]; then
    printf 'Device Control and Data Access'
  else
    printf 'System & App Protection Override'
  fi
}

# set_default_terminal_rex [APP_PATH]: registers Rex.app as the macOS system-wide
# default handler for terminal UTIs (.command, .sh, .zsh, Unix executables) and
# terminal URL schemes (ssh, telnet, x-man-page).
set_default_terminal_rex() {
  local app="${1:-$REX_APP}"
  [ -d "$app" ] || return 2
  [ -f "$DOTFILES/macos/default-terminal.swift" ] || return 1
  if ! command -v "$SWIFT_BIN" >/dev/null 2>&1 && [ ! -x "$SWIFT_BIN" ]; then
    return 1
  fi
  "$SWIFT_BIN" "$DOTFILES/macos/default-terminal.swift" "$app" >/dev/null 2>&1
}

# install_native_apps: builds and installs Core.app, VPN.app, Files.app, Editor.app, and/or CommandCenter.app via $BUILD_APP_BIN
# into $APPS_INSTALL_DIR (skippable via DOTFILES_SKIP="... apps ...").
# Optional positional arguments restrict which apps are built (default: Core VPN Files Editor CommandCenter).
install_native_apps() {
  if skip apps; then
    skipped
    return 0
  fi
  local apps_to_install=()
  if [ "$#" -gt 0 ]; then
    apps_to_install=("$@")
  else
    apps_to_install=(Core VPN Files Editor CommandCenter)
  fi
  if [ ! -f "$BUILD_APP_BIN" ]; then
    tui_task_warn "Core & VPN Apps" "build script missing: $(pretty "$BUILD_APP_BIN")"
    return 0
  fi
  if [ "$BUILD_APP_BIN" = "$DOTFILES/apps/build-app.sh" ] && ! command -v "$SWIFT_BIN" >/dev/null 2>&1 && [ ! -x "$SWIFT_BIN" ]; then
    tui_task_warn "Core & VPN Apps" "swift toolchain not found"
    return 0
  fi
  local app rc build_log="" line=""
  build_log="$(mktemp "${TMPDIR:-/tmp}/dotfiles-build-app.XXXXXX" 2>/dev/null || true)"
  for app in "${apps_to_install[@]}"; do
    tui_task_start "Building & installing ${app}.app"
    tui_detail "Compiling ${app} in release mode (first build may take a minute)..."
    rc=0
    if [ -x "$BUILD_APP_BIN" ]; then
      APPS_INSTALL_DIR="$APPS_INSTALL_DIR" "$BUILD_APP_BIN" "$app" --release --install >"${build_log:-/dev/null}" 2>&1 || rc=$?
    else
      APPS_INSTALL_DIR="$APPS_INSTALL_DIR" bash "$BUILD_APP_BIN" "$app" --release --install >"${build_log:-/dev/null}" 2>&1 || rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
      tui_task_done "Building & installing ${app}.app" "$(pretty "$APPS_INSTALL_DIR/${app}.app")"
    else
      if [ -n "$build_log" ] && [ -s "$build_log" ]; then
        warn "${app}.app build output (tail):"
        while IFS= read -r line; do
          info "  $line"
        done < <(tail -n 12 "$build_log")
      fi
      tui_task_warn "Building & installing ${app}.app" "failed (exit $rc)"
    fi
  done
  [ -n "$build_log" ] && rm -f "$build_log"
  return 0
}

# ---------------------------------------------------------------- OneDrive detection

# detect_onedrive_roots: prints existing OneDrive sync root directories (one per line)
# in priority order: explicit CLOUD_ROOT, ~/Library/CloudStorage/OneDrive*, ~/OneDrive*.
detect_onedrive_roots() {
  local seen="|" d="" real="" cands=()
  [ -n "${CLOUD_ROOT:-}" ] && cands+=("$(expand_user_path "$CLOUD_ROOT")")
  for d in "$CLOUD"/OneDrive* "$HOME"/OneDrive "$HOME"/OneDrive*; do
    [ -d "$d" ] && cands+=("$d")
  done
  for d in "${cands[@]+"${cands[@]}"}"; do
    [ -d "$d" ] || continue
    real="$(cd -P "$d" 2>/dev/null && pwd -P || printf '%s' "$d")"
    case "$seen" in
      *"|$real|"*) continue ;;
    esac
    seen="${seen}${real}|"
    printf '%s\n' "$d"
  done
}

# detect_onedrive_root: prints the first detected OneDrive root directory, or returns 1.
detect_onedrive_root() {
  local first=""
  first="$(detect_onedrive_roots | head -n 1)"
  [ -n "$first" ] || return 1
  printf '%s\n' "$first"
}

# detect_onedrive_ssh_dir: prints the first detected <OneDrive>/<SSH_DIR_NAME> directory,
# or returns 1 if no OneDrive root contains $SSH_DIR_NAME.
detect_onedrive_ssh_dir() {
  local root=""
  while IFS= read -r root; do
    [ -n "$root" ] || continue
    if [ -d "$root/$SSH_DIR_NAME" ]; then
      printf '%s\n' "$root/$SSH_DIR_NAME"
      return 0
    fi
  done < <(detect_onedrive_roots)
  return 1
}

find_brew() {
  if [ -x /opt/homebrew/bin/brew ]; then
    printf '/opt/homebrew/bin/brew'
  elif [ -x /usr/local/bin/brew ]; then
    printf '/usr/local/bin/brew'
  fi
}

# Pre-TUI bootstrap:
#   1. Apple Command Line Tools
#   2. Homebrew
#   3. Optional OneDrive install (with GUI setup pause) & ~/.ssh source selection
# Then enter the Zen TUI (unless --plain or non-interactive).
bootstrap_prereqs() {
  [ "$(uname -s)" = "Darwin" ] || { printf '✗ this installer is for macOS\n' >&2; exit 1; }
  [ "$(id -u)" -ne 0 ] || { printf '✗ run this as yourself, not with sudo\n' >&2; exit 1; }

  local b="" dim="" g="" y="" c="" n=""
  if [ -t 1 ]; then
    b=$'\033[1m' dim=$'\033[2m' g=$'\033[32m' y=$'\033[33m' c=$'\033[36m' n=$'\033[0m'
  fi

  printf '%sdotfiles%s  %s%s%s\n' "$b" "$n" "$dim" "$(pretty "$DOTFILES")" "$n"

  # A. Command Line Tools
  printf '\n%s==> Bootstrap 1/3: Apple Command Line Tools%s\n' "$b$c" "$n"
  if xcode-select -p >/dev/null 2>&1; then
    printf '    %s✓%s Command Line Tools ready\n' "$g" "$n"
  else
    clt
  fi

  # B. Homebrew
  printf '\n%s==> Bootstrap 2/3: Homebrew%s\n' "$b$c" "$n"
  BREW="$(find_brew)"
  if [ -n "$BREW" ]; then
    printf '    %s✓%s Homebrew ready (%s)\n' "$g" "$n" "$BREW"
  else
    printf '    Installing Homebrew (asks for your Mac password)...\n'
    local hb_tmp=""
    hb_tmp="$(mktemp)" || { printf '✗ Could not create temp file\n' >&2; exit 1; }
    if ! curl --connect-timeout 15 --max-time 60 -fsSL \
        https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$hb_tmp" || [ ! -s "$hb_tmp" ]; then
      rm -f "$hb_tmp"
      printf '✗ Could not download Homebrew installer\n' >&2
      exit 1
    fi
    /bin/bash "$hb_tmp" </dev/tty || { rm -f "$hb_tmp"; printf '✗ Homebrew install failed\n' >&2; exit 1; }
    rm -f "$hb_tmp"
    BREW="$(find_brew)"
    [ -x "$BREW" ] || { printf '✗ Homebrew binary not found after installation\n' >&2; exit 1; }
    printf '    %s✓%s Homebrew installed\n' "$g" "$n"
  fi
  eval "$("$BREW" shellenv)"

  # C. OneDrive & ~/.ssh Source
  printf '\n%s==> Bootstrap 3/3: OneDrive & ~/.ssh Source%s\n' "$b$c" "$n"
  if skip cloud; then
    printf '    %s– skipped (DOTFILES_SKIP)%s\n' "$dim" "$n"
  elif [ -n "$SSH_MODE" ] && [ "$SSH_MODE" != "onedrive" ]; then
    if [ "$SSH_MODE" = "custom" ] && [ -n "$SSH_SOURCE" ]; then
      SSH_SOURCE="$(expand_user_path "$SSH_SOURCE")"
      printf '    %s✓%s Using custom SSH source folder (%s)\n' "$g" "$n" "$(pretty "$SSH_SOURCE")"
    else
      SSH_MODE="local"
      SSH_SOURCE=""
      printf '    %s✓%s Using local ~/.ssh folder\n' "$g" "$n"
    fi
  else
    local onedrive_ready=0 install_onedrive="" detected_od_root="" detected_od_ssh=""
    if [ -d "$ONEDRIVE_APP" ]; then
      onedrive_ready=1
      printf '    %s✓%s OneDrive is already installed\n' "$g" "$n"
    else
      if [ -n "${DOTFILES_INSTALL_ONEDRIVE:-}" ]; then
        case "$(printf '%s' "$DOTFILES_INSTALL_ONEDRIVE" | tr '[:upper:]' '[:lower:]')" in
          1|y|yes|true) install_onedrive=1 ;;
          *) install_onedrive=0 ;;
        esac
      elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
        install_onedrive=0
      else
        printf '    %sOneDrive is not installed — install OneDrive now? [Y/n]:%s ' "$b" "$n" >/dev/tty
        IFS= read -r REPLY </dev/tty || REPLY=""
        case "$REPLY" in
          [Nn]*) install_onedrive=0 ;;
          *)     install_onedrive=1 ;;
        esac
      fi

      if [ "$install_onedrive" = 1 ]; then
        local od_cmd=install
        "$BREW" list --cask onedrive >/dev/null 2>&1 && od_cmd=reinstall
        printf '    Fetching & installing OneDrive (asks for your Mac password)...\n'
        "$BREW" "$od_cmd" --cask onedrive </dev/tty || { printf '✗ Could not install OneDrive\n' >&2; exit 1; }
        printf '    %s✓%s OneDrive installed\n' "$g" "$n"
        onedrive_ready=1

        if [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
          "$OPEN_BIN" -a "OneDrive" >/dev/null 2>&1 || printf '    %s!%s Open OneDrive from /Applications\n' "$y" "$n"
          printf '\n'
          printf '    %sOneDrive is opening — finish GUI setup before continuing:%s\n' "$b" "$n"
          printf '      1. Sign in to OneDrive and finish choosing your OneDrive folder\n'
          printf '      2. Wait for %s to sync (mark "Always Keep on This Device" if Files On-Demand is enabled)\n' "$SSH_DIR_NAME"
          while :; do
            printf '\n    %sPress Return once OneDrive GUI setup is finished (or type skip):%s ' "$b" "$n" >/dev/tty
            IFS= read -r REPLY </dev/tty || REPLY=""
            case "$REPLY" in
              skip|SKIP|Skip|continue|CONTINUE|Continue)
                printf '    %s!%s Continuing without waiting for OneDrive folder sync.\n' "$y" "$n"
                break ;;
            esac
            if detected_od_root="$(detect_onedrive_root)"; then
              printf '    %s✓%s OneDrive folder detected (%s)\n' "$g" "$n" "$(pretty "$detected_od_root")"
              break
            fi
            printf '    %s!%s No OneDrive folder detected yet — finish signing in and press Return, or type skip.\n' "$y" "$n"
          done
        fi
      else
        printf '    %s–%s Skipped OneDrive installation\n' "$dim" "$n"
      fi
    fi

    if [ "$onedrive_ready" = 1 ]; then
      detected_od_ssh="$(detect_onedrive_ssh_dir 2>/dev/null || true)"
      if [ -n "$detected_od_ssh" ]; then
        detected_od_root="$(dirname "$detected_od_ssh")"
      else
        detected_od_root="$(detect_onedrive_root 2>/dev/null || true)"
      fi
    fi

    if [ "$SSH_MODE" = "onedrive" ]; then
      if [ -n "$detected_od_ssh" ]; then
        CLOUD_ROOT="$detected_od_root"
        SSH_SOURCE="$detected_od_ssh"
        printf '    %s✓%s Using OneDrive %s (%s)\n' "$g" "$n" "$SSH_DIR_NAME" "$(pretty "$SSH_SOURCE")"
      elif [ -n "$detected_od_root" ]; then
        CLOUD_ROOT="$detected_od_root"
        SSH_SOURCE="$CLOUD_ROOT/$SSH_DIR_NAME"
        printf '    %s!%s OneDrive folder found (%s), %s will be created\n' "$y" "$n" "$(pretty "$CLOUD_ROOT")" "$SSH_DIR_NAME"
      else
        printf '    %s!%s OneDrive folder not detected yet; continuing\n' "$y" "$n"
      fi
    elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || ! { [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; }; then
      if [ -n "$detected_od_ssh" ]; then
        CLOUD_ROOT="$detected_od_root"
        SSH_MODE="onedrive"
        SSH_SOURCE="$detected_od_ssh"
      elif [ -n "$SSH_SOURCE" ]; then
        SSH_MODE="custom"
        SSH_SOURCE="$(expand_user_path "$SSH_SOURCE")"
      else
        SSH_MODE="local"
        SSH_SOURCE=""
      fi
    else
      local prompt_custom=0
      if [ "$onedrive_ready" = 1 ] && [ -n "$detected_od_ssh" ]; then
        printf '    %s✓%s Found OneDrive %s folder: %s\n' "$g" "$n" "$SSH_DIR_NAME" "$(pretty "$detected_od_ssh")"
        printf '\n    %sHow should ~/.ssh be set up?%s\n' "$b" "$n"
        printf '      1  Map OneDrive %s to ~/.ssh (~/.ssh -> %s)\n' "$SSH_DIR_NAME" "$(pretty "$detected_od_ssh")"
        printf '      2  Use another source folder (symlink ~/.ssh -> <path>)\n'
        printf '      3  Use a local ~/.ssh folder (not mapped from anywhere)\n'
        printf '    %sChoice [1/2/3] [1]:%s ' "$b" "$n" >/dev/tty
        IFS= read -r REPLY </dev/tty || REPLY=""
        case "$REPLY" in
          2|custom|Custom|CUSTOM)
            prompt_custom=1 ;;
          3|local|Local|LOCAL)
            SSH_MODE="local"
            SSH_SOURCE=""
            printf '    %s✓%s Using local ~/.ssh folder\n' "$g" "$n" ;;
          *)
            CLOUD_ROOT="$detected_od_root"
            SSH_MODE="onedrive"
            SSH_SOURCE="$detected_od_ssh"
            printf '    %s✓%s Mapping ~/.ssh -> %s\n' "$g" "$n" "$(pretty "$SSH_SOURCE")" ;;
        esac
      else
        if [ "$onedrive_ready" = 1 ]; then
          if [ -n "$detected_od_root" ]; then
            printf '    %s!%s OneDrive folder found (%s), but no %s folder was found inside it.\n' \
              "$y" "$n" "$(pretty "$detected_od_root")" "$SSH_DIR_NAME"
          else
            printf '    %s!%s OneDrive is installed, but no synced OneDrive folder with %s was detected.\n' \
              "$y" "$n" "$SSH_DIR_NAME"
          fi
        fi
        printf '\n    %sHow should ~/.ssh be set up?%s\n' "$b" "$n"
        if [ "$onedrive_ready" = 1 ] && [ -n "$detected_od_root" ]; then
          printf '      1  Create & map OneDrive %s (~/.ssh -> %s)\n' "$SSH_DIR_NAME" "$(pretty "$detected_od_root/$SSH_DIR_NAME")"
          printf '      2  Use another source folder (symlink ~/.ssh -> <path>)\n'
          printf '      3  Use a local ~/.ssh folder (not mapped from anywhere)\n'
          printf '    %sChoice [1/2/3] [3]:%s ' "$b" "$n" >/dev/tty
          IFS= read -r REPLY </dev/tty || REPLY=""
          case "$REPLY" in
            1|onedrive|OneDrive|ONEDRIVE)
              CLOUD_ROOT="$detected_od_root"
              SSH_MODE="onedrive"
              SSH_SOURCE="$detected_od_root/$SSH_DIR_NAME"
              printf '    %s✓%s Will create and map ~/.ssh -> %s\n' "$g" "$n" "$(pretty "$SSH_SOURCE")" ;;
            2|custom|Custom|CUSTOM)
              prompt_custom=1 ;;
            *)
              SSH_MODE="local"
              SSH_SOURCE=""
              printf '    %s✓%s Using local ~/.ssh folder\n' "$g" "$n" ;;
          esac
        else
          printf '      1  Use a custom source folder (symlink ~/.ssh -> <path>)\n'
          printf '      2  Use a local ~/.ssh folder (not mapped from anywhere)\n'
          printf '    %sChoice [1/2] [2]:%s ' "$b" "$n" >/dev/tty
          IFS= read -r REPLY </dev/tty || REPLY=""
          case "$REPLY" in
            1|custom|Custom|CUSTOM)
              prompt_custom=1 ;;
            *)
              SSH_MODE="local"
              SSH_SOURCE=""
              printf '    %s✓%s Using local ~/.ssh folder\n' "$g" "$n" ;;
          esac
        fi
      fi

      if [ "$prompt_custom" = 1 ]; then
        while :; do
          printf '    %sPath to your SSH source folder (e.g. ~/OneDrive/dot-ssh):%s ' "$b" "$n" >/dev/tty
          IFS= read -r raw_path </dev/tty || raw_path=""
          custom_path="$(expand_user_path "$raw_path")"
          if [ -z "$custom_path" ]; then
            printf '    %s!%s Empty path — falling back to local ~/.ssh folder.\n' "$y" "$n"
            SSH_MODE="local"
            SSH_SOURCE=""
            break
          elif [ -d "$custom_path" ]; then
            SSH_MODE="custom"
            SSH_SOURCE="$custom_path"
            printf '    %s✓%s Using custom SSH source folder: %s\n' "$g" "$n" "$(pretty "$SSH_SOURCE")"
            break
          else
            printf '    %s!%s %s does not exist yet. Create it? [Y/n/retry]:%s ' "$y" "$n" "$(pretty "$custom_path")" "$b" >/dev/tty
            IFS= read -r mk_ans </dev/tty || mk_ans=""
            case "$mk_ans" in
              [Rr]*) continue ;;
              [Nn]*)
                SSH_MODE="local"
                SSH_SOURCE=""
                printf '    %s✓%s Using local ~/.ssh folder\n' "$g" "$n"
                break ;;
              *)
                SSH_MODE="custom"
                SSH_SOURCE="$custom_path"
                printf '    %s✓%s Will create and link ~/.ssh -> %s\n' "$g" "$n" "$(pretty "$SSH_SOURCE")"
                break ;;
            esac
          fi
        done
      fi
    fi
  fi
  export CLOUD_ROOT
  export DOTFILES_SSH_MODE="$SSH_MODE"
  export DOTFILES_SSH_SOURCE="$SSH_SOURCE"
}

if [ "${DOTFILES_LIB_ONLY:-0}" != 1 ] && [ "$WORKER_FLAG" = 0 ]; then
  if [ "$UNINSTALL_FLAG" = 0 ]; then
    bootstrap_prereqs
  fi

  # Enter the Zen TUI unless disabled.
  if [ "$PLAIN_FLAG" = 0 ] && [ -z "${DOTFILES_PLAIN:-}" ] && \
     [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -t 1 ] && (: </dev/tty) 2>/dev/null && \
     command -v python3 >/dev/null 2>&1 && [ -f "$DOTFILES/bin/install-tui.py" ]; then
    tui_sub="macOS Foundation Installer"
    [ "$UNINSTALL_FLAG" = 1 ] && tui_sub="Uninstall & Reset to Defaults"
    if [ "${#PASS_ARGS[@]}" -gt 0 ]; then
      exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "$tui_sub" --worker "$DOTFILES/install.sh" "${PASS_ARGS[@]}"
    else
      exec python3 "$DOTFILES/bin/install-tui.py" --title "dotfiles" --subtitle "$tui_sub" --worker "$DOTFILES/install.sh"
    fi
  fi
fi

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
  python3 -B -c "import json,sys; d=json.loads(sys.stdin.read()); $expr" <<<"$json"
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
    onedrive) return 0 ;;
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

# ---------------------------------------------------------------- Output & step tracker

if [ "$TUI_MODE" = 0 ] && [ -t 1 ]; then
  B=$'\033[1m' DIM=$'\033[2m' G=$'\033[32m' Y=$'\033[33m' R=$'\033[31m' C=$'\033[36m' N=$'\033[0m'
else
  B="" DIM="" G="" Y="" R="" C="" N=""
fi

STEPS=(
  "Apps & Command-Line Tools"
  "Core & VPN Apps"
  "XDG Folders & Configs"
  "~/.ssh Setup"
  "Git & GitHub"
  "macOS Settings"
  "Privacy & Debloat"
  "Remove Apple Apps"
  "Shell & Finish"
)
STATUS=() CUR=-1 STEP_WARN=0 STEP_SKIP=0

emit_init() {
  [ "$TUI_MODE" = 1 ] || return 0
  local steps_json="" s sub="macOS Foundation Installer"
  [ "$UNINSTALL_FLAG" = 1 ] && sub="Uninstall & Reset to Defaults"
  for s in "${STEPS[@]}"; do
    [ -n "$steps_json" ] && steps_json+=","
    steps_json+="\"$(json_esc "$s")\""
  done
  emit "{\"type\":\"init\",\"title\":\"dotfiles\",\"subtitle\":\"$(json_esc "$sub")\",\"steps\":[$steps_json]}"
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
    local bp="" note="Reboot recommended — restart your Mac to apply all macOS settings and background agents."
    if [ "$UNINSTALL_FLAG" = 1 ]; then
      note="Reset complete — log out/reboot if needed, or re-run ./install.sh to test a fresh install."
    else
      [ -d "$BACKUP" ] && bp="$(pretty "$BACKUP")"
    fi
    emit "{\"type\":\"done\",\"backup\":\"$(json_esc "$bp")\",\"reboot\":true,\"reboot_note\":\"$(json_esc "$note")\"}"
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

link_ssh_target() {
  local home="$1" target="$2" shown
  shown="$(pretty "$home")"
  if [ ! -d "$target" ]; then
    warn "$(pretty "$target") doesn't exist yet; creating it"
    mkdir -p "$target" || die "could not create $target"
  fi
  if ! run_with_timeout 30 find "$target" -type f -exec cat {} + >/dev/null 2>&1; then
    warn "timed out waiting for $(pretty "$target") to sync; ensure files are available locally"
  fi
  mkdir -p "$(dirname "$home")"
  if [ -d "$home" ] && [ ! -L "$home" ]; then
    cp -Rn "$home/." "$target/" 2>/dev/null \
      || info "files already in $(pretty "$target") were kept; the old $shown is in the backup"
    backup "$home" || die "could not back up $shown"
  elif [ -L "$home" ]; then
    backup "$home" || die "could not move the old $shown link"
  fi
  ln -s "$target" "$home" || die "could not link $shown"
  mkdir -p "$STATE"
  printf '%s\n' "$target" > "$STATE/ssh-source"
  ok "$shown → $(pretty "$target")"
}

link_to_cloud() {
  link_ssh_target "$1" "$CLOUD_ROOT/$2"
}

# probe_ssh_agent: verifies SSH_AUTH_SOCK responds within $SSH_AGENT_PROBE_TIMEOUT
# seconds (guards against macOS launchd sockets where com.openssh.ssh-agent is
# crash-looping so connect() succeeds but read() blocks forever).
# Returns: 0 = responsive, 124 = hung/timed out, 2 = missing/unreachable.
probe_ssh_agent() {
  [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "$SSH_AUTH_SOCK" ] || return 2
  local rc=0
  run_with_timeout "$SSH_AGENT_PROBE_TIMEOUT" "$SSH_ADD_BIN" -l </dev/null >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0|1) return 0 ;;
    124) return 124 ;;
    *)   return 2 ;;
  esac
}

# add_ssh_key_to_agent KEY: adds KEY to the SSH agent and macOS Keychain without
# hanging if SSH_AUTH_SOCK is backed by a crash-looping/unresponsive agent.
add_ssh_key_to_agent() {
  local key="$1" probe_rc=0 add_rc=0
  probe_ssh_agent || probe_rc=$?
  if [ "$probe_rc" -eq 124 ]; then
    warn "ssh-agent socket is unresponsive (com.openssh.ssh-agent may be crash-looping); skipped ssh-add"
    add_manual_action \
      "Fix unresponsive macOS ssh-agent" \
      "ssh-add -l" \
      "Run: env -u HOME /usr/bin/ssh-agent -d  (check stderr for ~/.ssh/agent errors, then Ctrl-C)" \
      "If ~/.ssh is symlinked into OneDrive/CloudStorage, macOS 26+ ssh-agent -l can fail to bind ~/.ssh/agent/s.* (exit 255)" \
      "Once ssh-agent responds, run: ssh-add --apple-use-keychain $(pretty "$key")"
    return 1
  elif [ "$probe_rc" -ne 0 ]; then
    warn "ssh-agent is not reachable; skipped ssh-add (ssh will ask for your key on first use)"
    return 1
  fi

  run_with_timeout "$SSH_ADD_TIMEOUT" \
    env SSH_ASKPASS=/usr/bin/false SSH_ASKPASS_REQUIRE=force \
    "$SSH_ADD_BIN" --apple-use-keychain "$key" </dev/null >/dev/null 2>&1 || add_rc=$?
  if [ "$add_rc" -eq 0 ]; then
    ok "key in the agent and Keychain"
    return 0
  elif [ "$add_rc" -eq 124 ]; then
    warn "ssh-add timed out waiting on ssh-agent; skipped (ssh will ask for it on first use)"
    return 1
  elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null && \
       with_tty "Adding SSH key to macOS Keychain" "$SSH_ADD_BIN" --apple-use-keychain "$key"; then
    ok "key in the agent and Keychain"
    return 0
  else
    warn "could not add the key to the agent; ssh will ask for it on first use"
    return 1
  fi
}

# ---------------------------------------------------------------- Brewfile catalog helpers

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

default_selected_tokens() {
  printf '%s\n' "core" "vpn" "files" "editor"
  _brewfile_tokens "$DOTFILES/Brewfile.apps"
  _brewfile_tokens "$DOTFILES/Brewfile"
}

build_checklist_items_json() {
  local saved_file="${1:-}"
  python3 -B - "$DOTFILES/Brewfile.apps" "$DOTFILES/Brewfile" "$saved_file" <<'PY'
import json, os, re, sys

apps_path, cli_path, saved_file = sys.argv[1:4]
line_re = re.compile(r'^\s*(brew|cask)\s+"([^"]+)"(?:\s*#\s*(.*))?$')
cat_re = re.compile(r'^\s*#\s*[─-]+\s*(.+?)\s*$')

saved = None
if saved_file and os.path.isfile(saved_file):
    with open(saved_file, "r", encoding="utf-8") as f:
        saved = {ln.strip() for ln in f if ln.strip()}

native_apps = [
    ("core", "Core", "Core.app: Hyperkey, Window Manager, App Launcher & Cmd+Tab Switcher"),
    ("vpn", "VPN", "VPN.app: WireGuard menu-bar manager (.conf & .conf.enc)"),
    ("files", "Files", "Files.app: Multi-pane tree file manager & Finder replacement"),
    ("editor", "Editor", "Editor.app: Multi-pane code & text editor with syntax highlighting"),
    ("command-center", "Command Center", "CommandCenter.app: Native Activity Monitor, Network Speed Test & Unified Console"),
]

items = []
for tok, label, desc in native_apps:
    checked = (tok in saved) if saved is not None else True
    items.append({
        "id": tok,
        "label": label,
        "description": desc,
        "category": "Native Apps",
        "selected": checked,
    })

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
            checked = (tok in saved) if saved is not None else True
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

# ---------------------------------------------------------------- Git & Statusline helpers

setup_git_config_dir() {
  local git_dir="$CONFIG/git"
  if [ -L "$git_dir" ]; then
    backup "$git_dir" || die "could not back up legacy $git_dir symlink"
  fi
  mkdir -p "$git_dir" || die "could not create $git_dir"
  if [ ! -f "$git_dir/local" ] && [ -f "$DOTFILES/git/local" ]; then
    cp "$DOTFILES/git/local" "$git_dir/local" 2>/dev/null || true
  fi
  if [ ! -f "$git_dir/allowed_signers" ] && [ -f "$DOTFILES/git/allowed_signers" ]; then
    cp "$DOTFILES/git/allowed_signers" "$git_dir/allowed_signers" 2>/dev/null || true
  fi
  link "$DOTFILES/git/config" "$git_dir/config"
  link "$DOTFILES/git/ignore" "$git_dir/ignore"
  link "$DOTFILES/git/theme"  "$git_dir/theme"
}

setup_custom_themes_dir() {
  local src="$DOTFILES/themes/custom" dest="$DATA/dotfiles/themes" wp="" wp_base=""
  mkdir -p "$src/wallpapers" "$DATA/dotfiles" || die "could not create custom themes directory"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    if [ -f "$dest/user-themes.json" ] && [ ! -f "$src/user-themes.json" ]; then
      cp -p "$dest/user-themes.json" "$src/user-themes.json" 2>/dev/null || true
    fi
    if [ -d "$dest/wallpapers" ]; then
      for wp in "$dest/wallpapers"/*; do
        [ -f "$wp" ] || continue
        wp_base="$(basename "$wp")"
        [ -e "$src/wallpapers/$wp_base" ] || cp -p "$wp" "$src/wallpapers/$wp_base" 2>/dev/null || true
      done
    fi
  fi
  link "$src" "$dest"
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

apply_agy_statusline_config() {
  local cfg="$HOME/.gemini/antigravity-cli/settings.json" rc=0
  mkdir -p "$(dirname "$cfg")" || { warn "could not create $(pretty "$(dirname "$cfg")")"; return 0; }
  python3 -B - "$cfg" <<'PY' || rc=$?
import json, os, sys

cfg_path = sys.argv[1]
want_status = {
    "type": "command",
    "command": "~/.local/bin/agy-statusline",
    "padding": 0,
    "enabled": True,
    "stack_with_default": False,
}

try:
    data = {}
    if os.path.exists(cfg_path):
        with open(cfg_path, "r", encoding="utf-8") as f:
            raw = f.read().strip()
        if raw:
            data = json.loads(raw)
            if not isinstance(data, dict):
                raise ValueError("top-level JSON value must be an object")

    if data.get("statusLine") != want_status:
        data["statusLine"] = want_status
        tmp = f"{cfg_path}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp, cfg_path)
except Exception as exc:
    sys.stderr.write(f"antigravity-cli/settings.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Antigravity CLI statusline configured"
  else
    warn "could not update Antigravity CLI statusline"
  fi
}

# Register the mcp-for-blender MCP server in ~/.gemini/config/mcp_config.json
# when Blender.app is installed, preserving existing mcpServers non-destructively.
apply_blender_mcp_config() {
  local blender_app="${BLENDER_APP_PATH:-/Applications/Blender.app}"
  [ -d "$blender_app" ] || return 0
  local gdir="$HOME/.gemini/config" uvx_bin="${UVX_BIN:-}" rc=0
  mkdir -p "$gdir" || { warn "could not create $(pretty "$gdir")"; return 0; }
  if [ -z "$uvx_bin" ]; then
    uvx_bin="$(command -v uvx 2>/dev/null || printf '/opt/homebrew/bin/uvx')"
  fi
  python3 -B - "$gdir/mcp_config.json" "$uvx_bin" <<'PY' || rc=$?
import json, os, sys

dst_mcp, uvx_bin = sys.argv[1:3]

try:
    cur_mcp = {}
    if os.path.exists(dst_mcp):
        with open(dst_mcp, "r", encoding="utf-8") as f:
            raw = f.read().strip()
        if raw:
            cur_mcp = json.loads(raw)
            if not isinstance(cur_mcp, dict):
                raise ValueError("top-level JSON value must be an object")

    servers = cur_mcp.get("mcpServers")
    if servers is None:
        servers = {}
        cur_mcp["mcpServers"] = servers
    if not isinstance(servers, dict):
        raise ValueError("mcpServers must be an object")

    blender_server = {
        "command": uvx_bin,
        "args": ["mcp-for-blender"],
        "env": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"},
    }
    if servers.get("blender") != blender_server:
        servers["blender"] = blender_server
        tmp = f"{dst_mcp}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(cur_mcp, f, indent=2)
            f.write("\n")
        os.replace(tmp, dst_mcp)
except Exception as exc:
    sys.stderr.write(f"mcp_config.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Blender MCP server configured in $(pretty "$gdir/mcp_config.json")"
  else
    warn "could not update $(pretty "$gdir/mcp_config.json") (check JSON syntax)"
  fi
}

# Install and enable the MCP for Blender addon in Blender's user addons directory
# when Blender is installed, preserving existing user preferences and skipping
# network/writes when already enabled.
apply_blender_mcp_addon() {
  local blender_app="${BLENDER_APP_PATH:-/Applications/Blender.app}"
  [ -d "$blender_app" ] || return 0
  local blender_bin uvx_bin addon_url pgrep_bin probe_out="" status="" addons_dir="" version_tag=""
  local blender_cfg_base="$HOME/Library/Application Support/Blender"
  blender_bin="${BLENDER_BIN:-$blender_app/Contents/MacOS/Blender}"
  if [ ! -x "$blender_bin" ]; then
    warn "Blender executable not found at $(pretty "$blender_bin")"
    return 0
  fi
  uvx_bin="${UVX_BIN:-$(command -v uvx 2>/dev/null || printf '/opt/homebrew/bin/uvx')}"
  addon_url="${BLENDER_ADDON_URL:-https://raw.githubusercontent.com/ahujasid/mcp-for-blender/main/addon.py}"
  pgrep_bin="${PGREP_BIN:-pgrep}"

  local probe_py
  probe_py='import addon_utils, bpy
names = {"MCP for Blender", "Blender MCP"}
enabled = {a.module for a in bpy.context.preferences.addons}
found = any(m.__name__ in enabled and addon_utils.module_bl_info(m).get("name") in names for m in addon_utils.modules(refresh=True))
print("DOTFILES_MCP_STATUS:" + ("enabled" if found else "missing"))
print("DOTFILES_MCP_ADDONS:" + (bpy.utils.user_resource("SCRIPTS", path="addons", create=False) or ""))
print("DOTFILES_MCP_VER:" + f"{bpy.app.version[0]}.{bpy.app.version[1]}")'

  probe_out="$(BLENDERMCP_NO_UPDATE_CHECK=1 run_with_timeout 60 "$blender_bin" --background --python-expr "$probe_py" 2>/dev/null || true)"
  status="$(printf '%s\n' "$probe_out" | awk -F: '/^DOTFILES_MCP_STATUS:/{print $2; exit}')"
  addons_dir="$(printf '%s\n' "$probe_out" | sed -n 's/^DOTFILES_MCP_ADDONS://p' | head -n 1)"
  version_tag="$(printf '%s\n' "$probe_out" | awk -F: '/^DOTFILES_MCP_VER:/{print $2; exit}')"

  if [ "$status" = "enabled" ]; then
    ok "Blender MCP addon enabled in Blender"
    return 0
  fi
  if [ -z "$addons_dir" ]; then
    warn "could not determine Blender addons directory"
    return 0
  fi
  if "$pgrep_bin" -xi blender >/dev/null 2>&1; then
    warn "Blender is running; close Blender and rerun, or enable MCP for Blender in Settings > Add-ons"
    return 0
  fi

  local installed=0
  if [ -x "$uvx_bin" ]; then
    if run_with_timeout 60 "$uvx_bin" mcp-for-blender install-addon --addons-dir "$addons_dir" >/dev/null 2>&1; then
      installed=1
    fi
  fi
  if [ "$installed" -eq 0 ] && command -v curl >/dev/null 2>&1; then
    mkdir -p "$addons_dir" 2>/dev/null || true
    local tmp_addon="$addons_dir/.blender_mcp.py.tmp.$$"
    if run_with_timeout 60 curl -fsSL "$addon_url" -o "$tmp_addon" 2>/dev/null && [ -s "$tmp_addon" ]; then
      if mv -f "$tmp_addon" "$addons_dir/blender_mcp.py"; then
        installed=1
      fi
    fi
    rm -f "$tmp_addon"
  fi
  if [ "$installed" -eq 0 ]; then
    warn "could not install Blender MCP addon into $(pretty "$addons_dir")"
    return 0
  fi

  # Avoid suppressing Blender's first-run settings migration prompt when older
  # Blender X.Y config directories exist and the new version has no userpref yet.
  if [ -n "$version_tag" ] && [ ! -f "$blender_cfg_base/$version_tag/config/userpref.blend" ]; then
    local other_ver="" d base_name
    for d in "$blender_cfg_base"/[0-9]*.[0-9]*; do
      [ -d "$d" ] || continue
      base_name="$(basename "$d")"
      [ "$base_name" != "$version_tag" ] && other_ver="$base_name" && break
    done
    if [ -n "$other_ver" ]; then
      warn "Blender MCP addon installed; open Blender $version_tag once to finish settings migration, then enable Interface: MCP for Blender"
      return 0
    fi
  fi

  local enable_py enable_out enable_ok=""
  enable_py='import addon_utils, bpy
ok = addon_utils.enable("blender_mcp", default_set=True) is not None
if ok:
    bpy.ops.wm.save_userpref()
print("DOTFILES_MCP_ENABLE:" + ("ok" if ok else "err"))'

  enable_out="$(BLENDERMCP_NO_UPDATE_CHECK=1 run_with_timeout 60 "$blender_bin" --background --python-expr "$enable_py" 2>/dev/null || true)"
  enable_ok="$(printf '%s\n' "$enable_out" | awk -F: '/^DOTFILES_MCP_ENABLE:/{print $2; exit}')"
  if [ "$enable_ok" = "ok" ]; then
    ok "Blender MCP addon installed and enabled in Blender"
  else
    warn "Blender MCP addon installed to $(pretty "$addons_dir/blender_mcp.py"), but could not be auto-enabled (enable Interface: MCP for Blender in Blender Settings > Add-ons)"
  fi
}

register_obsidian_vault() {
  local vault_path="${1:-$OBSIDIAN_VAULT}" app_support="${2:-$OBSIDIAN_APP_SUPPORT}"
  vault_path="$(expand_user_path "$vault_path")"
  app_support="$(expand_user_path "$app_support")"
  local cfg="$app_support/obsidian.json" rc=0
  mkdir -p "$app_support" || { warn "could not create $(pretty "$app_support")"; return 0; }
  python3 -B - "$cfg" "$vault_path" <<'PY' || rc=$?
import json, os, secrets, sys, time

cfg_path, vault_path = sys.argv[1], os.path.normpath(sys.argv[2])
try:
    data = {}
    if os.path.exists(cfg_path):
        with open(cfg_path, "r", encoding="utf-8") as f:
            raw = f.read().strip()
        if raw:
            data = json.loads(raw)
            if not isinstance(data, dict):
                raise ValueError("top-level JSON value must be an object")

    vaults = data.get("vaults")
    if vaults is None:
        vaults = {}
        data["vaults"] = vaults
    elif not isinstance(vaults, dict):
        raise ValueError("vaults must be an object")

    already_registered = any(
        isinstance(v, dict)
        and isinstance(v.get("path"), str)
        and os.path.normpath(v["path"]) == vault_path
        for v in vaults.values()
    )
    if not already_registered:
        vid = secrets.token_hex(8)
        while vid in vaults:
            vid = secrets.token_hex(8)
        has_open = any(isinstance(v, dict) and v.get("open") for v in vaults.values())
        entry = {"path": vault_path, "ts": int(time.time() * 1000)}
        if not has_open:
            entry["open"] = True
        vaults[vid] = entry
        tmp = f"{cfg_path}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, separators=(",", ":"))
        os.replace(tmp, cfg_path)
except Exception as exc:
    sys.stderr.write(f"obsidian.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Obsidian vault registered ($(pretty "$vault_path"))"
  else
    warn "could not update Obsidian vault registry ($(pretty "$cfg"))"
  fi
}

should_setup_obsidian_vault() {
  if [ "${PACKAGES_PICKED:-0}" = 0 ]; then
    return 0
  fi
  if declare -f has_app >/dev/null 2>&1 && has_app obsidian; then
    return 0
  fi
  [ -d "${OBSIDIAN_APP:-/Applications/Obsidian.app}" ]
}

seed_obsidian_vault() {
  local vault seed_root rel src dest seeded=0
  vault="$(expand_user_path "${1:-${OBSIDIAN_VAULT:-$HOME/Notes}}")"
  mkdir -p "$vault/Daily" "$vault/Projects" "$vault/Inbox" "$vault/Attachments" "$vault/Templates" \
    || { warn "could not create Obsidian vault folders under $(pretty "$vault")"; return 0; }
  seed_root="$DOTFILES/obsidian-vault"
  [ -d "$seed_root" ] || return 0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    src="$seed_root/$rel"
    dest="$vault/$rel"
    if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
      mkdir -p "$(dirname "$dest")" || continue
      if cp "$src" "$dest" 2>/dev/null; then
        seeded=$((seeded + 1))
      else
        warn "could not seed $(pretty "$dest")"
      fi
    fi
  done < <(cd "$seed_root" && find . -type f ! -name '.DS_Store' | sed 's|^\./||' | LC_ALL=C sort)
  if [ "$seeded" -gt 0 ]; then
    ok "Obsidian vault seeded ($seeded baseline files in $(pretty "$vault"))"
  fi
}

setup_obsidian_vault() {
  local vault
  vault="$(expand_user_path "${OBSIDIAN_VAULT:-$HOME/Notes}")"
  mkdir -p "$vault" || die "could not create $vault"
  link "$CONFIG/obsidian" "$vault/.obsidian"
  mkdir -p "$STATE"
  printf '%s\n' "$vault" > "$STATE/obsidian-vault"
  seed_obsidian_vault "$vault"
  register_obsidian_vault "$vault" "$OBSIDIAN_APP_SUPPORT"
}

update_obsidian_daily_note() {
  local vault today now_time host os_ver commit theme="" pkg_count="" ssh_summary="" native_apps="" backup_shown=""
  vault="$(expand_user_path "${1:-${OBSIDIAN_VAULT:-$HOME/Notes}}")"
  today="${OBSIDIAN_DATE:-$(date +%Y-%m-%d)}"
  now_time="${OBSIDIAN_TIME:-$(date +%H:%M)}"
  host="${OBSIDIAN_HOST:-$(scutil --get ComputerName 2>/dev/null || hostname -s 2>/dev/null || printf 'Mac')}"
  os_ver="${OBSIDIAN_OS:-$(sw_vers -productVersion 2>/dev/null || printf 'unknown')}"
  commit="${OBSIDIAN_COMMIT:-$(git -C "$DOTFILES" rev-parse --short HEAD 2>/dev/null || printf 'unknown')}"

  [ -f "$STATE/theme" ] && theme="$(head -n 1 "$STATE/theme" 2>/dev/null || true)"
  if [ -f "$STATE/packages" ]; then
    pkg_count="$(awk 'NF { c++ } END { print c + 0 }' "$STATE/packages" 2>/dev/null || printf '0')"
  fi
  if [ -f "$STATE/ssh-source" ]; then
    ssh_summary="$(pretty "$(head -n 1 "$STATE/ssh-source" 2>/dev/null || true)")"
  elif [ -L "$HOME/.ssh" ]; then
    ssh_summary="$(pretty "$(readlink "$HOME/.ssh" 2>/dev/null || true)")"
  elif [ -d "$HOME/.ssh" ]; then
    ssh_summary="local ~/.ssh"
  fi

  local apps_dir="${APPS_INSTALL_DIR%/}" app_name
  [ -n "$apps_dir" ] || apps_dir="/"
  for app_name in Core.app VPN.app Files.app Editor.app CommandCenter.app; do
    if [ -d "$apps_dir/$app_name" ]; then
      native_apps="${native_apps:+$native_apps, }$app_name"
    fi
  done
  [ -d "$BACKUP" ] && backup_shown="$(pretty "$BACKUP")"

  local stages_payload="" manuals_payload="" i=0 st="" title="" steps_raw=""
  if [ "${#STEPS[@]}" -gt 0 ]; then
    while [ "$i" -lt "${#STEPS[@]}" ]; do
      st="${STATUS[$i]:-}"
      if [ -n "$st" ]; then
        stages_payload="${stages_payload}${STEPS[$i]}"$'\t'"${st}"$'\n'
      fi
      i=$((i + 1))
    done
  fi
  i=0
  if [ "${#MANUAL_TITLES[@]}" -gt 0 ]; then
    while [ "$i" -lt "${#MANUAL_TITLES[@]}" ]; do
      title="${MANUAL_TITLES[$i]:-}"
      steps_raw="${MANUAL_STEPS[$i]:-}"
      if [ -n "$title" ]; then
        steps_raw="$(printf '%s' "$steps_raw" | tr '\n' ';' | sed 's/;*$//; s/;/ ; /g')"
        manuals_payload="${manuals_payload}${title}"$'\t'"${steps_raw}"$'\n'
      fi
      i=$((i + 1))
    done
  fi

  mkdir -p "$vault/Daily" || { warn "could not create $(pretty "$vault/Daily")"; return 0; }
  local daily_path="$vault/Daily/$today.md"
  local tpl_vault="$vault/Templates/Daily Note.md"
  local tpl_seed="$DOTFILES/obsidian-vault/Templates/Daily Note.md"
  local rc=0
  OBSIDIAN_STAGES="$stages_payload" \
  OBSIDIAN_MANUALS="$manuals_payload" \
  python3 -B - \
    "$daily_path" "$tpl_vault" "$tpl_seed" "$today" "$now_time" \
    "$host" "$os_ver" "$commit" "$pkg_count" "$native_apps" \
    "$theme" "$ssh_summary" "$backup_shown" <<'PY' || rc=$?
import os, re, sys

(
    daily_path,
    tpl_vault,
    tpl_seed,
    today,
    now_time,
    host,
    os_ver,
    commit,
    pkg_count,
    native_apps,
    theme,
    ssh_summary,
    backup_shown,
) = sys.argv[1:14]

START = "%% dotfiles-install:start %%"
END = "%% dotfiles-install:end %%"

def read_template():
    for candidate in (tpl_vault, tpl_seed):
        if candidate and os.path.isfile(candidate):
            with open(candidate, "r", encoding="utf-8") as f:
                return f.read()
    return (
        "---\n"
        "date: {{date}}\n"
        "tags:\n"
        "  - daily\n"
        "---\n\n"
        "# {{date}}\n\n"
        "## Focus\n- [ ]\n\n"
        "## Projects\n-\n\n"
        "## Log\n-\n\n"
        "## Notes\n-\n"
    )

def ensure_project_link(text):
    m = re.search(r"(?m)^## Projects[ \t]*$", text)
    if not m:
        return text
    sec_start = m.end()
    next_h = re.search(r"(?m)^## ", text[sec_start:])
    sec_end = sec_start + next_h.start() if next_h else len(text)
    body = text[sec_start:sec_end]
    if "[[dotfiles]]" in body:
        return text
    stripped = body.strip()
    if stripped in ("", "-"):
        new_body = "\n- [[dotfiles]]\n\n" if next_h else "\n- [[dotfiles]]\n"
    else:
        body_no_trail = body.rstrip("\n")
        new_body = body_no_trail + "\n- [[dotfiles]]\n" + ("\n" if next_h else "")
    return text[:sec_start] + new_body + text[sec_end:]

def build_block():
    lines = [
        START,
        f"> [!info] Dotfiles Install ({today} {now_time})",
        f"> - **Host:** {host} (macOS {os_ver}) · **Commit:** `{commit}`",
    ]
    pkg_parts = []
    if pkg_count:
        pkg_parts.append(f"**Packages:** {pkg_count} selected")
    if native_apps:
        pkg_parts.append(f"**Native apps:** {native_apps}")
    if pkg_parts:
        lines.append("> - " + " · ".join(pkg_parts))

    env_parts = []
    if theme:
        env_parts.append(f"**Theme:** `{theme}`")
    if ssh_summary:
        env_parts.append(f"**SSH:** `{ssh_summary}`")
    if env_parts:
        lines.append("> - " + " · ".join(env_parts))

    if backup_shown:
        lines.append(f"> - **Backup:** `{backup_shown}`")

    status_icon = {"done": "✓", "warn": "!", "skip": "–", "fail": "✗"}
    stage_items = []
    for raw in os.environ.get("OBSIDIAN_STAGES", "").splitlines():
        if "\t" not in raw:
            continue
        name, st = raw.split("\t", 1)
        if name:
            stage_items.append(f"{name} ({status_icon.get(st, st)})")
    if stage_items:
        lines.append("> - **Stages:** " + ", ".join(stage_items))

    manual_items = []
    for raw in os.environ.get("OBSIDIAN_MANUALS", "").splitlines():
        if "\t" not in raw:
            continue
        title, detail = raw.split("\t", 1)
        if title:
            manual_items.append((title.strip(), detail.strip()))
    if manual_items:
        lines.append("> - **Manual steps remaining:**")
        for title, detail in manual_items:
            if detail:
                lines.append(f">   - [ ] **{title}** — {detail}")
            else:
                lines.append(f">   - [ ] **{title}**")

    lines.append("")
    lines.append(END)
    return "\n".join(lines)

def insert_or_replace_block(text, block):
    m_block = re.search(
        re.escape(START)
        + r"(?:(?!"
        + re.escape(START)
        + r"|"
        + re.escape(END)
        + r").)*?"
        + re.escape(END),
        text,
        re.DOTALL,
    )
    if m_block:
        return text[:m_block.start()] + block + text[m_block.end():]
    if START in text or END in text:
        # Malformed/unmatched marker: never truncate user text; append safely at EOF.
        return text.rstrip("\n") + "\n\n" + block + "\n"

    m = re.search(r"(?m)^## Log[ \t]*$", text)
    if m:
        sec_start = m.end()
        next_h = re.search(r"(?m)^## ", text[sec_start:])
        sec_end = sec_start + next_h.start() if next_h else len(text)
        body = text[sec_start:sec_end]
        stripped = body.strip()
        if stripped in ("", "-"):
            new_body = "\n" + block + ("\n\n" if next_h else "\n")
        else:
            new_body = body.rstrip("\n") + "\n\n" + block + ("\n\n" if next_h else "\n")
        return text[:sec_start] + new_body + text[sec_end:]

    return text.rstrip("\n") + "\n\n" + block + "\n"

try:
    if os.path.isfile(daily_path):
        with open(daily_path, "r", encoding="utf-8") as f:
            content = f.read()
    else:
        content = read_template().replace("{{date}}", today).replace("{{time}}", now_time)

    content = ensure_project_link(content)
    content = insert_or_replace_block(content, build_block())

    tmp = f"{daily_path}.tmp.{os.getpid()}"
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(content)
        os.replace(tmp, daily_path)
    except Exception:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass
        raise
except Exception as exc:
    sys.stderr.write(f"obsidian daily note: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Obsidian daily note updated ($(pretty "$daily_path"))"
  else
    warn "could not update Obsidian daily note ($(pretty "$daily_path"))"
  fi
}

# ---------------------------------------------------------------- Uninstall helpers

# unlink_owned DEST: remove symlink DEST only if it points inside $DOTFILES.
unlink_owned() {
  local dest="$1" target=""
  [ -L "$dest" ] || return 0
  target="$(readlink "$dest" 2>/dev/null || true)"
  case "$target" in
    "$DOTFILES"|"$DOTFILES"/*)
      rm -f "$dest" && ok "removed link $(pretty "$dest")"
      ;;
    *)
      info "${DIM}kept non-dotfiles link $(pretty "$dest") → $target${N}"
      ;;
  esac
}

# unlink_cloud_ssh: unlink ~/.ssh only if it is a symlink pointing to */$SSH_DIR_NAME
# or the recorded $STATE/ssh-source target (never deletes files inside the target folder
# or a real local ~/.ssh directory).
unlink_cloud_ssh() {
  local target="" recorded=""
  [ -L "$HOME/.ssh" ] || return 0
  target="$(readlink "$HOME/.ssh" 2>/dev/null || true)"
  [ -f "$STATE/ssh-source" ] && recorded="$(head -n 1 "$STATE/ssh-source" 2>/dev/null || true)"
  if [ -n "$recorded" ] && [ "$target" = "$recorded" ]; then
    rm -f "$HOME/.ssh" && ok "unlinked ~/.ssh ($(pretty "$target") left untouched)"
    return 0
  fi
  case "$target" in
    *"/$SSH_DIR_NAME")
      rm -f "$HOME/.ssh" && ok "unlinked ~/.ssh ($(pretty "$target") left untouched)"
      ;;
    *)
      info "${DIM}kept ~/.ssh symlink → $target${N}"
      ;;
  esac
}

remove_agy_statusline_config() {
  local cfg="$HOME/.gemini/antigravity-cli/settings.json" rc=0
  [ -f "$cfg" ] || return 0
  python3 -B - "$cfg" <<'PY' || rc=$?
import json, os, sys

cfg_path = sys.argv[1]
try:
    with open(cfg_path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    if not raw:
        sys.exit(0)
    data = json.loads(raw)
    if not isinstance(data, dict):
        sys.exit(0)
    sl = data.get("statusLine")
    if isinstance(sl, dict) and sl.get("command") == "~/.local/bin/agy-statusline":
        del data["statusLine"]
        tmp = f"{cfg_path}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp, cfg_path)
except Exception as exc:
    sys.stderr.write(f"antigravity-cli/settings.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "removed Antigravity CLI statusline entry"
  else
    warn "could not clean Antigravity CLI statusline entry"
  fi
}

remove_blender_mcp_config() {
  local cfg="$HOME/.gemini/config/mcp_config.json" rc=0
  [ -f "$cfg" ] || return 0
  python3 -B - "$cfg" <<'PY' || rc=$?
import json, os, sys

cfg_path = sys.argv[1]
try:
    with open(cfg_path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    if not raw:
        sys.exit(0)
    data = json.loads(raw)
    if not isinstance(data, dict):
        sys.exit(0)
    servers = data.get("mcpServers")
    if isinstance(servers, dict):
        b = servers.get("blender")
        if isinstance(b, dict) and b.get("args") == ["mcp-for-blender"]:
            del servers["blender"]
            tmp = f"{cfg_path}.tmp.{os.getpid()}"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(data, f, indent=2)
                f.write("\n")
            os.replace(tmp, cfg_path)
except Exception as exc:
    sys.stderr.write(f"mcp_config.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "removed Blender MCP server entry"
  else
    warn "could not clean Blender MCP server entry"
  fi
}

# unlink_obsidian_vault: unlink $OBSIDIAN_VAULT/.obsidian (and any recorded
# $STATE/obsidian-vault path) only if it points to $CONFIG/obsidian or
# $DOTFILES/obsidian (never deletes real dirs or notes).
unlink_obsidian_vault() {
  local vault recorded="" candidate dest target=""
  vault="$(expand_user_path "${OBSIDIAN_VAULT:-$HOME/Notes}")"
  [ -f "$STATE/obsidian-vault" ] && recorded="$(head -n 1 "$STATE/obsidian-vault" 2>/dev/null || true)"
  [ -n "$recorded" ] && recorded="$(expand_user_path "$recorded")"
  [ "$recorded" = "$vault" ] && recorded=""
  for candidate in "$vault" "$recorded"; do
    [ -n "$candidate" ] || continue
    dest="$candidate/.obsidian"
    [ -L "$dest" ] || continue
    target="$(readlink "$dest" 2>/dev/null || true)"
    case "$target" in
      "$CONFIG/obsidian"|"$DOTFILES/obsidian")
        rm -f "$dest" && ok "removed link $(pretty "$dest")"
        ;;
      *)
        info "${DIM}kept non-dotfiles link $(pretty "$dest") → $target${N}"
        ;;
    esac
  done
}

_quit_app_by_bundle_id() {
  local bundle_id="$1" app_name="$2" timeout_secs=5
  command -v osascript >/dev/null 2>&1 || return 0
  local running_count
  running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || printf '0')"
  [ "${running_count:-0}" -gt 0 ] 2>/dev/null || return 0

  info "Quitting running ${app_name} (${bundle_id})..."
  osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
  for (var i = 0; i < apps.count; i++) {
    apps.objectAtIndex(i).terminate;
  }
}
' -- "$bundle_id" >/dev/null 2>&1 || true

  local attempts=$((timeout_secs * 5)) i=0
  while [ "$i" -lt "$attempts" ]; do
    running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || printf '0')"
    [ "${running_count:-0}" -eq 0 ] 2>/dev/null && return 0
    sleep 0.2
    i=$((i + 1))
  done

  osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
  for (var i = 0; i < apps.count; i++) {
    apps.objectAtIndex(i).forceTerminate;
  }
}
' -- "$bundle_id" >/dev/null 2>&1 || true
  sleep 0.5
}

uninstall_native_apps() {
  local apps_dir="${APPS_INSTALL_DIR%/}"
  [ -n "$apps_dir" ] || apps_dir="/"

  local core_app="$apps_dir/Core.app"
  local vpn_app="$apps_dir/VPN.app"
  local files_app="$apps_dir/Files.app"
  local editor_app="$apps_dir/Editor.app"
  local command_center_app="$apps_dir/CommandCenter.app"
  local core_bin="$core_app/Contents/MacOS/Core"
  local had_any=0

  if [ -e "$core_app" ] || [ -L "$core_app" ] || [ -e "$vpn_app" ] || [ -L "$vpn_app" ] || [ -e "$files_app" ] || [ -L "$files_app" ] || [ -e "$editor_app" ] || [ -L "$editor_app" ] || [ -e "$command_center_app" ] || [ -L "$command_center_app" ]; then
    had_any=1
  fi

  tui_task_start "Removing native apps (Core, VPN, Files, Editor, CommandCenter)"
  if [ "$apps_dir" = "/Applications" ] && [ "${APPS_UNINSTALL_SKIP_QUIT:-0}" != "1" ]; then
    _quit_app_by_bundle_id "com.dotfiles.core" "Core"
    _quit_app_by_bundle_id "com.dotfiles.vpn" "VPN"
    _quit_app_by_bundle_id "com.dotfiles.files" "Files"
    _quit_app_by_bundle_id "com.dotfiles.editor" "Editor"
    _quit_app_by_bundle_id "com.dotfiles.command-center" "Command Center"
  fi

  if [ -x "$core_bin" ]; then
    if "$core_bin" --restore-shortcuts >/dev/null 2>&1; then
      ok "restored Core-managed macOS shortcuts"
    else
      warn "could not restore Core-managed macOS shortcuts"
    fi
  fi

  local app_path
  for app_path in "$core_app" "$vpn_app" "$files_app" "$editor_app" "$command_center_app"; do
    if [ -e "$app_path" ] || [ -L "$app_path" ]; then
      if rm -rf "$app_path"; then
        ok "removed $(pretty "$app_path")"
      else
        warn "could not remove $(pretty "$app_path")"
      fi
    fi
  done

  if [ "$had_any" = 1 ]; then
    tui_task_done "Removing native apps (Core, VPN, Files, Editor, CommandCenter)" "removed"
  else
    tui_task_done "Removing native apps (Core, VPN, Files, Editor, CommandCenter)" "not installed"
  fi
}

# restore_latest_backup: restore backed-up files from the latest timestamped
# backup under $STATE/backup/ into $HOME when their target paths are now free.
restore_latest_backup() {
  local backup_root="$STATE/backup" latest="" restored=0
  if [ -d "$backup_root" ]; then
    latest="$(ls -1d "$backup_root"/*/ 2>/dev/null | sort | tail -n 1 || true)"
    latest="${latest%/}"
  fi
  if [ -n "$latest" ] && [ -d "$latest" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      local src="$latest/$rel" dest="$HOME/$rel"
      if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
        mkdir -p "$(dirname "$dest")"
        if mv "$src" "$dest" 2>/dev/null; then
          ok "restored $(pretty "$dest") from backup"
          restored=$((restored + 1))
        fi
      fi
    done < <(cd "$latest" && find . -mindepth 1 \( -type f -o -type l \) | sed 's|^\./||' | sort)

    # Also restore any backed-up directories that are still present (e.g. ~/.ssh, ~/.vim)
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      local src="$latest/$rel" dest="$HOME/$rel"
      [ -d "$src" ] || continue
      if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
        mkdir -p "$(dirname "$dest")"
        if mv "$src" "$dest" 2>/dev/null; then
          ok "restored directory $(pretty "$dest") from backup"
          restored=$((restored + 1))
        fi
      fi
    done < <(cd "$latest" && find . -mindepth 1 -maxdepth 2 -type d | sed 's|^\./||' | sort)
  fi

  if [ -s "$XSTATE/zsh/history" ] && [ ! -e "$HOME/.zsh_history" ]; then
    mv "$XSTATE/zsh/history" "$HOME/.zsh_history" 2>/dev/null \
      && ok "restored ~/.zsh_history from $(pretty "$XSTATE/zsh/history")"
  fi
  return 0
}

purge_brew_packages() {
  local brew_bin="${BREW:-$(find_brew)}"
  [ -n "$brew_bin" ] && [ -x "$brew_bin" ] || { tui_task_warn "Homebrew packages" "brew not found"; return 0; }

  local installed_casks installed_formulae tok
  installed_casks="$("$brew_bin" list --cask 2>/dev/null || true)"
  installed_formulae="$("$brew_bin" list --formula 2>/dev/null || true)"

  local casks_to_remove=() formulae_to_remove=()
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if printf '%s\n' "$installed_casks" | grep -qx "$tok"; then
      casks_to_remove+=("$tok")
    fi
  done < <(
    awk '/^[[:space:]]*cask[[:space:]]+"/{s=$0; sub(/^[[:space:]]*cask[[:space:]]+"/,"",s); sub(/".*$/,"",s); print s}' \
      "$DOTFILES/Brewfile.apps" "$DOTFILES/Brewfile" 2>/dev/null
  )

  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if printf '%s\n' "$installed_formulae" | grep -qx "$tok"; then
      formulae_to_remove+=("$tok")
    fi
  done < <(
    awk '/^[[:space:]]*brew[[:space:]]+"/{s=$0; sub(/^[[:space:]]*brew[[:space:]]+"/,"",s); sub(/".*$/,"",s); print s}' \
      "$DOTFILES/Brewfile" 2>/dev/null
  )

  if [ "${#casks_to_remove[@]}" -gt 0 ]; then
    tui_task_start "Uninstalling Brew casks (${#casks_to_remove[@]})"
    if "$brew_bin" uninstall --cask "${casks_to_remove[@]}"; then
      tui_task_done "Uninstalling Brew casks (${#casks_to_remove[@]})"
    else
      tui_task_warn "Uninstalling Brew casks (${#casks_to_remove[@]})" "some failed"
    fi
  else
    tui_task_done "Brew casks" "none installed"
  fi

  if [ "${#formulae_to_remove[@]}" -gt 0 ]; then
    tui_task_start "Uninstalling Brew formulae (${#formulae_to_remove[@]})"
    if "$brew_bin" uninstall --ignore-dependencies "${formulae_to_remove[@]}"; then
      tui_task_done "Uninstalling Brew formulae (${#formulae_to_remove[@]})"
    else
      tui_task_warn "Uninstalling Brew formulae (${#formulae_to_remove[@]})" "some failed"
    fi
  else
    tui_task_done "Brew formulae" "none installed"
  fi
}

run_uninstall() {
  if [ "$PURGE_BREW_FLAG" = 1 ]; then
    STEPS=(
      "Confirm Uninstall"
      "Remove Symlinks & Restore Backups"
      "Revert macOS Settings & Agents"
      "Uninstall Homebrew Packages"
    )
  else
    STEPS=(
      "Confirm Uninstall"
      "Remove Symlinks & Restore Backups"
      "Revert macOS Settings & Agents"
    )
  fi
  STATUS=() CUR=-1 STEP_WARN=0 STEP_SKIP=0
  emit_init

  # 1. Confirm
  step "Confirm Uninstall"
  if [ "$YES_FLAG" = 1 ] || [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    tui_task_done "Confirmation" "auto-confirmed (--yes)"
  elif [ "$TUI_MODE" = 1 ]; then
    local items_json
    if [ "$PURGE_BREW_FLAG" = 1 ]; then
      items_json='["Remove Core.app & VPN.app (restoring Core-managed macOS shortcuts)","Remove ~/.zshenv, ~/.config/* symlinks & ~/.ssh cloud symlink (OneDrive files stay untouched)","Restore latest backup from ~/.local/state/dotfiles/backup/","Reset macOS settings, debloat prefs & re-enable all 17 Apple agents","Uninstall Brewfile & Brewfile.apps packages (keeps Homebrew & OneDrive)"]'
    else
      items_json='["Remove Core.app & VPN.app (restoring Core-managed macOS shortcuts)","Remove ~/.zshenv, ~/.config/* symlinks & ~/.ssh cloud symlink (OneDrive files stay untouched)","Restore latest backup from ~/.local/state/dotfiles/backup/","Reset macOS settings, debloat prefs & re-enable all 17 Apple agents","Keep Homebrew & installed packages for fast VM re-runs (use --purge-brew to remove them)"]'
    fi
    emit "{\"type\":\"request_confirm\",\"id\":\"uninstall-confirm\",\"title\":\"Uninstall dotfiles & Reset to Defaults?\",\"subtitle\":\"Your dotfiles repo and OneDrive files will NOT be deleted\",\"items\":$items_json,\"confirm_label\":\"Uninstall & Reset\",\"cancel_label\":\"Cancel\"}"
    local reply ok_un
    reply="$(tui_reply)" || die "Uninstall cancelled"
    ok_un="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
    [ "$ok_un" = 1 ] || die "Uninstall cancelled"
    tui_task_done "Confirmation" "confirmed"
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    info "This will unlink dotfiles configs, restore backups, and reset macOS defaults."
    [ "$PURGE_BREW_FLAG" = 1 ] && info "It will also uninstall Brewfile & Brewfile.apps packages (--purge-brew)."
    info "Your ~/Developer/dotfiles repo and OneDrive files will NOT be deleted."
    case "$(ask "Proceed with uninstall & reset? [y/N]")" in
      [Yy]*) tui_task_done "Confirmation" "confirmed" ;;
      *) die "Uninstall cancelled" ;;
    esac
  else
    die "Pass --yes (or DOTFILES_NONINTERACTIVE=1) to run --uninstall without a TTY"
  fi

  # 2. Remove symlinks & restore backups
  step "Remove Symlinks & Restore Backups"
  if ! skip apps; then
    uninstall_native_apps
  fi
  tui_task_start "Removing dotfiles symlinks"
  unlink_owned "$HOME/.zshenv"
  local tool
  unlink_obsidian_vault
  for tool in core zsh ghostty rex starship fastfetch eza bat yazi atuin htop glow lazygit nvim vim wget trippy obsidian; do
    unlink_owned "$CONFIG/$tool"
  done
  unlink_owned "$CONFIG/git/config"
  unlink_owned "$CONFIG/git/ignore"
  unlink_owned "$CONFIG/git/theme"
  rm -f "$CONFIG/git/local" "$CONFIG/git/allowed_signers"
  rmdir "$CONFIG/git" 2>/dev/null || true

  unlink_owned "$CONFIG/chrome"
  unlink_owned "$HOME/Library/Application Support/Code/User/settings.json"
  unlink_owned "$HOME/.local/bin/agy-statusline"
  unlink_owned "$HOME/.local/bin/themes"
  unlink_owned "$HOME/.local/bin/theme"
  unlink_owned "$DATA/atuin/themes"
  unlink_owned "$DATA/dotfiles/themes"
  rmdir "$DATA/dotfiles" 2>/dev/null || true
  rm -f "$CONFIG/vscode/home.code-workspace"
  rmdir "$CONFIG/vscode" 2>/dev/null || true
  remove_agy_statusline_config
  remove_blender_mcp_config
  unlink_cloud_ssh
  if [ -f "$HOME/.hushlogin" ] && [ ! -s "$HOME/.hushlogin" ]; then
    rm -f "$HOME/.hushlogin" && ok "removed empty ~/.hushlogin"
  fi
  tui_task_done "Removing dotfiles symlinks"

  tui_task_start "Restoring latest backups & clearing state"
  restore_latest_backup
  rm -f "$STATE/packages" "$STATE/Brewfile.chosen" "$STATE/Brewfile.chosen.regular" \
        "$STATE/Brewfile.apps.chosen" "$STATE/dock-apps-set" "$STATE/ssh-source" "$STATE/obsidian-vault" "$STATE/theme" "$STATE/theme.json"
  if [ -d "$STATE/backup" ]; then
    find "$STATE/backup" -type d -empty -delete 2>/dev/null || true
  fi
  rmdir "$STATE" 2>/dev/null || true
  tui_task_done "Restoring latest backups & clearing state"

  # 3. Revert macOS settings & re-enable agents
  step "Revert macOS Settings & Agents"
  if skip macos; then
    skipped
  else
    tui_task_start "Resetting macOS defaults & re-enabling Apple agents"
    local reset_no_prompt=0
    if [ "$TUI_MODE" = 1 ] || [ -n "${DOTFILES_NONINTERACTIVE:-}" ] || [ "$YES_FLAG" = 1 ]; then
      reset_no_prompt=1
    fi
    if MACOS_SETTINGS_NO_SUDO_PROMPT="$reset_no_prompt" bash "$DOTFILES/macos/reset-defaults.sh"; then
      tui_task_done "Resetting macOS defaults & re-enabling Apple agents" "defaults restored"
    else
      tui_task_warn "Resetting macOS defaults & re-enabling Apple agents" "partial (some system settings need sudo)"
    fi
  fi

  # 4. Optional Brew package purge
  if [ "$PURGE_BREW_FLAG" = 1 ]; then
    step "Uninstall Homebrew Packages"
    if skip brew; then
      skipped
    else
      purge_brew_packages
    fi
  fi

  finish
  if [ "$TUI_MODE" = 0 ]; then
    info "dotfiles has been uninstalled (Core.app & VPN.app removed, shortcuts & macOS defaults restored)."
    if [ "$PURGE_BREW_FLAG" = 0 ]; then
      info "Homebrew & installed packages were kept for fast re-runs (pass --purge-brew to remove them)."
    fi
    info "Ready for a fresh test: ./install.sh"
  fi
}

# Stop here when sourced by fixture tests.
if [ "${DOTFILES_LIB_ONLY:-0}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi

# ---------------------------------------------------------------- Preflight (inside worker / plain)

[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS"
[ "$(id -u)" -ne 0 ] || die "run this as yourself, not with sudo"

BREW="$(find_brew)"
[ -n "$BREW" ] && eval "$("$BREW" shellenv)"

if [ "$UNINSTALL_FLAG" = 1 ]; then
  run_uninstall
  exit 0
fi

emit_init

# ---------------------------------------------------------------- 1. Apps & Command-Line Tools

step "Apps & Command-Line Tools"
PACKAGES_CHOICE="$STATE/packages"

load_saved_packages() {
  if [ -f "$PACKAGES_CHOICE" ]; then
    cat "$PACKAGES_CHOICE"
  else
    default_selected_tokens
  fi
}

pick_apps() {
  local lines name desc i=0 binds="start:"
  lines="$(
    printf 'core\t%-22s  %s\n' "Core" "Core.app: Hyperkey, Window Manager, App Launcher & Cmd+Tab Switcher"
    printf 'vpn\t%-22s  %s\n' "VPN" "VPN.app: WireGuard menu-bar manager (.conf & .conf.enc)"
    printf 'files\t%-22s  %s\n' "Files" "Files.app: Multi-pane tree file manager & Finder replacement"
    printf 'editor\t%-22s  %s\n' "Editor" "Editor.app: Multi-pane code & text editor with syntax highlighting"
    printf 'command-center\t%-22s  %s\n' "Command Center" "CommandCenter.app: Native Activity Monitor, Network Speed Test & Unified Console"
    _brewfile_entries "$DOTFILES/Brewfile.apps"
    _brewfile_entries "$DOTFILES/Brewfile"
  )"
  while IFS=$'\t' read -r name desc; do
    [ -n "$name" ] || continue
    i=$((i + 1))
    if [ -f "$PACKAGES_CHOICE" ]; then
      if grep -qx "$name" "$PACKAGES_CHOICE"; then binds="${binds}pos($i)+toggle+"; fi
    else
      binds="${binds}pos($i)+toggle+"
    fi
  done <<<"$lines"
  printf '%s\n' "$lines" | fzf --multi --no-sort --cycle --layout reverse --height '~100%' \
    --delimiter '\t' --with-nth 2 --prompt '  apps & tools ❯ ' --marker '✓' --pointer '▸' \
    --header $'  space: mark or unmark · ctrl-a: mark all · return: install the marked ones\n' \
    --bind 'space:toggle+down' --bind 'ctrl-a:select-all' --bind "${binds}first" \
    --bind 'enter:become([ "$FZF_SELECT_COUNT" -gt 0 ] && cat {+f} || true)' \
    | cut -f1
}

PACKAGES_PICKED=0
if skip brew; then
  skipped
else
  PACKAGES_PICKED=1
  [ -n "$BREW" ] || die "Homebrew is required; re-run install.sh without skipping bootstrap"

  tui_task_start "Choosing apps & tools"
  if [ "$TUI_MODE" = 1 ]; then
    items_json="$(build_checklist_items_json "$PACKAGES_CHOICE")"
    emit "{\"type\":\"request_checklist\",\"id\":\"apps\",\"title\":\"Apps & Tools to Install\",\"subtitle\":\"Space toggles · / filters · Enter installs\",\"items\":$items_json}"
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
    if printf '%s\n' "$app_catalog_tokens" | grep -qx "$pkg"; then
      chosen_apps="${chosen_apps}${pkg}"$'\n'
    fi
  done <<<"$chosen"

  if [ -z "$(printf '%s' "$chosen_apps" | tr -d '[:space:]')" ]; then
    info "No apps chosen"
  else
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

  # Blender MCP: only when Blender is selected in the install picker and installed
  if has_app blender && [ -d "${BLENDER_APP_PATH:-/Applications/Blender.app}" ]; then
    if ! command -v uvx >/dev/null 2>&1 && ! "$BREW" list --formula uv >/dev/null 2>&1; then
      tui_task_start "Installing uv (for Blender MCP)"
      if "$BREW" install uv; then
        tui_task_done "Installing uv (for Blender MCP)"
      else
        tui_task_warn "Installing uv (for Blender MCP)" "failed"
      fi
    fi
    tui_task_start "Configuring Blender MCP (Antigravity & addon)"
    apply_blender_mcp_config
    apply_blender_mcp_addon
    tui_task_done "Configuring Blender MCP (Antigravity & addon)"
  fi

  tui_task_start "Cleaning Homebrew download cache"
  if "$BREW" cleanup --prune=all >/dev/null 2>&1; then
    tui_task_done "Cleaning Homebrew download cache" "done"
  else
    tui_task_warn "Cleaning Homebrew download cache" "partial"
  fi
fi

# ---------------------------------------------------------------- 2. Core & VPN Apps

step "Core & VPN Apps"
if skip apps; then
  skipped
elif [ "$PACKAGES_PICKED" = 1 ]; then
  selected_native_apps=()
  has_app core && selected_native_apps+=(Core)
  has_app vpn && selected_native_apps+=(VPN)
  has_app files && selected_native_apps+=(Files)
  has_app editor && selected_native_apps+=(Editor)
  has_app command-center && selected_native_apps+=(CommandCenter)
  if [ "${#selected_native_apps[@]}" -eq 0 ]; then
    tui_task_skip "Core & VPN Apps"
    info "Core, VPN, Files, Editor & Command Center not selected"
  else
    install_native_apps "${selected_native_apps[@]}"
  fi
else
  install_native_apps Core VPN Files Editor CommandCenter
fi

# ---------------------------------------------------------------- 3. XDG Folders & Configs

step "XDG Folders & Configs"
if skip configs; then
  skipped
else
  tui_task_start "XDG folders & ~/Developer"
  mkdir -p "$CONFIG" "$CACHE" "$DATA" "$XSTATE" "$HOME/.local/bin" "$HOME/Developer"
  touch "$HOME/.hushlogin"
  tui_task_done "XDG folders & ~/Developer"

  tui_task_start "Linking configs into ~/.config → dotfiles"
  link "$DOTFILES/zsh/.zshenv" "$HOME/.zshenv"
  for tool in core zsh ghostty rex starship fastfetch eza bat yazi atuin htop glow lazygit nvim vim wget trippy obsidian; do
    link "$DOTFILES/$tool" "$CONFIG/$tool"
  done
  if should_setup_obsidian_vault; then
    setup_obsidian_vault
  fi
  setup_git_config_dir
  if [ ! -f "$DOTFILES/vscode/settings.theme.json" ] && [ -f "$DOTFILES/vscode/settings.json" ]; then
    cp "$DOTFILES/vscode/settings.json" "$DOTFILES/vscode/settings.theme.json"
  fi
  link "$DOTFILES/vscode/settings.theme.json" "$HOME/Library/Application Support/Code/User/settings.json"
  mkdir -p "$DOTFILES/chrome/theme"
  link "$DOTFILES/chrome" "$CONFIG/chrome"
  link "$DOTFILES/bin/agy-statusline.py" "$HOME/.local/bin/agy-statusline"
  link "$DOTFILES/bin/themes" "$HOME/.local/bin/themes"
  unlink_owned "$HOME/.local/bin/theme"
  for f in starship.toml starship-plain.toml; do
    if [ -L "$CONFIG/$f" ]; then backup "$CONFIG/$f"; fi
  done
  mkdir -p "$DOTFILES/atuin/themes" "$DATA/atuin"
  link "$DOTFILES/atuin/themes" "$DATA/atuin/themes"
  setup_custom_themes_dir
  mkdir -p "$CONFIG/vscode"
  ws_target="$CONFIG/vscode/home.code-workspace"
  ws_content="$(printf '{\n  "folders": [{ "name": "Home", "path": "%s" }],\n  "settings": {}\n}\n' "$HOME")"
  if [ ! -f "$ws_target" ] || [ "$(cat "$ws_target" 2>/dev/null || true)" != "$ws_content" ]; then
    printf '%s\n' "$ws_content" > "$ws_target"
  fi
  apply_agy_statusline_config
  tui_task_done "Linking configs into ~/.config → dotfiles"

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

  if [ -x "$DOTFILES/bin/themes" ]; then
    tui_task_start "Applying theme (Ghostty, Rex, CLI, VS Code, Chrome, Antigravity, Wallpaper & macOS)"
    if "$DOTFILES/bin/themes" apply >/dev/null 2>&1; then
      tui_task_done "Applying theme (Ghostty, Rex, CLI, VS Code, Chrome, Antigravity, Wallpaper & macOS)"
    else
      tui_task_warn "Applying theme (Ghostty, Rex, CLI, VS Code, Chrome, Antigravity, Wallpaper & macOS)"
    fi
  fi

  if command -v nvim >/dev/null; then
    tui_task_start "Neovim plugins (LazyVim)"
    tui_detail "Syncing plugins headlessly (this takes a minute the first time)..."
    run_with_timeout 180 nvim --headless "+Lazy! sync" +qa </dev/null >/dev/null 2>&1 && tui_task_done "Neovim plugins (LazyVim)" \
      || tui_task_warn "Neovim plugins (LazyVim)" "finishes on first start"
  fi
fi

# ---------------------------------------------------------------- 4. ~/.ssh Setup

step "~/.ssh Setup"
if skip ssh; then
  skipped
else
  if [ "$SSH_MODE" = "local" ]; then
    tui_task_start "Setting up default local ~/.ssh folder"
    [ -d "$HOME/.ssh" ] || mkdir -m 700 "$HOME/.ssh"
    tui_task_done "Setting up default local ~/.ssh folder" "local ~/.ssh"
  elif [ "$SSH_MODE" = "custom" ] && [ -n "$SSH_SOURCE" ]; then
    SSH_SOURCE="$(expand_user_path "$SSH_SOURCE")"
    tui_task_start "Linking ~/.ssh → $(pretty "$SSH_SOURCE")"
    if [ -L "$HOME/.ssh" ] && [ -d "$HOME/.ssh" ] && [ "$HOME/.ssh" -ef "$SSH_SOURCE" ]; then
      mkdir -p "$STATE"
      printf '%s\n' "$SSH_SOURCE" > "$STATE/ssh-source"
      tui_task_done "Linking ~/.ssh → $(pretty "$SSH_SOURCE")" "already linked"
    else
      link_ssh_target "$HOME/.ssh" "$SSH_SOURCE"
      tui_task_done "Linking ~/.ssh → $(pretty "$SSH_SOURCE")" "linked"
    fi
  else
    od_target=""
    if [ -n "$SSH_SOURCE" ]; then
      od_target="$(expand_user_path "$SSH_SOURCE")"
    elif [ -n "$CLOUD_ROOT" ]; then
      od_target="$(expand_user_path "$CLOUD_ROOT")/$SSH_DIR_NAME"
    else
      od_target="$(detect_onedrive_ssh_dir 2>/dev/null || true)"
      if [ -z "$od_target" ]; then
        CLOUD_ROOT="$(detect_onedrive_root 2>/dev/null || true)"
        [ -n "$CLOUD_ROOT" ] && od_target="$CLOUD_ROOT/$SSH_DIR_NAME"
      fi
    fi

    tui_task_start "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME"
    if [ -n "$od_target" ] && [ -L "$HOME/.ssh" ] && [ -d "$HOME/.ssh" ] && [ "$HOME/.ssh" -ef "$od_target" ]; then
      mkdir -p "$STATE"
      printf '%s\n' "$od_target" > "$STATE/ssh-source"
      tui_task_done "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME" "already linked"
    elif [ -z "$od_target" ] || [ ! -d "$(dirname "$od_target")" ]; then
      tui_task_warn "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME" "OneDrive folder not configured yet"
      add_manual_action \
        "Sign in to OneDrive & link ~/.ssh" \
        "ls -la ~/.ssh" \
        "Open OneDrive, sign in, and wait for $SSH_DIR_NAME to sync" \
        "Re-run ~/Developer/dotfiles/install.sh to link ~/.ssh -> <OneDrive>/$SSH_DIR_NAME"
    else
      link_ssh_target "$HOME/.ssh" "$od_target"
      tui_task_done "Linking ~/.ssh → OneDrive/$SSH_DIR_NAME" "$(pretty "$od_target")"
    fi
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

# ---------------------------------------------------------------- 5. Git & GitHub

step "Git & GitHub"
if skip github; then
  skipped
else
  mkdir -p "$CONFIG/git"
  LOCAL="$CONFIG/git/local"
  SIGNERS="$CONFIG/git/allowed_signers"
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
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    NAME="$cur_name"
    EMAIL="$cur_email"
  else
    NAME="$(ask "Git Identity — Full name" "$cur_name")"
    EMAIL="$(ask "Git Identity — Email" "$cur_email")"
  fi
  [ -n "$NAME" ] && [ -n "$EMAIL" ] || die "git needs a name and an email"
  tui_task_done "Git identity" "$NAME <$EMAIL>"

  GH_READY=0
  keys=""
  tui_task_start "GitHub CLI login"
  if ! command -v gh >/dev/null 2>&1; then
    tui_task_warn "GitHub CLI login" "skipped (gh not installed)"
  elif gh auth status -h github.com >/dev/null 2>&1; then
    if ! gh auth status -h github.com 2>&1 | grep -q 'admin:ssh_signing_key'; then
      with_tty "GitHub CLI key scope refresh" \
        gh auth refresh -h github.com -s admin:public_key,admin:ssh_signing_key \
        || tui_task_warn "GitHub CLI login" "could not add key scopes"
    fi
    GH_READY=1
    tui_task_done "GitHub CLI login" "authenticated"
  elif [ -n "${DOTFILES_NONINTERACTIVE:-}" ]; then
    tui_task_warn "GitHub CLI login" "skipped (non-interactive)"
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
    if [ "$SSH_MODE" != "local" ] && [ ! -L "$HOME/.ssh" ]; then
      warn "~/.ssh isn't linked to OneDrive/$SSH_DIR_NAME, so a key you already have may not be here."
      if [ "$TUI_MODE" = 1 ]; then
        emit "{\"type\":\"request_confirm\",\"id\":\"ssh-new\",\"title\":\"Create New SSH Key?\",\"subtitle\":\"~/.ssh is not linked to OneDrive/$SSH_DIR_NAME\",\"items\":[\"Key path: ~/.ssh/id_ed25519\"],\"confirm_label\":\"Create key\",\"cancel_label\":\"Abort\"}"
        reply="$(tui_reply)" || die "Aborted"
        ok_new="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
        [ "$ok_new" = 1 ] || die "run install.sh again once your $SSH_DIR_NAME folder is ready"
      else
        case "$(ask "Create a new SSH key anyway? [y/N]")" in
          [Yy]*) ;;
          *) die "run install.sh again once your $SSH_DIR_NAME folder is ready" ;;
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
  add_ssh_key_to_agent "$KEY" || true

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
fi

# ---------------------------------------------------------------- 6. macOS Settings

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

# ---------------------------------------------------------------- 7. Privacy & Debloat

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

# ---------------------------------------------------------------- 8. Remove Apple Apps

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
    elif [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ]; then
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

# ---------------------------------------------------------------- 9. Shell & Finish

step "Shell & Finish"
if skip shell; then
  skipped
else
  if [ "${SHELL##*/}" != "zsh" ]; then
    tui_task_start "Default shell (zsh)"
    if [ -z "${DOTFILES_NONINTERACTIVE:-}" ] && [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null && \
       with_tty "Set zsh as default shell" chsh -s /bin/zsh; then
      tui_task_done "Default shell (zsh)"
    else
      tui_task_warn "Default shell (zsh)" "run: chsh -s /bin/zsh"
    fi
  else
    tui_task_done "Default shell (zsh)" "already zsh"
  fi

  if [ -d "$REX_APP" ]; then
    tui_task_start "Default terminal (Rex)"
    if set_default_terminal_rex "$REX_APP"; then
      tui_task_done "Default terminal (Rex)" "Rex.app"
    else
      tui_task_warn "Default terminal (Rex)" "could not update LaunchServices handlers"
    fi
  fi
fi

ghostty_perm_pane="$(macos_accessibility_pane)"
add_manual_action \
  "Enable Ghostty $ghostty_perm_pane (optional, for ⌃\` quick terminal)" \
  "open -a Ghostty" \
  "System Settings -> Privacy & Security -> $ghostty_perm_pane -> enable Ghostty"

apps_dir="${APPS_INSTALL_DIR%/}"
[ -n "$apps_dir" ] || apps_dir="/"
if ! skip apps && [ -d "$apps_dir/Core.app" ]; then
  add_manual_action \
    "Enable Core.app $ghostty_perm_pane (& optional Screen Recording)" \
    "open -a Core" \
    "System Settings -> Privacy & Security -> $ghostty_perm_pane -> enable Core (required for Hyperkey, window snapping & app launcher)" \
    "System Settings -> Privacy & Security -> Screen Recording -> enable Core (optional, for live Window Switcher previews)"
fi

close_step
if ! skip configs && should_setup_obsidian_vault; then
  update_obsidian_daily_note
fi

finish
if [ "$TUI_MODE" = 0 ]; then
  [ -d "$BACKUP" ] && info "Replaced files are in $(pretty "$BACKUP")"
  info "Open Rex (default terminal) or Ghostty (or run: exec zsh) to start using your terminal setup."
  info "Reboot recommended: restart your Mac so all macOS settings and background agents take full effect."
fi
