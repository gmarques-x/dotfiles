#!/usr/bin/env bash
# Fixture test for macos/app-configs.sh. Uses a temp HOME, fake app folders and a
# stub `defaults`; never touches the real user domain, apps or preferences.
# Run: bash tests/app-configs.test.sh
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

FAILS=0
check() { if [ "$1" = "$2" ]; then :; else FAILS=$((FAILS+1)); printf 'FAIL: %s (got [%s], want [%s])\n' "$3" "$1" "$2"; fi; }

# Stub defaults: one file per domain under $STUB_DB; "import" can be forced to fail.
STUB="$ROOT/defaults-stub"
cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
d="$STUB_DB/$2"
case "$1" in
  read)   if [ -n "${3-}" ]; then grep -q "^$3=" "$d" 2>/dev/null && grep "^$3=" "$d"; else [ -e "$d" ]; fi ;;
  write)  mkdir -p "$STUB_DB"; echo "$3=$5" >> "$d" ;;
  import) [ -z "${STUB_FAIL_IMPORT-}" ] && { mkdir -p "$STUB_DB"; cp "$3" "$d"; } ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$STUB"

# Stub pgrep: "Thor is running" while $ROOT/thor-running exists.
PGSTUB="$ROOT/pgrep-stub"
printf '#!/bin/sh\n[ -e "%s/thor-running" ]\n' "$ROOT" > "$PGSTUB"
chmod +x "$PGSTUB"

# Stub osascript: tracks login items in $STUB_LOGIN_ITEMS ("name|path").
OSASTUB="$ROOT/osascript-stub"
cat > "$OSASTUB" <<'EOF'
#!/usr/bin/env bash
[ -n "${STUB_FAIL_OSA-}" ] && exit 1
[ "$1" = "-" ] && shift
name="$1" path="$2"
cat >/dev/null
if [ -f "$STUB_LOGIN_ITEMS" ] && grep -qF "${name}|${path}" "$STUB_LOGIN_ITEMS"; then
  printf 'exists\n'
else
  printf '%s|%s\n' "$name" "$path" >> "$STUB_LOGIN_ITEMS"
  printf 'added\n'
fi
EOF
chmod +x "$OSASTUB"

# install.sh helpers, reduced to what the sourced file needs. backup() moves into
# $BACKUP like the real one and counts its calls.
info() { INFO+="$1"$'\n'; }; ok() { OUT+="ok:$1"$'\n'; }; warn() { OUT+="warn:$1"$'\n'; }
pretty() { printf '%s' "$1"; }
backup() {
  local rel="${1#"$HOME"/}"
  BACKUPS=$((BACKUPS+1))
  # RACE_ACTION simulates Thor saving (or the folder changing) just before the move.
  if [ "$1" = "$NATIVE_DIR" ] && [ -n "${RACE_ACTION-}" ]; then
    case "$RACE_ACTION" in
      edit)   printf '[{"a":2}]' > "$1/apps.json" ;;
      appear) printf '[{"b":1}]' > "$1/apps.json" ;;
      extra)  printf x > "$1/extra.txt" ;;
      vanish) rm -f "$1/apps.json" ;;
    esac
  fi
  mkdir -p "$(dirname "$BACKUP/$rel")" && mv "$1" "$BACKUP/$rel"
}
DIM= N=

# must CMD...: setup commands abort the whole run on error (expected negative cases
# are the assertions below, not setup).
must() { "$@" || { echo "setup failed: $*" >&2; exit 1; }; }
# app NAME: fake NAME.app in the fake system Applications folder.
app() { must mkdir -p "$SYSTEM_APPS_DIR/$1.app"; }

new_env() {  # fresh HOME with spaces in the XDG path, snapshots linked in
  chmod -R u+w "$ROOT/home" 2>/dev/null
  rm -rf "$ROOT/home" "$ROOT/sys apps" "$ROOT/db" "$ROOT/target.json" "$ROOT/backup" "$ROOT/other xdg" "$ROOT/thor-running" "$ROOT/foreign" "$ROOT/foreign2" "$ROOT/login-items"
  must mkdir -p "$ROOT/home/xdg conf" "$ROOT/sys apps"
  export HOME="$ROOT/home" STUB_DB="$ROOT/db" SYSTEM_APPS_DIR="$ROOT/sys apps" DEFAULTS_BIN="$STUB" PGREP_BIN="$PGSTUB" OSASCRIPT_BIN="$OSASTUB" STUB_LOGIN_ITEMS="$ROOT/login-items"
  unset STUB_FAIL_IMPORT STUB_FAIL_OSA
  DOTFILES="$REPO" BACKUP="$ROOT/backup"
  CONFIG="$HOME/xdg conf"
  # The previous installer's state: snapshot links.
  must ln -s "$REPO/thor" "$CONFIG/thor"; must ln -s "$REPO/rectangle" "$CONFIG/rectangle"; must ln -s "$REPO/hyperkey" "$CONFIG/hyperkey"
  NATIVE_DIR="$HOME/Library/Application Support/Thor"
  NATIVE="$NATIVE_DIR/apps.json"
  OUT= INFO= BACKUPS=0
}
. "$REPO/macos/app-configs.sh"
leftovers() { ls -A "$(dirname "$NATIVE")" 2>/dev/null | grep -c 'tmp' ; }

# Absent apps: nothing happens.
new_env; apply_thor_config; apply_rectangle_config
check "$([ -e "$NATIVE" ] && echo y || echo n)" n "absent Thor: no file"
check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y || echo n)" n "absent Rectangle: no import"

# Fresh restore, then a second run.
new_env; app Thor; app Rectangle
apply_thor_config; apply_rectangle_config
check "$(cmp -s "$NATIVE" "$REPO/thor/apps.json" && echo same)" same "fresh Thor copy"
check "$(cat "$STUB_DB/me.alvinzhu.Thor")" "enableMenuBarIcon=false" "Thor menu setting"
check "$(cmp -s "$STUB_DB/com.knollsoft.Rectangle" "$REPO/rectangle/com.knollsoft.Rectangle.plist" && echo same)" same "fresh Rectangle import is a byte-for-byte copy"
check "$(leftovers)" 0 "no temp files after publish"
echo 'mine' > "$NATIVE"; : > "$STUB_DB/com.knollsoft.Rectangle"
apply_thor_config; apply_rectangle_config
check "$(cat "$NATIVE")" mine "second run keeps Thor file"
check "$(wc -c < "$STUB_DB/com.knollsoft.Rectangle" | tr -d ' ')" 0 "second run keeps Rectangle"

# Existing apps.json forms are preserved: [], zero-byte, symlink (also dangling).
for form in empty-array zero symlink dangling; do
  new_env; app Thor; must mkdir -p "$(dirname "$NATIVE")"
  case "$form" in
    empty-array) printf '[]' > "$NATIVE" ;;
    zero) : > "$NATIVE" ;;
    symlink) printf '[]' > "$ROOT/target.json"; must ln -s "$ROOT/target.json" "$NATIVE" ;;
    dangling) must ln -s "$ROOT/missing.json" "$NATIVE" ;;
  esac
  apply_thor_config
  case "$form" in
    empty-array) check "$(cat "$NATIVE")" "[]" "$form kept" ;;
    zero) check "$(wc -c < "$NATIVE" | tr -d ' ')" 0 "$form kept" ;;
    symlink) check "$([ -L "$NATIVE" ] && cat "$ROOT/target.json")" "[]" "$form kept" ;;
    dangling) check "$([ -L "$NATIVE" ] && [ ! -e "$ROOT/missing.json" ] && echo y)" y "$form kept" ;;
  esac
  check "$(leftovers)" 0 "$form: no temp files"
done

# A competing writer creates the destination during publish: it is kept.
# The fixture PATH holds a fake `link` that creates the rival, then runs /bin/link.
FAKEBIN="$ROOT/fakebin"; must mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/link" <<'EOF'
#!/bin/sh
case "$RIVAL" in
  file) printf rival > "$2" ;;
  dir)  mkdir "$2" ;;
esac
exec /bin/link "$@"
EOF
must chmod +x "$FAKEBIN/link"
link() { echo "shell function link must be bypassed" >&2; return 1; }   # like install.sh's

