#!/usr/bin/env bash
# Fixture tests for bin/second-brain-backup using a temporary HOME, fake vault repo,
# and fake OneDrive directory. Never touches real user folders.
# Run: bash tests/second-brain-backup.test.sh
set -u

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO/bin/second-brain-backup"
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

export HOME="$ROOT/home"
export XDG_STATE_HOME="$ROOT/state"
export SECOND_BRAIN_DIR="$ROOT/vault-src"
export ONEDRIVE_ROOT="$ROOT/onedrive"
mkdir -p "$HOME" "$XDG_STATE_HOME"

# 1. No-op when vault or OneDrive is missing
bash "$SCRIPT"
check "$?" 0 "missing vault & OneDrive: exits 0 cleanly"
check "$([ -e "$ONEDRIVE_ROOT/second-brain" ] && echo y || echo n)" n "missing vault & OneDrive: creates nothing"

# 2. Create fake vault Git repo + OneDrive folder
mkdir -p "$SECOND_BRAIN_DIR/00-Inbox" "$SECOND_BRAIN_DIR/.obsidian/snippets" "$ONEDRIVE_ROOT"
printf '# Inbox\n' > "$SECOND_BRAIN_DIR/00-Inbox/note.md"
printf '# Temporary\n' > "$SECOND_BRAIN_DIR/00-Inbox/temp.md"
printf '{"showRibbon":false}\n' > "$SECOND_BRAIN_DIR/.obsidian/app.json"
printf '{"left":{}}\n' > "$SECOND_BRAIN_DIR/.obsidian/workspace.json"
printf '/* generated */\n' > "$SECOND_BRAIN_DIR/.obsidian/snippets/dotfiles-theme.css"
printf 'junk' > "$SECOND_BRAIN_DIR/.DS_Store"

git -C "$SECOND_BRAIN_DIR" init -b main >/dev/null 2>&1
git -C "$SECOND_BRAIN_DIR" config user.name "Test User"
git -C "$SECOND_BRAIN_DIR" config user.email "test@example.com"
git -C "$SECOND_BRAIN_DIR" config commit.gpgsign false
git -C "$SECOND_BRAIN_DIR" add -A >/dev/null 2>&1
git -C "$SECOND_BRAIN_DIR" commit -m "Initial test vault" >/dev/null 2>&1

bash "$SCRIPT"
check "$?" 0 "initial backup exits 0"

DEST="$ONEDRIVE_ROOT/second-brain"
check "$(cat "$DEST/vault/00-Inbox/note.md")" "# Inbox" "note mirrored"
check "$([ -f "$DEST/vault/.obsidian/app.json" ] && echo y || echo n)" y "obsidian app.json mirrored"
check "$([ -e "$DEST/vault/.git" ] && echo y || echo n)" n ".git excluded from mirror"
check "$([ -e "$DEST/vault/.DS_Store" ] && echo y || echo n)" n ".DS_Store excluded from mirror"
check "$([ -e "$DEST/vault/.obsidian/workspace.json" ] && echo y || echo n)" n "workspace.json excluded"
check "$([ -e "$DEST/vault/.obsidian/snippets/dotfiles-theme.css" ] && echo y || echo n)" n "generated theme snippet excluded"

# 3. Verify git bundle integrity and full history restore
check "$([ -f "$DEST/second-brain.bundle" ] && echo y || echo n)" y "git bundle created"
git -C "$SECOND_BRAIN_DIR" bundle verify "$DEST/second-brain.bundle" >/dev/null 2>&1
check "$?" 0 "git bundle verifies cleanly"

git clone "$DEST/second-brain.bundle" "$ROOT/restored" >/dev/null 2>&1
check "$?" 0 "git clone from bundle succeeds"
check "$(cat "$ROOT/restored/00-Inbox/note.md")" "# Inbox" "restored clone contains note"

