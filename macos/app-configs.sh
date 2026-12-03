#!/usr/bin/env bash
# Sourced by install.sh (step "Folders and configs") and by bin/apply-app-configs:
# seeds a fresh setup with the Thor, Rectangle and Hyperkey snapshots (thor/,
# rectangle/ and hyperkey/, from $DOTFILES), keeps Thor's live apps.json under
# $CONFIG/thor, creates the BetterCmdTab config and VS Code link under $CONFIG,
# and links/merges Antigravity Second Brain rules, skills, hooks and MCP config
# under ~/.gemini/config. Needs DOTFILES and CONFIG plus install.sh's info, ok,
# warn, backup, pretty (and BACKUP).
#
# Nothing is restarted. Existing settings always win: a snapshot is applied only to
# an installed app that has no settings of its own yet, and nothing is overwritten.
# Test seams: SYSTEM_APPS_DIR (default /Applications; ~/Applications is always
# checked too), DEFAULTS_BIN (default defaults), PGREP_BIN (default pgrep),
# OSASCRIPT_BIN (default osascript), PLUTIL_BIN (default plutil),
# NODE_BIN (default node) and GCLOUD_BIN (default gcloud).

DEFAULTS_BIN="${DEFAULTS_BIN:-defaults}"
PGREP_BIN="${PGREP_BIN:-pgrep}"
OSASCRIPT_BIN="${OSASCRIPT_BIN:-osascript}"
PLUTIL_BIN="${PLUTIL_BIN:-plutil}"
NODE_BIN="${NODE_BIN:-node}"
GCLOUD_BIN="${GCLOUD_BIN:-gcloud}"

_app_bundle_path() {
  if [ -d "${SYSTEM_APPS_DIR:-/Applications}/$1.app" ]; then
    printf '%s/%s.app' "${SYSTEM_APPS_DIR:-/Applications}" "$1"
  elif [ -d "$HOME/Applications/$1.app" ]; then
    printf '%s/Applications/%s.app' "$HOME" "$1"
  else
    return 1
  fi
}

# app_installed NAME: NAME.app is in the system or the home Applications folder.
app_installed() {
  _app_bundle_path "$1" >/dev/null
}

# publish_new SRC DEST: copy SRC to DEST only if DEST doesn't exist (a file, a
# symlink even a dangling one, a directory, anything). The copy is finished in a
# temporary sibling and then hard-linked into place with the POSIX `link` utility
# (`command link`, so install.sh's shell function of that name is bypassed; found
# via PATH, normally /bin/link). `link` takes exact paths, never treats DEST as a
# directory to link into, and fails if DEST appeared meanwhile, so a competing
# writer's file or directory is kept untouched. The temporary file is always removed.
# Returns 0 if published, 1 on error, 2 if DEST already exists.
publish_new() {
  local src="$1" dest="$2" tmp rc=0
  [ -e "$dest" ] || [ -L "$dest" ] && return 2
  tmp="$(mktemp "$dest.tmp.XXXXXX")" || return 1
  if cp "$src" "$tmp"; then
    if ! command link "$tmp" "$dest" 2>/dev/null; then
      if [ -e "$dest" ] || [ -L "$dest" ]; then rc=2; else rc=1; fi
    fi
  else
    rc=1
  fi
  rm -f "$tmp"
  return "$rc"
}

# exact_symlink TARGET PATH: create the link at exactly PATH. Unlike `ln -s` it never
# links inside PATH when that is a directory, and it fails if anything is there.
exact_symlink() { python3 -I -c 'import os,sys; os.symlink(sys.argv[1], sys.argv[2])' "$1" "$2" 2>/dev/null; }

# _plist_lint FILE: 0 when FILE is a valid plist (uses plutil on macOS, stdlib plistlib on Linux).
_plist_lint() {
  local file="$1"
  if command -v "$PLUTIL_BIN" >/dev/null 2>&1; then
    "$PLUTIL_BIN" -lint "$file" >/dev/null 2>&1
    return $?
  fi
  python3 -I -c 'import plistlib,sys
with open(sys.argv[1], "rb") as f:
    plistlib.load(f)' "$file" >/dev/null 2>&1
}

# _plist_read_bool FILE KEY: print "true" or "false" when KEY is a bool in FILE.
_plist_read_bool() {
  local file="$1" key="$2"
  if command -v "$PLUTIL_BIN" >/dev/null 2>&1; then
    "$PLUTIL_BIN" -extract "$key" raw -o - "$file" 2>/dev/null || true
    return 0
  fi
  python3 -I -c 'import plistlib,sys
with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)
val = data.get(sys.argv[2]) if isinstance(data, dict) else None
if isinstance(val, bool):
    print("true" if val else "false")' "$file" "$key" 2>/dev/null || true
}

# thor_gate: 0 only when pgrep says Thor is closed (exit 1). Running (0) and any
# other result (pgrep missing or failing) defer the change and return 2.
thor_gate() {
  local p=0
  "$PGREP_BIN" -x Thor >/dev/null 2>&1 || p=$?
  case "$p" in
    1) return 0 ;;
    0) info "Thor is running, so its current setup is kept. Quit Thor and run this again to move apps.json to $(pretty "$CONFIG/thor")" ;;
    *) warn "could not tell whether Thor is running, so its current setup is kept" ;;
  esac
  return 2
}

# thor_backup_dest PATH: where install.sh's backup() puts PATH.
thor_backup_dest() { printf '%s/%s' "$BACKUP" "${1#"$HOME"/}"; }