new_env; app Thor
RIVAL=file PATH="$FAKEBIN:$PATH" apply_thor_config
check "$(cat "$CONFIG/thor/apps.json")" rival "competing writer kept"
check "$([ -e "$NATIVE_DIR" ] || [ -L "$NATIVE_DIR" ] && echo y || echo n)" n "competing writer: Thor's folder not moved"
check "$(ls -A "$CONFIG/thor" | grep -c tmp)" 0 "race: no temp files"

# A competing real directory: nothing is linked into it, and the temp is cleaned.
new_env; app Thor
RIVAL=dir PATH="$FAKEBIN:$PATH" apply_thor_config
check "$([ -d "$CONFIG/thor/apps.json" ] && echo dir)" dir "competing directory kept"
check "$(ls -A "$CONFIG/thor/apps.json" | wc -l | tr -d ' ')" 0 "competing directory stays empty"
check "$(ls -A "$CONFIG/thor" | grep -c tmp)" 0 "dir race: no temp files"

# Failed publish (unwritable folder): no partial native file, and a retry works.
new_env; app Thor; must mkdir -p "$(dirname "$NATIVE")"; must chmod 555 "$(dirname "$NATIVE")"
apply_thor_config 2>/dev/null   # a "Permission denied" is the expected failure
# The unwritable folder can't be moved aside (warn), and the fallback copy fails too (warn).
check "$(printf '%s' "$OUT" | grep -c '^warn:could not move')" 1 "failed move warns"
check "$(printf '%s' "$OUT" | grep -c '^warn:could not copy')" 1 "failed publish warns"
check "$(leftovers)" 0 "failed publish leaves no temp files"
check "$([ -f "$NATIVE" ] && echo y || echo n)" n "failed publish leaves no partial apps.json"
check "$([ -d "$CONFIG/thor" ] && [ ! -L "$CONFIG/thor" ] && echo y)" y "failed move keeps the staged live folder"
check "$([ -L "$BACKUP/${CONFIG#"$HOME"/}/thor" ] && echo y)" y "failed move leaves the old link in the backup"
check "$([ -d "$NATIVE_DIR" ] && [ ! -L "$NATIVE_DIR" ] && echo y)" y "failed move keeps Thor's folder"
must chmod 755 "$(dirname "$NATIVE")"; apply_thor_config   # resumes from the staged copy
check "$(cmp -s "$NATIVE" "$REPO/thor/apps.json" && echo same)" same "retry after failed publish"

# Rectangle: failed import then retry; existing prefs plist (file or link) guards.
new_env; app Rectangle
STUB_FAIL_IMPORT=1 apply_rectangle_config
check "$(printf '%s' "$OUT" | grep -c '^warn:could not import')" 1 "failed import warns"
check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y || echo n)" n "failed import leaves no domain"
apply_rectangle_config
check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y)" y "retry imports"
for form in file link; do
  new_env; app Rectangle; must mkdir -p "$HOME/Library/Preferences"
  p="$HOME/Library/Preferences/com.knollsoft.Rectangle.plist"
  if [ "$form" = file ]; then : > "$p"; else must ln -s "$ROOT/nowhere.plist" "$p"; fi
  apply_rectangle_config
  check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y || echo n)" n "prefs $form guards import"
done

# Home Applications counts as installed.
new_env; must mkdir -p "$HOME/Applications/Rectangle.app"; apply_rectangle_config
check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y)" y "home Applications"

# ---- Thor relocation to a local folder under XDG_CONFIG_HOME ----
SEED_SUM="$(cksum < "$REPO/thor/apps.json")"
live_is_local() { [ -d "$CONFIG/thor" ] && [ ! -L "$CONFIG/thor" ] && [ "$(readlink "$NATIVE_DIR")" = "$CONFIG/thor" ]; }
seed_untouched() { [ "$(cksum < "$REPO/thor/apps.json")" = "$SEED_SUM" ]; }