# 4. Deleted file is pruned from mirror; unchanged HEAD skips re-bundling
rm -f "$SECOND_BRAIN_DIR/00-Inbox/temp.md"
HEAD_BEFORE="$(cat "$XDG_STATE_HOME/dotfiles/second-brain-last-head")"
bash "$SCRIPT"
check "$?" 0 "second backup exits 0"
check "$([ -e "$DEST/vault/00-Inbox/temp.md" ] && echo y || echo n)" n "deleted note pruned from mirror"
check "$(cat "$XDG_STATE_HOME/dotfiles/second-brain-last-head")" "$HEAD_BEFORE" "HEAD marker preserved"

# 5. New commit updates bundle
printf '# Second Note\n' > "$SECOND_BRAIN_DIR/00-Inbox/second.md"
git -C "$SECOND_BRAIN_DIR" add 00-Inbox/second.md >/dev/null 2>&1
git -C "$SECOND_BRAIN_DIR" commit -m "Add second note" >/dev/null 2>&1
NEW_HEAD="$(git -C "$SECOND_BRAIN_DIR" rev-parse HEAD)"
bash "$SCRIPT"
check "$(cat "$XDG_STATE_HOME/dotfiles/second-brain-last-head")" "$NEW_HEAD" "new commit updates bundle HEAD"

git clone "$DEST/second-brain.bundle" "$ROOT/restored2" >/dev/null 2>&1
check "$(cat "$ROOT/restored2/00-Inbox/second.md")" "# Second Note" "updated bundle contains new commit"

# 6. Status command works
STATUS_OUT="$(bash "$SCRIPT" --status)"
check "$?" 0 "--status exits 0"
check "$(printf '%s\n' "$STATUS_OUT" | grep -c '^Last backup:')" 1 "--status prints Last backup"

# 7. Auto-restore from bundle + overlay of newer uncommitted mirror file
printf '# Uncommitted newer mirror note\n' > "$DEST/vault/00-Inbox/uncommitted.md"
touch -t 203001010000 "$DEST/vault/00-Inbox/uncommitted.md"
RESTORE_HOME="$ROOT/restore-home"
mkdir -p "$RESTORE_HOME"
HOME="$RESTORE_HOME" SECOND_BRAIN_DIR="$RESTORE_HOME/Developer/second-brain" bash "$SCRIPT" --restore >/dev/null
check "$?" 0 "--restore from bundle exits 0"
check "$(cat "$RESTORE_HOME/Developer/second-brain/00-Inbox/second.md")" "# Second Note" "--restore clones committed bundle"
check "$(cat "$RESTORE_HOME/Developer/second-brain/00-Inbox/uncommitted.md")" "# Uncommitted newer mirror note" "--restore overlays newer mirror files"
check "$(git -C "$RESTORE_HOME/Developer/second-brain" remote)" "" "--restore strips bundle origin remote"

# Existing non-empty vault is never overwritten by --restore
printf 'KEEP ME\n' > "$RESTORE_HOME/Developer/second-brain/00-Inbox/second.md"
HOME="$RESTORE_HOME" SECOND_BRAIN_DIR="$RESTORE_HOME/Developer/second-brain" bash "$SCRIPT" --restore >/dev/null
check "$(cat "$RESTORE_HOME/Developer/second-brain/00-Inbox/second.md")" "KEEP ME" "--restore preserves existing vault"

# Mirror-only fallback when bundle is absent
rm -f "$DEST/second-brain.bundle"
MIRROR_VAULT="$ROOT/mirror-restore/Developer/second-brain"
HOME="$ROOT/mirror-restore" SECOND_BRAIN_DIR="$MIRROR_VAULT" bash "$SCRIPT" --restore >/dev/null
check "$?" 0 "--restore mirror-only exits 0"
check "$(cat "$MIRROR_VAULT/00-Inbox/note.md")" "# Inbox" "--restore copies files from mirror"
check "$([ -d "$MIRROR_VAULT/.git" ] && echo y || echo n)" y "--restore mirror-only initializes git repo"

if [ "$FAILS" -eq 0 ]; then
  echo "all second-brain-backup tests passed"
else
  echo "$FAILS failure(s)"
  exit 1
fi