# thor_backup PATH: backup(), but never onto a backup destination that already exists.
thor_backup() {
  local dest
  dest="$(thor_backup_dest "$1")"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    warn "$(pretty "$dest") already exists, so $(pretty "$1") was not moved"
    return 1
  fi
  backup "$1"
}

# thor_restore SAVED ORIG: put a backed-up item back at ORIG only if ORIG is still
# absent. A new item at ORIG is kept and the backup stays where it is.
thor_restore() {
  local saved="$1" orig="$2"
  [ -n "$saved" ] || return 0
  if [ -e "$orig" ] || [ -L "$orig" ] || [ ! -d "$(dirname "$orig")" ]; then
    warn "$(pretty "$orig") changed meanwhile, so your previous copy stays at $(pretty "$saved")"
    return 1
  fi
  mv "$saved" "$orig" 2>/dev/null || warn "could not put $(pretty "$orig") back, so it stays at $(pretty "$saved")"
}

# thor_config_in_repo: 0 when the physical (symlinks resolved) XDG config base is the
# checkout or inside it, or when that can't be worked out. The base is CONFIG, or its
# nearest existing parent, so an alias into the checkout is caught even before
# CONFIG exists. Relocating Thor there would send live writes into tracked files.
thor_config_in_repo() {
  local p="$CONFIG" base repo
  while [ ! -d "$p" ]; do p="$(dirname "$p")"; done
  base="$(cd -P "$p" 2>/dev/null && pwd -P)" || return 0
  repo="$(cd -P "$DOTFILES" 2>/dev/null && pwd -P)" || return 0
  case "$base/" in "$repo"/*) return 0 ;; esac
  return 1
}

# thor_link_defaults LIVE: expose the tracked menu-bar preference snapshot as
# LIVE/defaults.plist (the path the earlier installer's link gave), unless something
# is already there. It is a snapshot only: Thor reads the preference from macOS defaults.
thor_link_defaults() {
  local live="$1" plist="$DOTFILES/thor/defaults.plist"
  [ -f "$plist" ] || return 0
  [ -e "$live/defaults.plist" ] || [ -L "$live/defaults.plist" ] && return 0
  exact_symlink "$plist" "$live/defaults.plist" || warn "could not link $(pretty "$live/defaults.plist")"
}

# thor_relocate: Thor replaces apps.json by name, so a file link can't work. Its
# real folder, ~/Library/Application Support/Thor, becomes a link to the local
# $CONFIG/thor folder (never into the git checkout, which only seeds it).
# Returns 0 when done, 1 when blocked (the caller then keeps the old behavior)
# and 2 when nothing more may be touched (Thor running or not provably closed,
# container, foreign link). Moves only the exact default folder that holds nothing
# but a plain apps.json, has no sandbox container, with Thor probed closed before
# the first change and again before the folder moves, and no conflicting
# destination. A newly installed Thor build is not inspected beyond that. The old
# installer link ($CONFIG/thor to the checkout) is recognized by comparing it with
# the checkout's thor/ (-ef) and backed up, never followed; any other link is left
# alone. Nothing is deleted. The live copy is staged first and kept on any later
# failure, and a retry resumes when it still matches the native apps.json.
thor_relocate() {
  local seed="$DOTFILES/thor" live="$CONFIG/thor" ndir="$HOME/Library/Application Support/Thor"
  local nentries okl kind src entries lentries saved="" nsaved="" created=0 rc=0
  case "$CONFIG" in
    /*) ;;
    *) warn "XDG_CONFIG_HOME isn't an absolute path; Thor's apps.json stays in $(pretty "$ndir")"; return 1 ;;
  esac
  if thor_config_in_repo; then
    warn "XDG_CONFIG_HOME is, or links into, the dotfiles checkout, so Thor's folder was not changed"; return 2
  fi
  if [ -e "$HOME/Library/Containers/me.alvinzhu.Thor" ] || [ -L "$HOME/Library/Containers/me.alvinzhu.Thor" ]; then
    warn "Thor has a sandbox container here, so nothing in $(pretty "$ndir") was changed"; return 2
  fi
  # Thor's own folder and its apps.json, with every link resolved, must stay out of the checkout.
  if ! outside_checkout "$ndir" || ! outside_checkout "$ndir/apps.json"; then
    warn "Thor's folder or its apps.json lies in or links into the dotfiles checkout, so nothing was changed"; return 2
  fi
  if [ -L "$live" ]; then
    if [ "$live" -ef "$seed" ]; then kind=old
    else warn "$(pretty "$live") links somewhere else; Thor keeps its current setup"; return 1; fi
  elif [ -d "$live" ]; then
    kind=dir
    # A real local folder must hold a plain apps.json (or none), never a link such as one into
    # the checkout. It is kept as it is, native exists or not. (The old installer link is
    # kind=old above and is backed up before anything is published.)
    if [ -e "$live/apps.json" ] || [ -L "$live/apps.json" ]; then
      if [ ! -f "$live/apps.json" ] || [ -L "$live/apps.json" ]; then
        warn "$(pretty "$live/apps.json") isn't a plain file, so nothing was changed"; return 2
      fi
    fi
  elif [ -e "$live" ]; then warn "$(pretty "$live") isn't a folder; Thor keeps its current setup"; return 1
  else kind=none; fi

  src="$seed/apps.json"
  if [ -L "$ndir" ]; then
    if [ "$kind" = dir ] && [ "$(readlink "$ndir")" = "$live" ]; then
      if [ ! -e "$live/apps.json" ] && [ ! -L "$live/apps.json" ]; then
        publish_new "$src" "$live/apps.json" || rc=$?
        if [ "$rc" = 1 ]; then
          warn "$(pretty "$ndir") links to $(pretty "$live") but apps.json is missing there and could not be restored"
          return 2
        fi
      fi
      thor_link_defaults "$live"
      ok "Thor's apps.json lives in $(pretty "$live")"
      return 0
    fi
    warn "$(pretty "$ndir") is a link these dotfiles didn't make; left alone"
    return 2
  fi
  if [ -e "$ndir" ]; then
    [ -d "$ndir" ] || { warn "$(pretty "$ndir") isn't a folder; left alone"; return 2; }
    entries="$(ls -A "$ndir")" || { warn "could not read $(pretty "$ndir"); Thor keeps its current setup"; return 1; }
    case "$entries" in
      "") ;;
      apps.json)
        if [ -f "$ndir/apps.json" ] && [ ! -L "$ndir/apps.json" ]; then src="$ndir/apps.json"
        else warn "$(pretty "$ndir/apps.json") isn't a plain file; Thor keeps its current setup"; return 1; fi ;;
      *) warn "$(pretty "$ndir") holds other files; Thor keeps its current setup"; return 1 ;;
    esac
    if [ "$kind" = dir ]; then
      lentries="$(ls -A "$live")" || { warn "could not read $(pretty "$live"); Thor keeps its current setup"; return 1; }
      if [ -z "$lentries" ]; then kind=emptydir
      elif [ "$lentries" = apps.json ] && [ -f "$live/apps.json" ] && [ ! -L "$live/apps.json" ] && cmp -s "$src" "$live/apps.json"; then
        kind=staged   # an earlier run staged this copy and stopped
      else
        warn "$(pretty "$ndir") and $(pretty "$live") both have different content; Thor keeps its current setup"; return 1
      fi
    fi
  fi
  thor_gate || return 2

  if [ "$kind" = old ]; then
    saved="$(thor_backup_dest "$live")"
    thor_backup "$live" || { warn "could not back up the link at $(pretty "$live"); Thor keeps its current setup"; return 1; }
  fi
  if [ "$kind" = emptydir ]; then
    rmdir "$live" 2>/dev/null || { warn "could not replace the empty $(pretty "$live"); Thor keeps its current setup"; return 1; }
    kind=none
  fi
  if [ "$kind" = old ] || [ "$kind" = none ]; then
    if ! mkdir "$live" 2>/dev/null; then
      thor_restore "$saved" "$live"
      warn "could not create $(pretty "$live"); Thor keeps its current setup"
      return 1
    fi
    created=1
  fi
  if [ "$kind" != staged ] && [ ! -e "$live/apps.json" ] && [ ! -L "$live/apps.json" ]; then
    publish_new "$src" "$live/apps.json" || rc=$?
    case "$rc" in
      0) cmp -s "$src" "$live/apps.json" || { warn "$(pretty "$live/apps.json") differs from its source; kept, and Thor keeps its current setup"; return 2; } ;;
      2) warn "$(pretty "$live/apps.json") appeared meanwhile; kept, and Thor keeps its current setup"; return 2 ;;
      *) # nothing was staged, so the empty folder this run made can go and the old link return
         if [ "$created" = 1 ]; then rmdir "$live" 2>/dev/null && thor_restore "$saved" "$live"; fi
         warn "could not stage Thor's apps.json in $(pretty "$live"); Thor keeps its current setup"
         return 1 ;;
    esac
  fi
  # From here the staged copy stays whatever happens, and a retry resumes from it.
  thor_gate || return 2
  if [ -e "$ndir" ]; then
    nsaved="$(thor_backup_dest "$ndir")"
    thor_backup "$ndir" || { warn "could not move $(pretty "$ndir") aside; Thor keeps its current setup, and $(pretty "$live") holds a copy"; return 1; }
    # Thor may have saved between the first look and the move. The moved folder must hold
    # exactly what was staged: nothing, or a plain apps.json identical to the staged copy
    # (and that file must be there if the staged copy came from it). Otherwise it goes
    # back, both copies stay as they are, and no fallback write follows.
    nentries="$(ls -A "$nsaved")" || nentries="?"
    okl=0
    case "$nentries" in
      "") [ "$src" != "$ndir/apps.json" ] && okl=1 ;;
      apps.json) [ -f "$nsaved/apps.json" ] && [ ! -L "$nsaved/apps.json" ] && cmp -s "$nsaved/apps.json" "$live/apps.json" && okl=1 ;;
    esac
    if [ "$okl" != 1 ]; then
      thor_restore "$nsaved" "$ndir"
      warn "$(pretty "$ndir") changed while it was being moved, so nothing was relinked. Both copies are kept, the staged one in $(pretty "$live")"
      return 2
    fi
  fi
  if ! { mkdir -p "$(dirname "$ndir")" && exact_symlink "$live" "$ndir"; }; then
    if [ -e "$ndir" ] || [ -L "$ndir" ]; then
      warn "$(pretty "$ndir") appeared meanwhile and was kept; the previous folder stays at ${nsaved:+$(pretty "$nsaved")}"
      return 2
    fi
    thor_restore "$nsaved" "$ndir"
    warn "could not link $(pretty "$ndir"); Thor keeps its current setup, and $(pretty "$live") holds a copy"
    return 1
  fi
  thor_link_defaults "$live"
  ok "Thor's apps.json now lives in $(pretty "$live") ($(pretty "$ndir") links there; the old copy is in the backup). Thor sees it at its next start"
  return 0
}

# The earlier behavior, used when thor_relocate is blocked: the snapshot is copied
# into Thor's own folder only when no apps.json exists at all; an existing one
# (even "[]", empty or a symlink) is never touched. Thor skips entries whose app
# isn't installed when it loads and rewrites the file on its next change: the
# snapshot stays whole, and `dots-sync --all` can't bring those entries back.
# It checks for itself before writing: Thor closed (pgrep says so), no sandbox
# container, and a native folder that is absent or a real directory. A symlink there
# is never followed. Returns 2 when it deferred, so no settings are written either.
thor_seed_native() {
  local snap="$1" ndir="$HOME/Library/Application Support/Thor" rc
  local native="$ndir/apps.json"
  thor_gate || return 2
  if [ -e "$HOME/Library/Containers/me.alvinzhu.Thor" ] || [ -L "$HOME/Library/Containers/me.alvinzhu.Thor" ]; then
    warn "Thor has a sandbox container here, so nothing in $(pretty "$ndir") was changed"; return 2
  fi
  if ! outside_checkout "$ndir" || ! outside_checkout "$native"; then
    warn "Thor's folder or its apps.json lies in or links into the dotfiles checkout, so nothing was changed"; return 2
  fi
  if [ -L "$ndir" ] || { [ -e "$ndir" ] && [ ! -d "$ndir" ]; }; then
    warn "$(pretty "$ndir") is a link or not a folder; left alone"; return 2
  fi
  if [ -e "$native" ] || [ -L "$native" ]; then
    ok "Thor already has an apps.json; kept"
  elif ! mkdir -p "$(dirname "$native")"; then
    warn "could not create $(pretty "$(dirname "$native")")"
  else
    rc=0
    publish_new "$snap" "$native" || rc=$?
    case "$rc" in
      0) ok "Thor shortcuts copied to $(pretty "$native") (Thor reads them at its next start)" ;;
      2) ok "Thor already has an apps.json; kept" ;;
      *) warn "could not copy Thor's shortcuts to $(pretty "$native")" ;;
    esac
  fi
  return 0
}

# Thor's shortcuts and menu-bar preference. The tracked thor/ folder is only a seed.
apply_thor_config() {
  local seed="$DOTFILES/thor" domain=me.alvinzhu.Thor rc=0
  if ! app_installed Thor; then
    info "${DIM}Thor isn't installed; its shortcuts are applied on a later run${N}"
    return 0
  fi
  if [ ! -f "$seed/apps.json" ]; then
    warn "$(pretty "$seed/apps.json") is missing; Thor's shortcuts were not applied"
    return 0
  fi
  thor_relocate || rc=$?
  if [ "$rc" = 1 ]; then rc=0; thor_seed_native "$seed/apps.json" || rc=$?; fi
  # The menu-bar icon: only when this preference was never set, and not when the
  # run deferred (Thor running or not provably closed, container, foreign link).
  local plist="$seed/defaults.plist" val
  [ "$rc" = 2 ] && return 0
  if [ -f "$plist" ] && ! "$DEFAULTS_BIN" read "$domain" enableMenuBarIcon >/dev/null 2>&1; then
    val="$(_plist_read_bool "$plist" enableMenuBarIcon)"
    case "$val" in
      true|false)
        "$DEFAULTS_BIN" write "$domain" enableMenuBarIcon -bool "$val" \
          && ok "Thor menu-bar icon: $val" || warn "could not set Thor's menu-bar icon preference" ;;
      *) warn "$(pretty "$plist") has no enableMenuBarIcon; skipped" ;;
    esac
  fi
}

# Rectangle's portable preferences (shortcuts and behaviors, no update or window
# state) are imported with `defaults import` (NSUserDefaults) only when Rectangle has
# no settings: no readable defaults domain and no prefs plist (file or link) under
# ~/Library/Preferences. A failed read is not treated as "absent" evidence on its
# own; the plist check covers a pending or unreadable config. Launch on login can
# still need macOS approval and Rectangle's normal Accessibility onboarding.
apply_rectangle_config() {
  local snap="$CONFIG/rectangle/com.knollsoft.Rectangle.plist" domain=com.knollsoft.Rectangle
  local prefs="$HOME/Library/Preferences/com.knollsoft.Rectangle.plist"
  if ! app_installed Rectangle; then
    info "${DIM}Rectangle isn't installed; its shortcuts are applied on a later run${N}"
    return 0
  fi
  if [ ! -f "$snap" ]; then
    warn "$(pretty "$snap") is missing; Rectangle's shortcuts were not applied"
    return 0
  fi
  if "$DEFAULTS_BIN" read "$domain" >/dev/null 2>&1 || [ -e "$prefs" ] || [ -L "$prefs" ]; then
    ok "Rectangle already has settings; kept"
  elif ! _plist_lint "$snap"; then
    warn "$(pretty "$snap") isn't a valid plist; Rectangle's shortcuts were not applied"
  elif "$DEFAULTS_BIN" import "$domain" "$snap"; then
    ok "Rectangle shortcuts and settings imported (they take effect at Rectangle's next start; launch on login may need macOS approval, and Rectangle asks for Accessibility access as usual)"
  else
    warn "could not import Rectangle's settings; the next run retries"
  fi
}

# outside_checkout PATH: 0 when PATH, with every symlink resolved (parts that don't
# exist yet too), is outside the dotfiles checkout. Any error counts as inside.
outside_checkout() {
  python3 -I -c 'import os,sys
p=os.path.realpath(sys.argv[1]); r=os.path.realpath(sys.argv[2])
sys.exit(1 if os.path.commonpath([p,r])==r else 0)' "$1" "$DOTFILES" 2>/dev/null
}

# BetterCmdTab's two-way config: its config.json under an absolute XDG_CONFIG_HOME.
# An installed app with no such path gets the documented partial seed "{}", which
# leaves every other value as it is. Anything already there (a file, a link, even a
# dangling one, a folder) is kept. Recorded chords and per-Mac state stay out of it.
apply_bettercmdtab_config() {
  local dir="$CONFIG/bettercmdtab" dest rc=0 seed
  dest="$dir/config.json"
  if ! app_installed BetterCmdTab; then
    info "${DIM}BetterCmdTab isn't installed; its config.json is created on a later run${N}"
    return 0
  fi
  case "$CONFIG" in
    /*) ;;
    *) warn "XDG_CONFIG_HOME isn't an absolute path; BetterCmdTab's config.json was not created"; return 0 ;;
  esac
  # The config must stay local: never in the checkout, whatever links lead there.
  if ! outside_checkout "$dir"; then
    warn "$(pretty "$dir") lies in or links into the dotfiles checkout, so BetterCmdTab's config.json was not created"
    return 0
  fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if outside_checkout "$dest"; then ok "BetterCmdTab already has a config.json; kept"
    else warn "$(pretty "$dest") links into the dotfiles checkout; kept as it is and not followed"; fi
    return 0
  fi
  if ! mkdir -p "$dir"; then warn "could not create $(pretty "$dir")"; return 0; fi
  seed="$(mktemp "${TMPDIR:-/tmp}/bcmdt-seed.XXXXXX")" || { warn "could not create a temporary file"; return 0; }
  printf '{}\n' > "$seed"
  publish_new "$seed" "$dest" || rc=$?
  rm -f "$seed"
  case "$rc" in
    0) ok "BetterCmdTab config.json created in $(pretty "$dir") (two-way config; it applies when BetterCmdTab reads it)" ;;
    2) ok "BetterCmdTab already has a config.json; kept" ;;
    *) warn "could not create $(pretty "$dest")" ;;
  esac
}

# VS Code keeps reading its settings at the native path (install.sh links that to the
# tracked file). The same file is also exposed at $CONFIG/vscode/settings.json with a
# link. Whatever is already there is kept, unless it is already that same file.
apply_vscode_xdg_link() {
  local src="$DOTFILES/vscode/settings.json" dest="$CONFIG/vscode/settings.json"
  case "$CONFIG" in
    /*) ;;
    *) warn "XDG_CONFIG_HOME isn't an absolute path; $(pretty "$dest") was not linked"; return 0 ;;
  esac
  if [ ! -f "$src" ]; then
    warn "$(pretty "$src") is missing; VS Code's settings link was not made"
    return 0
  fi
  if [ -L "$dest" ] && [ "$dest" -ef "$src" ]; then
    ok "$(pretty "$dest")"
  elif [ -e "$dest" ] || [ -L "$dest" ]; then
    warn "$(pretty "$dest") already exists and isn't the tracked settings; kept"
  elif mkdir -p "$(dirname "$dest")" && exact_symlink "$src" "$dest"; then
    ok "$(pretty "$dest") → $(pretty "$src")"
  else
    warn "could not link $(pretty "$dest")"
  fi
}

# Hyperkey's portable preferences (Caps Lock -> Hyper ⌃⌥⇧⌘, launch on login) are
# imported with `defaults import` only when Hyperkey has no settings yet: no
# readable defaults domain and no prefs plist under ~/Library/Preferences.
apply_hyperkey_config() {
  local snap="$CONFIG/hyperkey/com.knollsoft.Hyperkey.plist" domain=com.knollsoft.Hyperkey
  local prefs="$HOME/Library/Preferences/com.knollsoft.Hyperkey.plist"
  if ! app_installed Hyperkey; then
    info "${DIM}Hyperkey isn't installed; its settings are applied on a later run${N}"
    return 0
  fi
  if [ ! -f "$snap" ]; then
    warn "$(pretty "$snap") is missing; Hyperkey's settings were not applied"
    return 0
  fi
  if "$DEFAULTS_BIN" read "$domain" >/dev/null 2>&1 || [ -e "$prefs" ] || [ -L "$prefs" ]; then
    ok "Hyperkey already has settings; kept"
  elif ! _plist_lint "$snap"; then
    warn "$(pretty "$snap") isn't a valid plist; Hyperkey's settings were not applied"
  elif "$DEFAULTS_BIN" import "$domain" "$snap"; then
    ok "Hyperkey settings imported (takes effect at Hyperkey's next start; grant Accessibility access when prompted)"
  else
    warn "could not import Hyperkey's settings; the next run retries"
  fi
}

# _link_agent_entry TARGET DEST: symlink DEST -> TARGET, backing up any conflicting file/link.
_link_agent_entry() {
  local target="$1" dest="$2"
  [ -e "$target" ] || return 0
  if [ -L "$dest" ] && [ "$dest" -ef "$target" ]; then
    ok "$(pretty "$dest")"
    return 0
  fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    backup "$dest" || { warn "could not back up $(pretty "$dest"); skipped"; return 0; }
  fi
  if mkdir -p "$(dirname "$dest")" && exact_symlink "$target" "$dest"; then
    ok "$(pretty "$dest") → $(pretty "$target")"
  else
    warn "could not link $(pretty "$dest")"
  fi
}

# Agent & Second Brain configs: links global rules, custom subagents, skills, GEMINI.md,
# and CLAUDE.md from ~/Developer/second-brain/agents into ~/.gemini and ~/.claude,
# and non-destructively merges hooks.json plus the scoped second-brain MCP server.
apply_antigravity_config() {
  local sb_dir="${SECOND_BRAIN_DIR:-$HOME/Developer/second-brain}"
  local src="$sb_dir/agents" gdir="$HOME/.gemini/config" item name rc=0
  if [ ! -d "$src" ]; then
    if [ -d "$sb_dir" ]; then
      warn "$(pretty "$src") is missing; agent configs were not applied"
    else
      info "${DIM}$(pretty "$sb_dir") isn't present yet; agent configs apply after Second Brain sync${N}"
    fi
    return 0
  fi
  mkdir -p "$gdir" || { warn "could not create $(pretty "$gdir")"; return 0; }

  [ -f "$src/GEMINI.md" ] && _link_agent_entry "$src/GEMINI.md" "$HOME/.gemini/GEMINI.md"
  [ -f "$src/CLAUDE.md" ] && _link_agent_entry "$src/CLAUDE.md" "$HOME/.claude/CLAUDE.md"

  for item in "$src"/rules/*.md; do
    [ -e "$item" ] || continue
    _link_agent_entry "$item" "$gdir/rules/$(basename "$item")"
  done

  for item in "$src"/skills/*; do
    [ -d "$item" ] || continue
    name="$(basename "$item")"
    _link_agent_entry "$item" "$gdir/skills/$name"
    _link_agent_entry "$item" "$HOME/.claude/skills/$name"
  done

  for item in "$src"/agents/*; do
    [ -e "$item" ] || continue
    name="$(basename "$item")"
    case "$name" in
      *.md) _link_agent_entry "$item" "$gdir/agents/$name" ;;
      *) [ -d "$item" ] && _link_agent_entry "$item" "$gdir/agents/$name" ;;
    esac
  done

  python3 -B - "$src/hooks.json" "$gdir/hooks.json" "$gdir/mcp_config.json" "$sb_dir" <<'PY' || rc=$?
import json, os, shutil, sys

src_hooks, dst_hooks, dst_mcp, sb_dir = sys.argv[1:5]

def load_json_dict(path):
    if not os.path.exists(path):
        return {}
    with open(path, "r", encoding="utf-8") as f:
        raw = f.read().strip()
    if not raw:
        return {}
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("top-level JSON value must be an object")
    return data

def write_json(path, data):
    tmp = f"{path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(tmp, path)

errors = []
if os.path.isfile(src_hooks):
    try:
        want_hooks = load_json_dict(src_hooks)
        cur_hooks = load_json_dict(dst_hooks)
        changed = False
        for k, v in want_hooks.items():
            if cur_hooks.get(k) != v:
                cur_hooks[k] = v
                changed = True
        if changed:
            write_json(dst_hooks, cur_hooks)
    except Exception as exc:
        errors.append(f"hooks.json: {exc}")

try:
    cur_mcp = load_json_dict(dst_mcp)
    servers = cur_mcp.get("mcpServers")
    if servers is None:
        servers = {}
        cur_mcp["mcpServers"] = servers
    if not isinstance(servers, dict):
        raise ValueError("mcpServers must be an object")
    npx_bin = shutil.which("npx") or "/opt/homebrew/bin/npx"
    sb_server = {
        "command": npx_bin,
        "args": ["-y", "@modelcontextprotocol/server-filesystem", sb_dir],
        "env": {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"},
    }
    if servers.get("second-brain") != sb_server:
        servers["second-brain"] = sb_server
        write_json(dst_mcp, cur_mcp)
except Exception as exc:
    errors.append(f"mcp_config.json: {exc}")

if errors:
    sys.stderr.write("; ".join(errors) + "\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Antigravity hooks & Second Brain MCP configured in $(pretty "$gdir")"
  else
    warn "could not update Antigravity hooks/MCP in $(pretty "$gdir") (check JSON syntax)"
  fi
}

# Register the Blender MCP server (uvx mcp-for-blender) in ~/.gemini/config/mcp_config.json
# when Blender is installed, preserving all other MCP servers and malformed JSON.
apply_blender_mcp_config() {
  if ! app_installed Blender; then
    return 0
  fi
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

_run_with_optional_timeout() {
  local secs="$1"
  shift
  if declare -F run_with_timeout >/dev/null 2>&1; then
    run_with_timeout "$secs" "$@"
  else
    "$@"
  fi
}

# Install and enable the MCP for Blender addon in Blender's user addons directory
# when Blender is installed, preserving existing user preferences and skipping
# network/writes when already enabled.
apply_blender_mcp_addon() {
  if ! app_installed Blender; then
    return 0
  fi
  local blender_app blender_bin uvx_bin addon_url probe_out="" status="" addons_dir="" version_tag=""
  local blender_cfg_base="$HOME/Library/Application Support/Blender"
  blender_app="$(_app_bundle_path Blender)" || return 0
  blender_bin="${BLENDER_BIN:-$blender_app/Contents/MacOS/Blender}"
  if [ ! -x "$blender_bin" ]; then
    warn "Blender executable not found at $(pretty "$blender_bin")"
    return 0
  fi
  uvx_bin="${UVX_BIN:-$(command -v uvx 2>/dev/null || printf '/opt/homebrew/bin/uvx')}"
  addon_url="${BLENDER_ADDON_URL:-https://raw.githubusercontent.com/ahujasid/mcp-for-blender/main/addon.py}"

  local probe_py
  probe_py='import addon_utils, bpy
names = {"MCP for Blender", "Blender MCP"}
enabled = {a.module for a in bpy.context.preferences.addons}
found = any(m.__name__ in enabled and addon_utils.module_bl_info(m).get("name") in names for m in addon_utils.modules(refresh=True))
print("DOTFILES_MCP_STATUS:" + ("enabled" if found else "missing"))
print("DOTFILES_MCP_ADDONS:" + (bpy.utils.user_resource("SCRIPTS", path="addons", create=False) or ""))
print("DOTFILES_MCP_VER:" + f"{bpy.app.version[0]}.{bpy.app.version[1]}")'

  probe_out="$(BLENDERMCP_NO_UPDATE_CHECK=1 _run_with_optional_timeout 60 "$blender_bin" --background --python-expr "$probe_py" 2>/dev/null || true)"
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
  if "$PGREP_BIN" -xi blender >/dev/null 2>&1; then
    warn "Blender is running; close Blender and rerun, or enable MCP for Blender in Settings > Add-ons"
    return 0
  fi

  local installed=0
  if [ -x "$uvx_bin" ]; then
    if _run_with_optional_timeout 60 "$uvx_bin" mcp-for-blender install-addon --addons-dir "$addons_dir" >/dev/null 2>&1; then
      installed=1
    fi
  fi
  if [ "$installed" -eq 0 ] && command -v curl >/dev/null 2>&1; then
    mkdir -p "$addons_dir" 2>/dev/null || true
    local tmp_addon="$addons_dir/.blender_mcp.py.tmp.$$"
    if _run_with_optional_timeout 60 curl -fsSL "$addon_url" -o "$tmp_addon" 2>/dev/null && [ -s "$tmp_addon" ]; then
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

  enable_out="$(BLENDERMCP_NO_UPDATE_CHECK=1 _run_with_optional_timeout 60 "$blender_bin" --background --python-expr "$enable_py" 2>/dev/null || true)"
  enable_ok="$(printf '%s\n' "$enable_out" | awk -F: '/^DOTFILES_MCP_ENABLE:/{print $2; exit}')"
  if [ "$enable_ok" = "ok" ]; then
    ok "Blender MCP addon installed and enabled in Blender"
  else
    warn "Blender MCP addon installed to $(pretty "$addons_dir/blender_mcp.py"), but could not be auto-enabled (enable Interface: MCP for Blender in Blender Settings > Add-ons)"
  fi
}

# Register ~/Developer/second-brain in Obsidian's obsidian.json when Obsidian
# and the vault exist, preserving all existing vaults and never clobbering JSON.
apply_obsidian_vault_config() {
  local vault="$HOME/Developer/second-brain"
  local cfg="$HOME/Library/Application Support/obsidian/obsidian.json" rc=0
  if ! app_installed Obsidian || [ ! -d "$vault" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$cfg")" || { warn "could not create $(pretty "$(dirname "$cfg")")"; return 0; }
  python3 -B - "$vault" "$cfg" <<'PY' || rc=$?
import hashlib, json, os, sys, time

vault_path = os.path.realpath(sys.argv[1])
cfg_path = sys.argv[2]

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
    if not isinstance(vaults, dict):
        raise ValueError("vaults must be an object")

    for entry in vaults.values():
        if isinstance(entry, dict) and entry.get("path"):
            if os.path.realpath(str(entry["path"])) == vault_path:
                sys.exit(0)

    has_open = any(isinstance(v, dict) and v.get("open") is True for v in vaults.values())
    vid = hashlib.sha256(vault_path.encode("utf-8")).hexdigest()[:16]
    while vid in vaults:
        vid = hashlib.sha256((vid + vault_path).encode("utf-8")).hexdigest()[:16]

    vaults[vid] = {
        "path": vault_path,
        "ts": int(time.time() * 1000),
        "open": not has_open,
    }

    tmp = f"{cfg_path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, separators=(",", ":"))
    os.replace(tmp, cfg_path)
except Exception as exc:
    sys.stderr.write(f"obsidian.json: {exc}\n")
    sys.exit(1)
PY
  if [ "$rc" -eq 0 ]; then
    ok "Obsidian vault registered at $(pretty "$vault")"
  else
    warn "could not update $(pretty "$cfg") (check JSON syntax)"
  fi
}

# Configure Antigravity CLI (~/.gemini/antigravity-cli/settings.json) statusLine
# command without overwriting existing settings or clobbering malformed JSON.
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
    ok "Antigravity CLI statusLine configured in $(pretty "$cfg")"
  else
    warn "could not update $(pretty "$cfg") (check JSON syntax)"
  fi
}

# Seed Data Agent Kit (~/.config/data-agent-kit/config.json) when absent
# (preserving existing settings and malformed JSON), sync regional MCP endpoints
# when the Data Agent Kit plugin is installed, and set unset gcloud defaults.
apply_dak_config() {
  local cfg="$HOME/.config/data-agent-kit/config.json"
  local project_id="${DAK_PROJECT_ID:-gen-lang-client-0078664717}"
  local region="${DAK_REGION:-europe-west1}"
  local dak_script="${DAK_SETUP_SCRIPT:-$HOME/.gemini/config/plugins/data-agent-kit-plugin/skills/dak-setup/scripts/dak-setup.js}"
  local py_out="" rc=0 cfg_state="" eff_proj="" eff_reg=""

  if [ ! -e "$cfg" ] && [ ! -L "$cfg" ]; then
    mkdir -p "$(dirname "$cfg")" || { warn "could not create $(pretty "$(dirname "$cfg")")"; return 0; }
  fi

  py_out="$(python3 -B - "$cfg" "$project_id" "$region" <<'PY'
import json, os, sys

cfg_path, default_proj, default_reg = sys.argv[1:4]
services = [
    "BigQuery",
    "Knowledge Catalog",
    "AlloyDB",
    "Cloud SQL",
    "Spanner",
    "Bigtable",
    "Firestore",
    "Cloud Storage",
    "Apache Spark",
    "Apache Airflow",
    "Dataflow",
]

try:
    if os.path.exists(cfg_path) or os.path.islink(cfg_path):
        with open(cfg_path, "r", encoding="utf-8") as f:
            raw = f.read().strip()
        if not raw:
            raise ValueError("empty JSON file")
        data = json.loads(raw)
        if not isinstance(data, dict):
            raise ValueError("top-level JSON value must be an object")
        proj = data.get("projectId") if isinstance(data.get("projectId"), str) and data.get("projectId") else default_proj
        reg = data.get("region") if isinstance(data.get("region"), str) and data.get("region") else default_reg
        print("existing")
        print(proj)
        print(reg)
    else:
        data = {
            "projectId": default_proj,
            "region": default_reg,
            "services": services,
        }
        tmp = f"{cfg_path}.tmp.{os.getpid()}"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp, cfg_path)
        print("created")
        print(default_proj)
        print(default_reg)
except Exception as exc:
    sys.stderr.write(f"data-agent-kit/config.json: {exc}\n")
    sys.exit(1)
PY
)" || rc=$?

  if [ "$rc" -ne 0 ]; then
    warn "could not read $(pretty "$cfg") (check JSON syntax); Data Agent Kit sync skipped"
    return 0
  fi

  cfg_state="$(printf '%s\n' "$py_out" | awk 'NR==1')"
  eff_proj="$(printf '%s\n' "$py_out" | awk 'NR==2')"
  eff_reg="$(printf '%s\n' "$py_out" | awk 'NR==3')"

  if [ "$cfg_state" = "created" ]; then
    ok "Data Agent Kit config seeded at $(pretty "$cfg")"
  else
    ok "Data Agent Kit config kept at $(pretty "$cfg")"
  fi

  if [ -f "$dak_script" ]; then
    if command -v "$NODE_BIN" >/dev/null 2>&1; then
      if ANTIGRAVITY_AGENT=1 _run_with_optional_timeout 30 "$NODE_BIN" "$dak_script" sync >/dev/null 2>&1; then
        ok "Data Agent Kit MCP endpoints synced"
      else
        warn "could not sync Data Agent Kit MCP endpoints"
      fi
    else
      warn "node not found; Data Agent Kit MCP endpoints were not synced"
    fi
  fi

  if command -v "$GCLOUD_BIN" >/dev/null 2>&1; then
    local cur_proj="" cur_reg=""
    cur_proj="$(_run_with_optional_timeout 15 "$GCLOUD_BIN" config get-value project --quiet </dev/null 2>/dev/null || true)"
    if [ -z "$cur_proj" ] || [ "$cur_proj" = "(unset)" ]; then
      if [ -n "$eff_proj" ]; then
        if _run_with_optional_timeout 15 "$GCLOUD_BIN" config set project "$eff_proj" --quiet </dev/null >/dev/null 2>&1; then
          ok "gcloud default project set to $eff_proj"
        else
          warn "could not set gcloud default project to $eff_proj"
        fi
      fi
    fi

    cur_reg="$(_run_with_optional_timeout 15 "$GCLOUD_BIN" config get-value compute/region --quiet </dev/null 2>/dev/null || true)"
    if [ -z "$cur_reg" ] || [ "$cur_reg" = "(unset)" ]; then
      if [ -n "$eff_reg" ]; then
        if _run_with_optional_timeout 15 "$GCLOUD_BIN" config set compute/region "$eff_reg" --quiet </dev/null >/dev/null 2>&1; then
          ok "gcloud default compute/region set to $eff_reg"
        else
          warn "could not set gcloud default compute/region to $eff_reg"
        fi
      fi
    fi
  fi
}

# ensure_login_item NAME: add NAME.app to macOS Login Items (hidden) if not present.
ensure_login_item() {
  local name="$1" app_path status="" script
  if ! app_path="$(_app_bundle_path "$name")"; then
    info "${DIM}$name isn't installed; login item skipped${N}"
    return 0
  fi
  script='on run argv
  set itemName to item 1 of argv
  set itemPath to item 2 of argv
  tell application "System Events"
    repeat with li in (every login item)
      try
        if (path of li is itemPath) or (name of li is itemName) then
          return "exists"
        end if
      end try
    end repeat
    make login item at end with properties {name:itemName, path:itemPath, hidden:true}
    return "added"
  end tell
end run'
  if declare -F run_with_timeout >/dev/null 2>&1; then
    status="$(run_with_timeout 10 "$OSASCRIPT_BIN" - "$name" "$app_path" <<<"$script" 2>/dev/null || true)"
  else
    status="$("$OSASCRIPT_BIN" - "$name" "$app_path" <<<"$script" 2>/dev/null || true)"
  fi
  case "$status" in
    exists) ok "$name starts at login" ;;
    added)  ok "$name added to Login Items" ;;
    *)      warn "could not add $name to Login Items (allow Automation for System Events, or add it in System Settings > General > Login Items)" ;;
  esac
}

# Ensure utility apps start automatically when logging in.
apply_login_items() {
  local app
  for app in Thor BetterCmdTab Rectangle Hyperkey; do
    ensure_login_item "$app"
  done
}