# Prior installer link + no native folder: the link is replaced by a real folder.
new_env; app Thor
apply_thor_config
check "$(live_is_local && echo y)" y "old link: folder is local and linked from Library"
check "$(cmp -s "$CONFIG/thor/apps.json" "$REPO/thor/apps.json" && echo same)" same "old link: apps.json seeded"
check "$([ -L "$BACKUP/${CONFIG#"$HOME"/}/thor" ] && echo y)" y "old link: backed up"
check "$([ -L "$CONFIG/thor/defaults.plist" ] && [ "$CONFIG/thor/defaults.plist" -ef "$REPO/thor/defaults.plist" ] && echo y)" y "old link: defaults.plist snapshot still reachable"
# Live edits go through the directory link, replacing by name like Thor does.
printf '[{"edit":1}]' > "$NATIVE_DIR/apps.json.tmp" && mv "$NATIVE_DIR/apps.json.tmp" "$NATIVE_DIR/apps.json"
check "$(cat "$CONFIG/thor/apps.json")" '[{"edit":1}]' "live edit lands in the XDG folder"
check "$(seed_untouched && echo y)" y "live edit never reaches the tracked seed"
# Repeat run: nothing moves, the edit stays.
B0=$BACKUPS; apply_thor_config
check "$BACKUPS" "$B0" "repeat run makes no backup"
check "$(cat "$NATIVE")" '[{"edit":1}]' "repeat run keeps the live edit"
check "$(live_is_local && echo y)" y "repeat run keeps the layout"

# Fresh install without the old link.
new_env; app Thor; rm "$CONFIG/thor"
apply_thor_config
check "$(live_is_local && echo y)" y "fresh: local folder"
check "$(cmp -s "$NATIVE" "$REPO/thor/apps.json" && echo same)" same "fresh: seeded"
check "$BACKUPS" 0 "fresh: nothing backed up"

# Existing native settings move over and the original folder is backed up.
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[{"mine":1}]' > "$NATIVE"
apply_thor_config
check "$(live_is_local && echo y)" y "native: relocated"
check "$(cat "$CONFIG/thor/apps.json")" '[{"mine":1}]' "native: contents kept"
check "$(cat "$BACKUP/Library/Application Support/Thor/apps.json")" '[{"mine":1}]' "native: original folder backed up"
check "$(seed_untouched && echo y)" y "native: seed untouched"

# Conflicts leave everything as it was.
conflict_unchanged() {  # NAME: old link still there (unless said otherwise) and seed intact
  check "$(seed_untouched && echo y)" y "$1: seed untouched"
  check "$BACKUPS" 0 "$1: nothing backed up"
}
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[]' > "$NATIVE"; printf x > "$NATIVE_DIR/other.txt"
apply_thor_config
check "$([ -L "$CONFIG/thor" ] && [ ! -L "$NATIVE_DIR" ] && cat "$NATIVE_DIR/other.txt")" x "extra files: kept"
conflict_unchanged "extra files"

new_env; app Thor; must mkdir -p "$NATIVE_DIR" "$ROOT/foreign"; printf '[]' > "$NATIVE"
rm "$CONFIG/thor"; must mkdir "$CONFIG/thor"; printf live > "$CONFIG/thor/apps.json"
apply_thor_config
check "$(cat "$CONFIG/thor/apps.json")" live "both sides: live folder kept"
check "$(cat "$NATIVE")" "[]" "both sides: native kept"
conflict_unchanged "both sides"

new_env; app Thor; must mkdir -p "$NATIVE_DIR" "$ROOT/foreign"; printf '[]' > "$NATIVE"
rm "$CONFIG/thor"; printf 'secret' > "$ROOT/foreign/apps.json"; must ln -s "$ROOT/foreign" "$CONFIG/thor"
apply_thor_config
check "$(readlink "$CONFIG/thor")" "$ROOT/foreign" "foreign link: kept"
check "$(cat "$ROOT/foreign/apps.json")" secret "foreign link: target not followed or changed"
check "$(ls -A "$ROOT/foreign" | wc -l | tr -d ' ')" 1 "foreign link: nothing added to its target"
check "$(cat "$NATIVE")" "[]" "foreign link: native kept"
conflict_unchanged "foreign link"

new_env; app Thor; must mkdir -p "$(dirname "$NATIVE_DIR")" "$ROOT/foreign"; printf mine > "$ROOT/foreign/apps.json"
must ln -s "$ROOT/foreign" "$NATIVE_DIR"
apply_thor_config
check "$(readlink "$NATIVE_DIR")" "$ROOT/foreign" "foreign native link: kept"
check "$(ls -A "$ROOT/foreign")" apps.json "foreign native link: target untouched"
check "$([ -L "$CONFIG/thor" ] && echo y)" y "foreign native link: old link kept"
conflict_unchanged "foreign native link"

new_env; app Thor; must mkdir -p "$HOME/Library/Containers/me.alvinzhu.Thor" "$NATIVE_DIR"; printf '[]' > "$NATIVE"
apply_thor_config
check "$([ ! -L "$NATIVE_DIR" ] && [ -L "$CONFIG/thor" ] && echo y)" y "sandboxed: nothing moved"

# Thor running: the current setup stays, with a hint.
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[{"run":1}]' > "$NATIVE"; : > "$ROOT/thor-running"
apply_thor_config
check "$([ ! -L "$NATIVE_DIR" ] && [ -L "$CONFIG/thor" ] && cat "$NATIVE")" '[{"run":1}]' "running: setup kept"
check "$(printf '%s' "$INFO" | grep -c 'Quit Thor')" 1 "running: tells how to apply later"
conflict_unchanged "running"
rm "$ROOT/thor-running"; apply_thor_config
check "$(live_is_local && echo y)" y "after quitting: relocated"
check "$(cat "$NATIVE")" '[{"run":1}]' "after quitting: edit kept"

# pgrep unavailable or failing (not exit 0 or 1): defer, change nothing.
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[{"u":1}]' > "$NATIVE"
PGREP_BIN="$ROOT/no-such-pgrep" apply_thor_config
check "$([ ! -L "$NATIVE_DIR" ] && [ -L "$CONFIG/thor" ] && cat "$NATIVE")" '[{"u":1}]' "unknown pgrep: setup kept"
check "$(printf '%s' "$OUT" | grep -c '^warn:could not tell whether Thor is running')" 1 "unknown pgrep: reported"
conflict_unchanged "unknown pgrep"

# The old link is a link, so nothing live can land in the tracked folder.
new_env; app Thor; REPO_LIST="$(ls -A "$REPO/thor")"
apply_thor_config; printf '[{"x":1}]' > "$NATIVE"
check "$(ls -A "$REPO/thor")" "$REPO_LIST" "tracked thor/ gains no files"
check "$(seed_untouched && echo y)" y "tracked apps.json unchanged by live writes"

# Link creation loses a race: a real folder shows up at Thor's path. It is kept,
# and the previous folder stays in the backup.
real_exact_symlink() { python3 -I -c 'import os,sys; os.symlink(sys.argv[1], sys.argv[2])' "$1" "$2" 2>/dev/null; }
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[{"r":1}]' > "$NATIVE"
exact_symlink() { mkdir "$2"; real_exact_symlink "$@"; }
apply_thor_config
check "$([ -d "$NATIVE_DIR" ] && [ ! -L "$NATIVE_DIR" ] && [ -z "$(ls -A "$NATIVE_DIR")" ] && echo y)" y "link race: the new folder is kept untouched"
check "$(cat "$BACKUP/Library/Application Support/Thor/apps.json")" '[{"r":1}]' "link race: previous folder preserved"
check "$(cat "$CONFIG/thor/apps.json")" '[{"r":1}]' "link race: staged copy kept"

# Link creation fails with nothing in the way: the folder is put back, the staged copy stays,
# and a retry finishes.
new_env; app Thor; must mkdir -p "$NATIVE_DIR"; printf '[{"f":1}]' > "$NATIVE"
exact_symlink() { return 1; }
apply_thor_config
check "$([ -d "$NATIVE_DIR" ] && [ ! -L "$NATIVE_DIR" ] && cat "$NATIVE")" '[{"f":1}]' "failed link: folder restored"
check "$(cat "$CONFIG/thor/apps.json")" '[{"f":1}]' "failed link: staged copy kept"
exact_symlink() { real_exact_symlink "$@"; }
apply_thor_config
check "$(live_is_local && cat "$NATIVE")" '[{"f":1}]' "failed link: retry finishes"

# A managed link whose live folder lost apps.json: restoring fails loudly, never silently.
new_env; app Thor; must mkdir -p "$(dirname "$NATIVE_DIR")"; rm "$CONFIG/thor"; must mkdir "$CONFIG/thor"
must ln -s "$CONFIG/thor" "$NATIVE_DIR"; must chmod 555 "$CONFIG/thor"
apply_thor_config 2>/dev/null
check "$(printf '%s' "$OUT" | grep -c "^warn:.*apps.json is missing there")" 1 "missing live apps.json is reported"
check "$(printf '%s' "$OUT" | grep -c "^ok:Thor's apps.json lives")" 0 "missing live apps.json is not reported as done"
must chmod 755 "$CONFIG/thor"

# A backup destination that already exists blocks the move.
new_env; app Thor; must mkdir -p "$NATIVE_DIR" "$BACKUP/Library/Application Support/Thor"; printf '[]' > "$NATIVE"
apply_thor_config
check "$([ ! -L "$NATIVE_DIR" ] && cat "$NATIVE")" "[]" "existing backup destination: Thor's folder kept"

# Thor changes between the first look and the move: the folder goes back, both copies
# stay, nothing is relinked, no fallback write, no menu preference write.
for act in edit appear extra vanish; do
  new_env; app Thor; must mkdir -p "$NATIVE_DIR"
  if [ "$act" != appear ]; then printf '[{"a":1}]' > "$NATIVE"; fi
  RACE_ACTION=$act apply_thor_config
  check "$([ -d "$NATIVE_DIR" ] && [ ! -L "$NATIVE_DIR" ] && echo y)" y "native race ($act): folder restored"
  check "$(printf '%s' "$OUT" | grep -c '^warn:.*changed while it was being moved')" 1 "native race ($act): warned"
  check "$([ -e "$STUB_DB/me.alvinzhu.Thor" ] && echo y || echo n)" n "native race ($act): no preference write"
  case "$act" in
    edit)   check "$(cat "$NATIVE")" '[{"a":2}]' "native race (edit): the newer native save kept"
            check "$(cat "$CONFIG/thor/apps.json")" '[{"a":1}]' "native race (edit): staged copy kept" ;;
    appear) check "$(cat "$NATIVE")" '[{"b":1}]' "native race (appear): the new native file kept"
            check "$(cmp -s "$CONFIG/thor/apps.json" "$REPO/thor/apps.json" && echo same)" same "native race (appear): staged seed kept" ;;
    extra)  check "$(cat "$NATIVE_DIR/extra.txt")" x "native race (extra): extra entry kept"
            check "$(cat "$NATIVE")" '[{"a":1}]' "native race (extra): native apps.json kept" ;;
    vanish) check "$([ -e "$NATIVE" ] && echo y || echo n)" n "native race (vanish): nothing invented in native"
            check "$(cat "$CONFIG/thor/apps.json")" '[{"a":1}]' "native race (vanish): staged copy kept" ;;
  esac
  check "$(seed_untouched && echo y)" y "native race ($act): tracked seed untouched"
done

# The fallback copy has its own guards: no write through a foreign native link, and
# none unless pgrep says Thor is closed, even when the XDG step returned "blocked".
new_env; app Thor; must mkdir -p "$(dirname "$NATIVE_DIR")" "$ROOT/foreign" "$ROOT/foreign2"
rm "$CONFIG/thor"; must ln -s "$ROOT/foreign" "$CONFIG/thor"; must ln -s "$ROOT/foreign2" "$NATIVE_DIR"
apply_thor_config
check "$({ ls -A "$ROOT/foreign2"; ls -A "$ROOT/foreign"; } | grep -c .)" 0 "fallback: foreign native link gets nothing"
check "$([ -e "$STUB_DB/me.alvinzhu.Thor" ] && echo y || echo n)" n "fallback: foreign native link, no preference write"
for how in unknown running; do
  new_env; app Thor; CONFIG="relative/xdg"   # relative XDG makes the XDG step return "blocked"
  case "$how" in
    unknown) PGREP_BIN="$ROOT/no-such-pgrep" apply_thor_config ;;
    running) : > "$ROOT/thor-running"; apply_thor_config ;;
  esac
  check "$([ -e "$NATIVE_DIR" ] || [ -L "$NATIVE_DIR" ] && echo y || echo n)" n "fallback ($how): nothing written to Thor's folder"
  check "$([ -e "$STUB_DB/me.alvinzhu.Thor" ] && echo y || echo n)" n "fallback ($how): no preference write"
done
new_env; app Thor; CONFIG="relative/xdg"; must mkdir -p "$(dirname "$NATIVE_DIR")" "$ROOT/foreign"; must ln -s "$ROOT/foreign" "$NATIVE_DIR"
apply_thor_config
check "$(ls -A "$ROOT/foreign" | wc -l | tr -d ' ')" 0 "fallback: relative XDG plus foreign native link writes nothing"

# Not installed: the old link and everything else stay.
new_env; apply_thor_config
check "$([ -L "$CONFIG/thor" ] && [ ! -e "$NATIVE_DIR" ] && echo y)" y "uninstalled: untouched"

# Custom absolute XDG_CONFIG_HOME, and a relative one (falls back to the old behavior).
new_env; app Thor; CONFIG="$ROOT/other xdg"; must mkdir -p "$CONFIG"
apply_thor_config
check "$([ "$(readlink "$NATIVE_DIR")" = "$ROOT/other xdg/thor" ] && [ -f "$ROOT/other xdg/thor/apps.json" ] && echo y)" y "custom XDG: used"
new_env; app Thor; CONFIG="relative/xdg"
apply_thor_config
check "$([ ! -L "$NATIVE_DIR" ] && cmp -s "$NATIVE" "$REPO/thor/apps.json" && echo same)" same "relative XDG: old behavior"
check "$(printf '%s' "$OUT" | grep -c "^warn:XDG_CONFIG_HOME isn't an absolute")" 1 "relative XDG: warns"

# An existing XDG defaults.plist is kept (already-relocated layout, repeat run).
new_env; app Thor; rm "$CONFIG/thor"; must mkdir "$CONFIG/thor"
printf '[]' > "$CONFIG/thor/apps.json"; printf mine > "$CONFIG/thor/defaults.plist"
must mkdir -p "$(dirname "$NATIVE_DIR")"; must ln -s "$CONFIG/thor" "$NATIVE_DIR"
apply_thor_config
check "$(cat "$CONFIG/thor/defaults.plist")" mine "existing defaults.plist kept"
check "$([ -L "$CONFIG/thor/defaults.plist" ] && echo y || echo n)" n "existing defaults.plist not replaced by a link"

# XDG_CONFIG_HOME that is, or links into, the dotfiles checkout: Thor is not touched.
FAKE="$ROOT/fake checkout"; rm -rf "$FAKE" "$ROOT/alias"
must mkdir -p "$FAKE/thor" "$FAKE/sub"; printf '[{"git":1}]' > "$FAKE/thor/apps.json"; printf '<plist/>' > "$FAKE/thor/defaults.plist"
must ln -s "$FAKE" "$ROOT/alias"
FAKE_SUM="$(cksum < "$FAKE/thor/apps.json")"; FAKE_LIST="$(ls -A "$FAKE/thor")"
for base in "$FAKE" "$ROOT/alias" "$ROOT/alias/sub" "$ROOT/alias/not-yet/deeper"; do
  new_env; app Thor; DOTFILES="$FAKE"; CONFIG="$base"
  must mkdir -p "$NATIVE_DIR"; printf '[{"mine":1}]' > "$NATIVE"
  apply_thor_config
  check "$([ ! -L "$NATIVE_DIR" ] && cat "$NATIVE")" '[{"mine":1}]' "repo guard ($base): native untouched"
  check "$(cksum < "$FAKE/thor/apps.json")" "$FAKE_SUM" "repo guard ($base): tracked apps.json untouched"
  check "$(ls -A "$FAKE/thor")" "$FAKE_LIST" "repo guard ($base): tracked thor/ gains nothing"
  check "$(printf '%s' "$OUT" | grep -c '^warn:XDG_CONFIG_HOME is, or links into')" 1 "repo guard ($base): reported"
  check "$BACKUPS" 0 "repo guard ($base): nothing moved"
done
# An ordinary parent (not the checkout) still works with a fake checkout elsewhere.
new_env; app Thor; DOTFILES="$FAKE"; rm "$CONFIG/thor"; apply_thor_config
check "$(live_is_local && echo y)" y "ordinary XDG parent still relocates"
check "$(cksum < "$FAKE/thor/apps.json")" "$FAKE_SUM" "ordinary parent: fake checkout untouched"
rm -rf "$FAKE" "$ROOT/alias"

# ---- Thor and the checkout: exact git-path guards ----
FAKE="$ROOT/fake checkout"; rm -rf "$FAKE"
must mkdir -p "$FAKE/thor" "$FAKE/appsup"; printf '[{"git":1}]' > "$FAKE/thor/apps.json"; printf '<plist/>' > "$FAKE/thor/defaults.plist"
printf '{"git":1}' > "$FAKE/live.json"
FAKE_LIST="$(ls -AR "$FAKE")"
nothing_changed() {  # NAME: checkout intact, no preference write, no relink
  check "$(ls -AR "$FAKE")" "$FAKE_LIST" "$1: checkout gains nothing"
  check "$(cat "$FAKE/live.json")" '{"git":1}' "$1: tracked file unchanged"
  check "$([ -e "$STUB_DB/me.alvinzhu.Thor" ] && echo y || echo n)" n "$1: no preference write"
}
# 1. A real local XDG folder whose apps.json is a link into the checkout, native absent or present.
for native in absent present; do
  new_env; app Thor; DOTFILES="$FAKE"; rm "$CONFIG/thor"; must mkdir "$CONFIG/thor"
  must ln -s "$FAKE/live.json" "$CONFIG/thor/apps.json"
  if [ "$native" = present ]; then must mkdir -p "$NATIVE_DIR"; printf '[{"n":1}]' > "$NATIVE"; fi
  apply_thor_config
  check "$([ -L "$CONFIG/thor/apps.json" ] && [ "$(readlink "$CONFIG/thor/apps.json")" = "$FAKE/live.json" ] && echo y)" y "live link guard ($native): link preserved"
  check "$(printf '%s' "$OUT" | grep -c "^warn:.*isn't a plain file, so nothing was changed")" 1 "live link guard ($native): reported"
  if [ "$native" = absent ]; then check "$([ -e "$NATIVE_DIR" ] || [ -L "$NATIVE_DIR" ] && echo y || echo n)" n "live link guard: no native folder or link"
  else check "$([ ! -L "$NATIVE_DIR" ] && cat "$NATIVE")" '[{"n":1}]' "live link guard: native kept"; fi
  nothing_changed "live link guard ($native)"
done
# 2. Application Support (or Thor's apps.json) links into the checkout: migration and fallback refuse.
for route in migrate fallback; do
  for shape in parent file; do
    new_env; app Thor; DOTFILES="$FAKE"
    if [ "$route" = fallback ]; then CONFIG="relative/xdg"; fi   # relative XDG makes the XDG step return "blocked"
    if [ "$shape" = parent ]; then
      must mkdir -p "$HOME/Library"; must ln -s "$FAKE/appsup" "$HOME/Library/Application Support"
    else
      must mkdir -p "$NATIVE_DIR"; must ln -s "$FAKE/live.json" "$NATIVE"
    fi
    apply_thor_config
    check "$(printf '%s' "$OUT" | grep -c "^warn:Thor's folder or its apps.json lies in or links into the dotfiles checkout")" 1 "native guard ($route, $shape): reported"
    check "$([ -L "$CONFIG/thor" ] || [ "$route" = fallback ] && echo y)" y "native guard ($route, $shape): old link kept"
    check "$BACKUPS" 0 "native guard ($route, $shape): nothing moved"
    nothing_changed "native guard ($route, $shape)"
  done
done
rm -rf "$FAKE"

# ---- BetterCmdTab config.json ----
BC() { echo "$CONFIG/bettercmdtab/config.json"; }
new_env; apply_bettercmdtab_config
check "$([ -e "$CONFIG/bettercmdtab" ] && echo y || echo n)" n "BetterCmdTab absent: nothing created"
new_env; app BetterCmdTab; apply_bettercmdtab_config
check "$(cat "$(BC)")" "{}" "BetterCmdTab: partial seed"
check "$(ls -A "$CONFIG/bettercmdtab" | wc -l | tr -d ' ')" 1 "BetterCmdTab: no temp files"
printf '{"a":1}' > "$(BC)"; apply_bettercmdtab_config
check "$(cat "$(BC)")" '{"a":1}' "BetterCmdTab: repeat keeps values"
new_env; app BetterCmdTab; must mkdir -p "$CONFIG/bettercmdtab"; must ln -s "$ROOT/nowhere.json" "$(BC)"
apply_bettercmdtab_config
check "$([ -L "$(BC)" ] && [ ! -e "$ROOT/nowhere.json" ] && echo y)" y "BetterCmdTab: dangling link kept"
new_env; app BetterCmdTab; CONFIG="relative/xdg"; apply_bettercmdtab_config
check "$([ -e relative ] && echo y || echo n)" n "BetterCmdTab: relative XDG skipped"
new_env; app BetterCmdTab; apply_bettercmdtab_config
check "$([ -e "$CONFIG/vorssaint" ] && echo y || echo n)" n "Vorssaint: never seeded"

# BetterCmdTab's config never lands in, or follows a link into, the checkout.
FAKE="$ROOT/fake checkout"; rm -rf "$FAKE" "$ROOT/alias" "$ROOT/cfg"
must mkdir -p "$FAKE/sub"; printf '{"git":1}' > "$FAKE/live.json"; must ln -s "$FAKE" "$ROOT/alias"
FAKE_LIST="$(ls -AR "$FAKE")"
# XDG itself is the checkout, or an alias of it (also one that doesn't exist yet below the alias).
for base in "$FAKE" "$ROOT/alias" "$ROOT/alias/sub" "$ROOT/alias/not-yet"; do
  new_env; app BetterCmdTab; DOTFILES="$FAKE"; CONFIG="$base"; apply_bettercmdtab_config
  check "$(ls -AR "$FAKE")" "$FAKE_LIST" "BetterCmdTab ($base): checkout gains nothing"
  check "$(printf '%s' "$OUT" | grep -c '^warn:.*links into the dotfiles checkout')" 1 "BetterCmdTab ($base): reported"
done
# The bettercmdtab folder, or config.json itself, is a link into the checkout.
new_env; app BetterCmdTab; DOTFILES="$FAKE"; CONFIG="$ROOT/cfg"; must mkdir -p "$CONFIG"; must ln -s "$FAKE/sub" "$CONFIG/bettercmdtab"
apply_bettercmdtab_config
check "$(ls -AR "$FAKE")" "$FAKE_LIST" "BetterCmdTab: folder link into checkout gains nothing"
check "$([ "$(readlink "$CONFIG/bettercmdtab")" = "$FAKE/sub" ] && echo y)" y "BetterCmdTab: folder link kept"
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 1 "BetterCmdTab: folder link reported"
for target in live.json missing.json; do
  new_env; app BetterCmdTab; DOTFILES="$FAKE"; CONFIG="$ROOT/cfg"; rm -rf "$CONFIG"; must mkdir -p "$CONFIG/bettercmdtab"
  must ln -s "$FAKE/$target" "$CONFIG/bettercmdtab/config.json"
  apply_bettercmdtab_config
  check "$(ls -AR "$FAKE")" "$FAKE_LIST" "BetterCmdTab: file link to $target gains nothing"
  check "$(readlink "$CONFIG/bettercmdtab/config.json")" "$FAKE/$target" "BetterCmdTab: file link to $target kept"
  check "$(printf '%s' "$OUT" | grep -c '^warn:.*links into the dotfiles checkout; kept')" 1 "BetterCmdTab: file link to $target reported"
done
check "$(cat "$FAKE/live.json")" '{"git":1}' "BetterCmdTab: tracked file unchanged"
# A local config next to a checkout elsewhere still gets its seed.
new_env; app BetterCmdTab; DOTFILES="$FAKE"; apply_bettercmdtab_config
check "$(cat "$CONFIG/bettercmdtab/config.json")" "{}" "BetterCmdTab: local seed with a checkout elsewhere"
rm -rf "$FAKE" "$ROOT/alias" "$ROOT/cfg"

# ---- VS Code link ----
VS="$CONFIG/vscode/settings.json"
new_env; apply_vscode_xdg_link
check "$([ -L "$CONFIG/vscode/settings.json" ] && [ "$CONFIG/vscode/settings.json" -ef "$REPO/vscode/settings.json" ] && echo y)" y "VS Code: linked"
apply_vscode_xdg_link
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 0 "VS Code: repeat run is quiet"
new_env; must mkdir -p "$CONFIG/vscode"; printf '{"mine":1}' > "$CONFIG/vscode/settings.json"
printf '{"ws":1}' > "$CONFIG/vscode/home.code-workspace"
apply_vscode_xdg_link
check "$(cat "$CONFIG/vscode/settings.json")" '{"mine":1}' "VS Code: existing settings kept"
check "$(cat "$CONFIG/vscode/home.code-workspace")" '{"ws":1}' "VS Code: workspace untouched"
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 1 "VS Code: conflict warns"
new_env; must mkdir -p "$CONFIG/vscode"; must ln -s "$ROOT/nowhere.json" "$CONFIG/vscode/settings.json"
apply_vscode_xdg_link
check "$(readlink "$CONFIG/vscode/settings.json")" "$ROOT/nowhere.json" "VS Code: foreign link kept"

# ---- Hyperkey plist import ----
new_env; apply_hyperkey_config
check "$([ -e "$STUB_DB/com.knollsoft.Hyperkey" ] && echo y || echo n)" n "absent Hyperkey: no import"
new_env; app Hyperkey; apply_hyperkey_config
check "$(cmp -s "$STUB_DB/com.knollsoft.Hyperkey" "$REPO/hyperkey/com.knollsoft.Hyperkey.plist" && echo same)" same "fresh Hyperkey import is a byte-for-byte copy"
: > "$STUB_DB/com.knollsoft.Hyperkey"; apply_hyperkey_config
check "$(wc -c < "$STUB_DB/com.knollsoft.Hyperkey" | tr -d ' ')" 0 "second run keeps Hyperkey domain"
new_env; app Hyperkey; must mkdir -p "$HOME/Library/Preferences"; printf 'existing' > "$HOME/Library/Preferences/com.knollsoft.Hyperkey.plist"
apply_hyperkey_config
check "$([ -e "$STUB_DB/com.knollsoft.Hyperkey" ] && echo y || echo n)" n "Hyperkey: existing prefs file kept"
new_env; app Hyperkey; rm "$CONFIG/hyperkey"; must mkdir -p "$CONFIG/hyperkey"; printf '<bad' > "$CONFIG/hyperkey/com.knollsoft.Hyperkey.plist"
apply_hyperkey_config
check "$(printf '%s' "$OUT" | grep -c "^warn:")" 1 "Hyperkey: invalid plist warns"
check "$([ -e "$STUB_DB/com.knollsoft.Hyperkey" ] && echo y || echo n)" n "Hyperkey: invalid plist not imported"
new_env; app Hyperkey; STUB_FAIL_IMPORT=1 apply_hyperkey_config
check "$(printf '%s' "$OUT" | grep -c "^warn:could not import Hyperkey's settings")" 1 "Hyperkey: failed import warns"

# ---- Agent & Second Brain configs ----
GDIR="$HOME/.gemini/config"
seed_sb_agents() {
  SB_AGENTS="$HOME/Developer/second-brain/agents"
  must mkdir -p "$SB_AGENTS/rules" "$SB_AGENTS/agents/custom-team" "$SB_AGENTS/skills/wrap" "$SB_AGENTS/skills/adr" "$SB_AGENTS/skills/review"
  printf '# Global Gemini\n' > "$SB_AGENTS/GEMINI.md"
  printf '# Global Claude\n' > "$SB_AGENTS/CLAUDE.md"
  printf '# DoD\n' > "$SB_AGENTS/rules/definition-of-done.md"
  printf '# Second Brain\n' > "$SB_AGENTS/rules/second-brain.md"
  printf -- '---\nname: verifier\n---\n' > "$SB_AGENTS/agents/verifier.md"
  printf -- '---\nname: custom-team\n---\n' > "$SB_AGENTS/agents/custom-team/agent.md"
  printf 'ignored\n' > "$SB_AGENTS/agents/ignored.txt"
  printf -- '---\nname: wrap\n---\n' > "$SB_AGENTS/skills/wrap/SKILL.md"
  printf -- '---\nname: adr\n---\n' > "$SB_AGENTS/skills/adr/SKILL.md"
  printf -- '---\nname: review\n---\n' > "$SB_AGENTS/skills/review/SKILL.md"
  printf '{"second-brain-auto":{"Stop":[{"type":"command","command":"true"}]}}\n' > "$SB_AGENTS/hooks.json"
}

# Missing vault/agents directory is a clean no-op.
new_env
apply_antigravity_config
check "$([ -e "$GDIR" ] && echo y || echo n)" n "Antigravity: absent second-brain/agents is a no-op"
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 0 "Antigravity: absent second-brain does not warn"

new_env; seed_sb_agents
apply_antigravity_config
check "$([ -L "$HOME/.gemini/GEMINI.md" ] && [ "$HOME/.gemini/GEMINI.md" -ef "$SB_AGENTS/GEMINI.md" ] && echo y)" y "Antigravity: GEMINI.md linked"
check "$([ -L "$HOME/.claude/CLAUDE.md" ] && [ "$HOME/.claude/CLAUDE.md" -ef "$SB_AGENTS/CLAUDE.md" ] && echo y)" y "Claude: CLAUDE.md linked"
check "$([ -L "$GDIR/rules/second-brain.md" ] && [ "$GDIR/rules/second-brain.md" -ef "$SB_AGENTS/rules/second-brain.md" ] && echo y)" y "Antigravity: second-brain rule linked"
check "$([ -L "$GDIR/rules/definition-of-done.md" ] && [ "$GDIR/rules/definition-of-done.md" -ef "$SB_AGENTS/rules/definition-of-done.md" ] && echo y)" y "Antigravity: definition-of-done rule linked"
check "$([ -L "$GDIR/agents/verifier.md" ] && [ "$GDIR/agents/verifier.md" -ef "$SB_AGENTS/agents/verifier.md" ] && echo y)" y "Antigravity: verifier agent linked"
check "$([ -L "$GDIR/agents/custom-team" ] && [ "$GDIR/agents/custom-team" -ef "$SB_AGENTS/agents/custom-team" ] && echo y)" y "Antigravity: directory custom agent linked"
check "$([ -e "$GDIR/agents/ignored.txt" ] || [ -L "$GDIR/agents/ignored.txt" ] && echo y || echo n)" n "Antigravity: non-.md agent file skipped"
check "$([ -e "$HOME/.claude/agents" ] || [ -L "$HOME/.claude/agents" ] && echo y || echo n)" n "Claude: Antigravity agents not linked to ~/.claude/agents"
check "$([ -L "$GDIR/skills/wrap" ] && [ "$GDIR/skills/wrap" -ef "$SB_AGENTS/skills/wrap" ] && echo y)" y "Antigravity: wrap skill linked"
check "$([ -L "$GDIR/skills/adr" ] && [ "$GDIR/skills/adr" -ef "$SB_AGENTS/skills/adr" ] && echo y)" y "Antigravity: adr skill linked"
check "$([ -L "$GDIR/skills/review" ] && [ "$GDIR/skills/review" -ef "$SB_AGENTS/skills/review" ] && echo y)" y "Antigravity: review skill linked"
check "$([ -L "$HOME/.claude/skills/wrap" ] && [ "$HOME/.claude/skills/wrap" -ef "$SB_AGENTS/skills/wrap" ] && echo y)" y "Claude: wrap skill linked"
check "$([ -L "$HOME/.claude/skills/review" ] && [ "$HOME/.claude/skills/review" -ef "$SB_AGENTS/skills/review" ] && echo y)" y "Claude: review skill linked"
check "$(python3 -c 'import json,os; h=json.load(open(os.environ["HOME"]+"/.gemini/config/hooks.json")); m=json.load(open(os.environ["HOME"]+"/.gemini/config/mcp_config.json")); print("ok" if "second-brain-auto" in h and m["mcpServers"]["second-brain"]["args"][-1]==os.environ["HOME"]+"/Developer/second-brain" else "bad")')" ok "Antigravity: hooks & dynamic MCP created"

# Preserves pre-existing hooks/MCP servers and backs up conflicting files.
new_env; seed_sb_agents
GDIR="$HOME/.gemini/config"
must mkdir -p "$GDIR/rules" "$GDIR/agents" "$HOME/.claude"
printf 'old rule' > "$GDIR/rules/second-brain.md"
printf 'old agent' > "$GDIR/agents/verifier.md"
printf 'old claude' > "$HOME/.claude/CLAUDE.md"
printf '{"other-hook":{"Stop":[{"type":"command","command":"true"}]}}\n' > "$GDIR/hooks.json"
printf '{"mcpServers":{"other":{"command":"echo"}}}\n' > "$GDIR/mcp_config.json"
apply_antigravity_config
check "$BACKUPS" 3 "Antigravity/Claude: conflicting files backed up"
check "$(cat "$BACKUP/.gemini/config/rules/second-brain.md")" "old rule" "Antigravity: backed-up rule preserved"
check "$(cat "$BACKUP/.gemini/config/agents/verifier.md")" "old agent" "Antigravity: backed-up agent preserved"
check "$(cat "$BACKUP/.claude/CLAUDE.md")" "old claude" "Claude: backed-up CLAUDE.md preserved"
check "$([ -L "$GDIR/rules/second-brain.md" ] && [ "$GDIR/rules/second-brain.md" -ef "$SB_AGENTS/rules/second-brain.md" ] && echo y)" y "Antigravity: rule replaced with link after backup"
check "$([ -L "$GDIR/agents/verifier.md" ] && [ "$GDIR/agents/verifier.md" -ef "$SB_AGENTS/agents/verifier.md" ] && echo y)" y "Antigravity: agent replaced with link after backup"
check "$([ -L "$HOME/.claude/CLAUDE.md" ] && [ "$HOME/.claude/CLAUDE.md" -ef "$SB_AGENTS/CLAUDE.md" ] && echo y)" y "Claude: CLAUDE.md replaced with link after backup"
check "$(python3 -c 'import json,os; h=json.load(open(os.environ["HOME"]+"/.gemini/config/hooks.json")); m=json.load(open(os.environ["HOME"]+"/.gemini/config/mcp_config.json")); print("ok" if "other-hook" in h and "second-brain-auto" in h and "other" in m["mcpServers"] and "second-brain" in m["mcpServers"] else "bad")')" ok "Antigravity: existing hooks & MCP preserved"

# Malformed JSON is never clobbered.
new_env; seed_sb_agents
GDIR="$HOME/.gemini/config"
must mkdir -p "$GDIR"
printf '{broken' > "$GDIR/mcp_config.json"
apply_antigravity_config
check "$(cat "$GDIR/mcp_config.json")" "{broken" "Antigravity: malformed JSON preserved"
check "$(printf '%s' "$OUT" | grep -c "^warn:could not update Antigravity hooks/MCP")" 1 "Antigravity: malformed JSON warns"

# ---- Obsidian vault auto-registration ----
OBS_CFG="$HOME/Library/Application Support/obsidian/obsidian.json"
new_env
apply_obsidian_vault_config
check "$([ -e "$OBS_CFG" ] && echo y || echo n)" n "Obsidian absent & vault absent: nothing created"

new_env; app Obsidian; must mkdir -p "$HOME/Developer/second-brain"
apply_obsidian_vault_config
OBS_CFG="$HOME/Library/Application Support/obsidian/obsidian.json"
check "$(python3 -c 'import json,os; d=json.load(open(os.environ["HOME"]+"/Library/Application Support/obsidian/obsidian.json")); vs=list(d["vaults"].values()); print("ok" if len(vs)==1 and vs[0]["path"]==os.path.realpath(os.environ["HOME"]+"/Developer/second-brain") and vs[0]["open"] is True else "bad")')" ok "Obsidian: fresh vault registered as open"

# Preserves pre-existing vaults and open status; idempotent repeat.
printf '{"vaults":{"existing":{"path":"%s/Developer/other","ts":1,"open":true}}}\n' "$HOME" > "$OBS_CFG"
apply_obsidian_vault_config
check "$(python3 -c 'import json; d=json.load(open("'"$OBS_CFG"'")); vs=d["vaults"]; print("ok" if len(vs)==2 and vs["existing"]["open"] is True and sum(1 for v in vs.values() if v.get("open"))==1 else "bad")')" ok "Obsidian: preserves existing open vault"
BEFORE_OBS="$(cat "$OBS_CFG")"
apply_obsidian_vault_config
check "$(cat "$OBS_CFG")" "$BEFORE_OBS" "Obsidian: repeat run is idempotent"

# Malformed obsidian.json is preserved with warning.
printf '{broken' > "$OBS_CFG"
apply_obsidian_vault_config
check "$(cat "$OBS_CFG")" "{broken" "Obsidian: malformed obsidian.json preserved"
check "$(printf '%s' "$OUT" | grep -c "^warn:could not update .*obsidian.json")" 1 "Obsidian: malformed obsidian.json warns"

# ---- Antigravity CLI statusLine ----
AGY_CFG="$HOME/.gemini/antigravity-cli/settings.json"
new_env
apply_agy_statusline_config
check "$(python3 -c 'import json; d=json.load(open("'"$AGY_CFG"'")); print("ok" if d.get("statusLine",{}).get("command")=="~/.local/bin/agy-statusline" and d.get("statusLine",{}).get("enabled") is True else "bad")')" ok "agy statusLine: created"

# Preserves pre-existing keys and is idempotent.
printf '{"model":"gemini-4-neon","theme":"nord"}\n' > "$AGY_CFG"
apply_agy_statusline_config
check "$(python3 -c 'import json; d=json.load(open("'"$AGY_CFG"'")); print("ok" if d.get("model")=="gemini-4-neon" and d.get("theme")=="nord" and d.get("statusLine",{}).get("command")=="~/.local/bin/agy-statusline" else "bad")')" ok "agy statusLine: preserves existing keys"

# Malformed antigravity-cli settings.json is preserved with warning.
printf '{broken' > "$AGY_CFG"
apply_agy_statusline_config
check "$(cat "$AGY_CFG")" "{broken" "agy statusLine: malformed JSON preserved"
check "$(printf '%s' "$OUT" | grep -c "^warn:could not update .*settings.json")" 1 "agy statusLine: malformed JSON warns"

# ---- Login items (Thor, BetterCmdTab, Rectangle, Hyperkey) ----
new_env
apply_login_items
check "$([ -e "$STUB_LOGIN_ITEMS" ] && echo y || echo n)" n "login items: uninstalled apps skipped"

app Thor; app BetterCmdTab; app Rectangle; app Hyperkey
apply_login_items
check "$(wc -l < "$STUB_LOGIN_ITEMS" | tr -d ' ')" 4 "login items: adds all 4 installed apps"
check "$(grep -cF "Thor|$SYSTEM_APPS_DIR/Thor.app" "$STUB_LOGIN_ITEMS")" 1 "login items: Thor path recorded"
check "$(grep -cF "BetterCmdTab|$SYSTEM_APPS_DIR/BetterCmdTab.app" "$STUB_LOGIN_ITEMS")" 1 "login items: BetterCmdTab path recorded"
check "$(grep -cF "Rectangle|$SYSTEM_APPS_DIR/Rectangle.app" "$STUB_LOGIN_ITEMS")" 1 "login items: Rectangle path recorded"
check "$(grep -cF "Hyperkey|$SYSTEM_APPS_DIR/Hyperkey.app" "$STUB_LOGIN_ITEMS")" 1 "login items: Hyperkey path recorded"

OUT=
apply_login_items
check "$(wc -l < "$STUB_LOGIN_ITEMS" | tr -d ' ')" 4 "login items: repeat run is idempotent"
check "$(printf '%s' "$OUT" | grep -c "^ok:.*starts at login$")" 4 "login items: repeat reports starts at login"

OUT=
STUB_FAIL_OSA=1 apply_login_items
check "$(printf '%s' "$OUT" | grep -c "^warn:could not add .* to Login Items")" 4 "login items: osascript failure warns"

# ---- Blender MCP config & addon ----
MCP_CFG="$HOME/.gemini/config/mcp_config.json"
new_env
apply_blender_mcp_config
apply_blender_mcp_addon
check "$([ -e "$MCP_CFG" ] && echo y || echo n)" n "Blender MCP: absent Blender.app is a no-op"
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 0 "Blender MCP: absent Blender.app does not warn"

new_env; app Blender
MCP_CFG="$HOME/.gemini/config/mcp_config.json"
UVX_STUB="$ROOT/uvx-stub"
cat > "$UVX_STUB" <<'EOF'
#!/usr/bin/env bash
if [ "${1-}" = "mcp-for-blender" ] && [ "${2-}" = "install-addon" ] && [ "${3-}" = "--addons-dir" ]; then
  mkdir -p "$4"
  printf '# stub blender_mcp\n' > "$4/blender_mcp.py"
  exit 0
fi
exit 1
EOF
chmod +x "$UVX_STUB"
export UVX_STUB
UVX_BIN="$UVX_STUB" apply_blender_mcp_config
check "$(python3 -c 'import json,os; d=json.load(open(os.environ["HOME"]+"/.gemini/config/mcp_config.json")); b=d["mcpServers"]["blender"]; print("ok" if b["command"]==os.environ["UVX_STUB"] and b["args"]==["mcp-for-blender"] and "/opt/homebrew/bin" in b["env"]["PATH"] else "bad")')" ok "Blender MCP: creates mcp_config.json with blender server"

# Preserves pre-existing mcpServers, upgrades legacy blender-mcp entry, and is idempotent.
printf '{"mcpServers":{"second-brain":{"command":"npx","args":["-y","@modelcontextprotocol/server-filesystem","/tmp"]},"blender":{"command":"uvx","args":["blender-mcp"]}}}\n' > "$MCP_CFG"
UVX_BIN="$UVX_STUB" apply_blender_mcp_config
check "$(python3 -c 'import json,os; d=json.load(open(os.environ["HOME"]+"/.gemini/config/mcp_config.json")); print("ok" if "second-brain" in d["mcpServers"] and d["mcpServers"]["blender"]["args"]==["mcp-for-blender"] else "bad")')" ok "Blender MCP: preserves existing mcpServers and upgrades legacy entry"
BEFORE_MCP="$(cat "$MCP_CFG")"
UVX_BIN="$UVX_STUB" apply_blender_mcp_config
check "$(cat "$MCP_CFG")" "$BEFORE_MCP" "Blender MCP: repeat config run is idempotent"

# Malformed mcp_config.json is preserved with warning.
printf '{broken' > "$MCP_CFG"
OUT=
UVX_BIN="$UVX_STUB" apply_blender_mcp_config
check "$(cat "$MCP_CFG")" "{broken" "Blender MCP: malformed JSON preserved"
check "$(printf '%s' "$OUT" | grep -c "^warn:could not update .*mcp_config.json")" 1 "Blender MCP: malformed JSON warns"

# Stubbed Blender binary: fresh install + enable via uvx, then idempotent already-enabled check.
BLENDER_STUB="$ROOT/blender-stub"
BLENDER_STATE="$ROOT/blender-addon-state"
cat > "$BLENDER_STUB" <<'EOF'
#!/usr/bin/env bash
addons_dir="$HOME/Library/Application Support/Blender/5.3/scripts/addons"
case "${*}" in
  *DOTFILES_MCP_STATUS*)
    if [ -f "$BLENDER_STATE" ]; then
      printf 'DOTFILES_MCP_STATUS:enabled\n'
    else
      printf 'DOTFILES_MCP_STATUS:missing\n'
    fi
    printf 'DOTFILES_MCP_ADDONS:%s\n' "$addons_dir"
    printf 'DOTFILES_MCP_VER:5.3\n'
    ;;
  *DOTFILES_MCP_ENABLE*)
    if [ -f "$addons_dir/blender_mcp.py" ]; then
      touch "$BLENDER_STATE"
      printf 'DOTFILES_MCP_ENABLE:ok\n'
    else
      printf 'DOTFILES_MCP_ENABLE:err\n'
    fi
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$BLENDER_STUB"
export BLENDER_STATE UVX_STUB

OUT=
BLENDER_BIN="$BLENDER_STUB" UVX_BIN="$UVX_STUB" apply_blender_mcp_addon
check "$(printf '%s' "$OUT" | grep -c '^ok:Blender MCP addon installed and enabled in Blender$')" 1 "Blender MCP addon: installs and enables when missing"
check "$([ -f "$HOME/Library/Application Support/Blender/5.3/scripts/addons/blender_mcp.py" ] && echo y || echo n)" y "Blender MCP addon: wrote blender_mcp.py"

OUT=
BLENDER_BIN="$BLENDER_STUB" UVX_BIN="/nonexistent/uvx" BLENDER_ADDON_URL="file:///nonexistent" apply_blender_mcp_addon
check "$(printf '%s' "$OUT" | grep -c '^ok:Blender MCP addon enabled in Blender$')" 1 "Blender MCP addon: idempotent when already enabled (no network)"

# ---- Portable plistlib fallback (when plutil is unavailable) ----
new_env; app Rectangle; PLUTIL_BIN=/nonexistent apply_rectangle_config
check "$(cmp -s "$STUB_DB/com.knollsoft.Rectangle" "$REPO/rectangle/com.knollsoft.Rectangle.plist" && echo same)" same "plistlib fallback: valid Rectangle plist imported"
new_env; app Rectangle; rm "$CONFIG/rectangle"; must mkdir -p "$CONFIG/rectangle"; printf '<bad' > "$CONFIG/rectangle/com.knollsoft.Rectangle.plist"
PLUTIL_BIN=/nonexistent apply_rectangle_config
check "$(printf '%s' "$OUT" | grep -c "^warn:")" 1 "plistlib fallback: invalid plist warns"
check "$([ -e "$STUB_DB/com.knollsoft.Rectangle" ] && echo y || echo n)" n "plistlib fallback: invalid plist not imported"
new_env; app Thor
PLUTIL_BIN=/nonexistent apply_thor_config
check "$(cat "$STUB_DB/me.alvinzhu.Thor")" "enableMenuBarIcon=false" "plistlib fallback: reads Thor enableMenuBarIcon bool"

# ---- Data Agent Kit (DAK) config, MCP sync & gcloud defaults ----
DAK_CFG="$HOME/.config/data-agent-kit/config.json"
new_env
OUT=
GCLOUD_BIN=/nonexistent NODE_BIN=/nonexistent apply_dak_config
check "$(python3 -c 'import json; d=json.load(open("'"$DAK_CFG"'")); print("ok" if d.get("projectId")=="gen-lang-client-0078664717" and d.get("region")=="europe-west1" and len(d.get("services",[]))==11 else "bad")')" ok "DAK: seeds default config.json with 11 services"
check "$(printf '%s' "$OUT" | grep -c '^warn:')" 0 "DAK: absent plugin and gcloud produces zero warnings"

# DAK_PROJECT_ID / DAK_REGION overrides on fresh seed.
new_env
OUT=
DAK_PROJECT_ID="custom-proj-123" DAK_REGION="us-central1" GCLOUD_BIN=/nonexistent NODE_BIN=/nonexistent apply_dak_config
check "$(python3 -c 'import json; d=json.load(open("'"$DAK_CFG"'")); print("ok" if d.get("projectId")=="custom-proj-123" and d.get("region")=="us-central1" else "bad")')" ok "DAK: honors DAK_PROJECT_ID and DAK_REGION overrides"

# Existing config.json is preserved byte-for-byte and sync runs with ANTIGRAVITY_AGENT=1.
printf '{"projectId":"keep-proj","region":"europe-west4","services":["BigQuery"]}\n' > "$DAK_CFG"
BEFORE_DAK="$(cat "$DAK_CFG")"
DAK_SCRIPT_STUB="$ROOT/dak-setup-stub.js"
: > "$DAK_SCRIPT_STUB"
NODE_STUB="$ROOT/node-stub"
NODE_LOG="$ROOT/node-calls"
cat > "$NODE_STUB" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "${ANTIGRAVITY_AGENT-}" "$1" "$2" >> "$NODE_LOG"
EOF
chmod +x "$NODE_STUB"
export NODE_LOG
: > "$NODE_LOG"
OUT=
GCLOUD_BIN=/nonexistent NODE_BIN="$NODE_STUB" DAK_SETUP_SCRIPT="$DAK_SCRIPT_STUB" apply_dak_config
check "$(cat "$DAK_CFG")" "$BEFORE_DAK" "DAK: existing config.json preserved byte-for-byte"
check "$(cat "$NODE_LOG")" "1|$DAK_SCRIPT_STUB|sync" "DAK: invokes dak-setup.js sync with ANTIGRAVITY_AGENT=1"

# Malformed config.json is preserved, warns, and skips node sync.
printf '{broken' > "$DAK_CFG"
: > "$NODE_LOG"
OUT=
GCLOUD_BIN=/nonexistent NODE_BIN="$NODE_STUB" DAK_SETUP_SCRIPT="$DAK_SCRIPT_STUB" apply_dak_config
check "$(cat "$DAK_CFG")" "{broken" "DAK: malformed config.json preserved"
check "$(printf '%s' "$OUT" | grep -c '^warn:could not read .*data-agent-kit/config.json')" 1 "DAK: malformed config.json warns"
check "$(wc -c < "$NODE_LOG" | tr -d ' ')" 0 "DAK: malformed config.json skips node sync"

# Stubbed gcloud: sets project and compute/region when unset, keeps pre-existing values.
GCLOUD_STUB="$ROOT/gcloud-stub"
GCLOUD_PROJ_FILE="$ROOT/gcloud-project"
GCLOUD_REG_FILE="$ROOT/gcloud-region"
cat > "$GCLOUD_STUB" <<'EOF'
#!/usr/bin/env bash
case "${1-}|${2-}|${3-}" in
  "config|get-value|project")
    [ -f "$GCLOUD_PROJ_FILE" ] && cat "$GCLOUD_PROJ_FILE" || printf '(unset)\n' ;;
  "config|get-value|compute/region")
    [ -f "$GCLOUD_REG_FILE" ] && cat "$GCLOUD_REG_FILE" || true ;;
  "config|set|project")
    printf '%s\n' "$4" > "$GCLOUD_PROJ_FILE" ;;
  "config|set|compute/region")
    printf '%s\n' "$4" > "$GCLOUD_REG_FILE" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$GCLOUD_STUB"
export GCLOUD_PROJ_FILE GCLOUD_REG_FILE

new_env
rm -f "$GCLOUD_PROJ_FILE" "$GCLOUD_REG_FILE"
OUT=
GCLOUD_BIN="$GCLOUD_STUB" NODE_BIN=/nonexistent DAK_SETUP_SCRIPT=/nonexistent apply_dak_config
check "$(cat "$GCLOUD_PROJ_FILE")" "gen-lang-client-0078664717" "DAK: sets unset gcloud project"
check "$(cat "$GCLOUD_REG_FILE")" "europe-west1" "DAK: sets unset gcloud compute/region"

printf 'manual-proj\n' > "$GCLOUD_PROJ_FILE"
printf 'us-east1\n' > "$GCLOUD_REG_FILE"
GCLOUD_BIN="$GCLOUD_STUB" NODE_BIN=/nonexistent DAK_SETUP_SCRIPT=/nonexistent apply_dak_config
check "$(cat "$GCLOUD_PROJ_FILE")" "manual-proj" "DAK: preserves existing gcloud project"
check "$(cat "$GCLOUD_REG_FILE")" "us-east1" "DAK: preserves existing gcloud compute/region"

if [ "$FAILS" -eq 0 ]; then echo "all app-configs tests passed"; else echo "$FAILS failure(s)"; exit 1; fi
