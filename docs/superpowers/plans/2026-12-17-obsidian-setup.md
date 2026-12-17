# Obsidian Core-Only Setup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Track core-only Obsidian settings in `~/Developer/dotfiles/obsidian` symlinked to `~/.config/obsidian` and bridged to `~/Notes/.obsidian` via `install.sh`, and migrate/scaffold the local `~/Notes` vault for daily life notes and daily projects.

**Architecture:** `~/Developer/dotfiles/obsidian/` holds five minimal JSON config files (`app.json`, `appearance.json`, `core-plugins.json`, `daily-notes.json`, `templates.json`) while `.gitignore` excludes Obsidian's volatile runtime state (`workspace.json`, etc.) without ignoring `obsidian/plugins/`. `install.sh` links `~/.config/obsidian → ~/Developer/dotfiles/obsidian`, bridges `$OBSIDIAN_VAULT/.obsidian → ~/.config/obsidian`, registers `$OBSIDIAN_VAULT` in `$OBSIDIAN_APP_SUPPORT/obsidian.json`, and cleanly reverses only owned links on `--uninstall`. Locally, the existing nested `~/Notes/Notes` vault is flattened to `~/Notes` and seeded with starter folders, templates, and a `Projects.base` table.

**Tech Stack:** Bash 3.2 (`/bin/bash`), Python 3.9+ stdlib (`python3 -B`), JSON, YAML (`.base`), Obsidian Flavored Markdown.

**Spec:** `docs/superpowers/specs/2026-12-17-obsidian-setup-design.md`

## Global Constraints

- Core plugins only, Obsidian default theme (no community plugins, no custom theme, no `bin/themes` integration), `"vimMode": false`.
- Preserve existing `"showRibbon": false` in `obsidian/appearance.json`.
- Bash 3.2 compatibility in `install.sh` and `tests/install.test.sh`; Python 3.9+ stdlib only in inline Python helpers.
- Zero hardcoded `/Users/` paths in tracked repo files (enforced by Test 14 in `tests/install.test.sh`).
- Never mutate real `~`, `/Applications`, or live macOS `defaults` inside fixture tests; never delete user Markdown notes in `install.sh` or `--uninstall`.
- `bash tests/run-all.sh` must exit `0` after the final edit.
- Per `AGENTS.md`, ask before running `git commit` or any non-listed shell command; never run `git push` without an explicit request.

## Review Focus

- Existing real `$OBSIDIAN_VAULT/.obsidian` directory on install: must be moved to `$BACKUP` via `backup()` and replaced with a symlink to `$CONFIG/obsidian`, and a second run must be a clean idempotent no-op.
- Foreign symlink or real directory at `$OBSIDIAN_VAULT/.obsidian` on `--uninstall`: `unlink_obsidian_vault` must remove ONLY symlinks pointing to `$CONFIG/obsidian` or `$DOTFILES/obsidian`, leaving foreign targets, real directories, and `.md` files untouched.
- Existing or malformed `$OBSIDIAN_APP_SUPPORT/obsidian.json`: `register_obsidian_vault` must preserve existing vaults, avoid duplicate entries (including trailing-slash variants of `$OBSIDIAN_VAULT`), create valid JSON when missing/empty, and warn without clobbering malformed JSON.
- `.gitignore` boundary under `obsidian/`: runtime files (`workspace.json`, `workspace-mobile.json`, `graph.json`, `types.json`, `core-plugins-migration.json`, `obsidian-cache`) must be ignored, while tracked JSON configs and future `obsidian/plugins/<id>/manifest.json` must NOT be ignored.
- Running Obsidian during live `~/Notes/Notes` → `~/Notes` migration: Obsidian must be closed before editing `obsidian.json` so it does not overwrite the updated vault path on exit, and any non-`Welcome.md` files under `~/Notes/Notes` must be preserved.

---

### Task 1: Tracked Obsidian core config & `.gitignore` rules

**Files:**
- Create: `obsidian/app.json`
- Create: `obsidian/appearance.json`
- Create: `obsidian/core-plugins.json`
- Create: `obsidian/daily-notes.json`
- Create: `obsidian/templates.json`
- Modify: `.gitignore`
- Test: `tests/install.test.sh`

**Interfaces:**
- Consumes: none.
- Produces: five tracked JSON files under `obsidian/` and runtime ignore rules in `.gitignore`.

- [ ] **Step 1: Add failing Test 16a assertions in `tests/install.test.sh`**

Append before the final `echo "all install tests passed"` line in `tests/install.test.sh`:

```bash
# 16. Obsidian core-only config, .gitignore rules, and sandboxed install/uninstall
for f in app.json appearance.json core-plugins.json daily-notes.json templates.json; do
  [ -f "$REPO/obsidian/$f" ] || fail "missing tracked obsidian/$f"
done
python3 -B - "$REPO/obsidian" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
app = json.loads((root / "app.json").read_text(encoding="utf-8"))
assert app["alwaysUpdateLinks"] is True, app
assert app["newFileLocation"] == "folder" and app["newFileFolderPath"] == "Inbox", app
assert app["attachmentFolderPath"] == "Attachments", app
assert app["readableLineLength"] is True, app
assert app["propertiesInDocument"] == "visible", app
assert app["trashOption"] == "system", app
assert app["vimMode"] is False, app

appearance = json.loads((root / "appearance.json").read_text(encoding="utf-8"))
assert appearance == {"showRibbon": False}, appearance

daily = json.loads((root / "daily-notes.json").read_text(encoding="utf-8"))
assert daily == {
    "folder": "Daily",
    "format": "YYYY-MM-DD",
    "template": "Templates/Daily Note",
    "autorun": True,
}, daily

templates = json.loads((root / "templates.json").read_text(encoding="utf-8"))
assert templates == {
    "folder": "Templates",
    "dateFormat": "YYYY-MM-DD",
    "timeFormat": "HH:mm",
}, templates

core = json.loads((root / "core-plugins.json").read_text(encoding="utf-8"))
for enabled in (
    "file-explorer", "global-search", "switcher", "graph", "backlink", "canvas",
    "outgoing-link", "tag-pane", "properties", "page-preview", "daily-notes",
    "templates", "note-composer", "command-palette", "editor-status", "bookmarks",
    "outline", "word-count", "file-recovery", "bases",
):
    assert core.get(enabled) is True, (enabled, core.get(enabled))
for disabled in (
    "footnotes", "slash-command", "zk-prefixer", "random-note", "slides",
    "audio-recorder", "workspaces", "publish", "sync", "webviewer",
):
    assert core.get(disabled) is False, (disabled, core.get(disabled))
PY
for ignored in obsidian/workspace.json obsidian/workspace-mobile.json obsidian/graph.json \
               obsidian/types.json obsidian/core-plugins-migration.json obsidian/obsidian-cache; do
  GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO" check-ignore -q "$ignored" \
    || fail ".gitignore does not ignore: $ignored"
done
for tracked in obsidian/app.json obsidian/plugins/example/manifest.json; do
  if GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO" check-ignore -q "$tracked"; then
    fail ".gitignore unexpectedly ignores trackable Obsidian file: $tracked"
  fi
done
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/install.test.sh`
Expected: FAIL with `missing tracked obsidian/app.json`.

- [ ] **Step 3: Create the five JSON files under `obsidian/` and add runtime ignores to `.gitignore`**

Create:
- `obsidian/app.json` with the exact keys/values asserted in Step 1 (2-space indent, trailing newline).
- `obsidian/appearance.json` with `{"showRibbon": false}` (2-space indent, trailing newline).
- `obsidian/daily-notes.json` with `folder: "Daily"`, `format: "YYYY-MM-DD"`, `template: "Templates/Daily Note"`, `autorun: true`.
- `obsidian/templates.json` with `folder: "Templates"`, `dateFormat: "YYYY-MM-DD"`, `timeFormat: "HH:mm"`.
- `obsidian/core-plugins.json` matching the exact 20 enabled / 10 disabled core plugin flags asserted in Step 1.

Append to `.gitignore`:
```gitignore
# Obsidian ephemeral runtime state inside ~/.config/obsidian (keep obsidian/plugins/ trackable)
obsidian/workspace.json
obsidian/workspace-mobile.json
obsidian/graph.json
obsidian/types.json
obsidian/core-plugins-migration.json
obsidian/obsidian-cache
```

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/install.test.sh`
Expected: `all install tests passed` with exit `0`.

---

### Task 2: Wire `install.sh` (`~/.config/obsidian`, vault bridge, `obsidian.json`, `--uninstall`) & docs

**Files:**
- Modify: `install.sh:111-128` (`usage` env var docs)
- Modify: `install.sh:169-176` (`OBSIDIAN_VAULT` & `OBSIDIAN_APP_SUPPORT` seams)
- Modify: `install.sh:1200-1210` (add `setup_obsidian_vault` and `register_obsidian_vault` helpers)
- Modify: `install.sh:1275-1285` (add `unlink_obsidian_vault` helper)
- Modify: `install.sh:1525-1545` (`run_uninstall`: add `obsidian` to `for tool in ...` and call `unlink_obsidian_vault`)
- Modify: `install.sh:1905-1930` (step 3: add `obsidian` to `for tool in ...` and call `setup_obsidian_vault`)
- Modify: `tests/install.test.sh`
- Modify: `README.md`
- Modify: `AGENTS.md`

**Interfaces:**
- Consumes: `obsidian/` directory from Task 1; existing `link`, `unlink_owned`, `backup`, `expand_user_path`, `ok`, `warn`, `info`, `pretty` helpers in `install.sh`.
- Produces:
  - Env seams: `OBSIDIAN_VAULT="${OBSIDIAN_VAULT:-$HOME/Notes}"`, `OBSIDIAN_APP_SUPPORT="${OBSIDIAN_APP_SUPPORT:-$HOME/Library/Application Support/obsidian}"`.
  - `register_obsidian_vault [VAULT_PATH] [APP_SUPPORT_DIR]` — atomically registers `VAULT_PATH` (default normalized `$OBSIDIAN_VAULT`) in `$APP_SUPPORT_DIR/obsidian.json`, preserving existing vaults, skipping if already registered (normalized via `os.path.normpath`), creating the file if missing/empty, and warning without overwriting on malformed JSON.
  - `setup_obsidian_vault` — normalizes `$OBSIDIAN_VAULT` via `expand_user_path`, ensures `$vault` exists, calls `link "$CONFIG/obsidian" "$vault/.obsidian"`, and calls `register_obsidian_vault "$vault" "$OBSIDIAN_APP_SUPPORT"`.
  - `unlink_obsidian_vault` — normalizes `$OBSIDIAN_VAULT`, checks `[ -L "$vault/.obsidian" ]`, and removes it ONLY when `readlink` equals `$CONFIG/obsidian` or `$DOTFILES/obsidian`; leaves real directories, foreign symlinks, and all Markdown files untouched.

- [ ] **Step 1: Extend Test 16 in `tests/install.test.sh` with failing sandboxed tests**

Append after the `.gitignore` assertions in Test 16 of `tests/install.test.sh`:

```bash
# Sandboxed setup_obsidian_vault, register_obsidian_vault & unlink_obsidian_vault
OBS_VAULT="$HOME/Notes"
OBS_APP_SUPPORT="$HOME/Library/Application Support/obsidian"
mkdir -p "$HOME/.config" "$OBS_VAULT/.obsidian" "$OBS_APP_SUPPORT"
printf 'user note\n' > "$OBS_VAULT/DailyNote.md"
printf '{"legacy": true}\n' > "$OBS_VAULT/.obsidian/app.json"
printf '{"vaults":{"existing12345678":{"path":"%s/OtherVault","ts":1700000000000}}}\n' "$HOME" \
  > "$OBS_APP_SUPPORT/obsidian.json"

link "$REPO/obsidian" "$HOME/.config/obsidian"
OBSIDIAN_VAULT="$OBS_VAULT/" OBSIDIAN_APP_SUPPORT="$OBS_APP_SUPPORT" setup_obsidian_vault
[ -L "$OBS_VAULT/.obsidian" ] && [ "$(readlink "$OBS_VAULT/.obsidian")" = "$HOME/.config/obsidian" ] \
  || fail "setup_obsidian_vault did not link .obsidian -> ~/.config/obsidian"
[ -f "$BACKUP/Notes/.obsidian/app.json" ] || fail "setup_obsidian_vault did not back up existing .obsidian dir"

# Idempotent second call must not add a duplicate vault entry
OBSIDIAN_VAULT="$OBS_VAULT" OBSIDIAN_APP_SUPPORT="$OBS_APP_SUPPORT" setup_obsidian_vault
python3 -B - "$OBS_APP_SUPPORT/obsidian.json" "$OBS_VAULT" "$HOME/OtherVault" <<'PY'
import json, sys
data = json.loads(open(sys.argv[1], encoding="utf-8").read())
vaults = data.get("vaults", {})
paths = [v.get("path") for v in vaults.values()]
assert sys.argv[3] in paths, f"existing vault dropped: {paths}"
assert paths.count(sys.argv[2]) == 1, f"expected exactly one Notes entry: {paths}"
PY

# Malformed obsidian.json must warn and remain untouched (not clobbered)
OBS_BAD_SUPPORT="$ROOT/obs-bad-support"
mkdir -p "$OBS_BAD_SUPPORT"
printf '{not-valid-json' > "$OBS_BAD_SUPPORT/obsidian.json"
register_obsidian_vault "$OBS_VAULT" "$OBS_BAD_SUPPORT" >/dev/null 2>&1
[ "$(cat "$OBS_BAD_SUPPORT/obsidian.json")" = "{not-valid-json" ] \
  || fail "register_obsidian_vault clobbered malformed obsidian.json"

# Fresh missing obsidian.json is created cleanly
OBS_FRESH_SUPPORT="$ROOT/obs-fresh-support"
register_obsidian_vault "$OBS_VAULT" "$OBS_FRESH_SUPPORT" >/dev/null
python3 -B - "$OBS_FRESH_SUPPORT/obsidian.json" "$OBS_VAULT" <<'PY'
import json, sys
data = json.loads(open(sys.argv[1], encoding="utf-8").read())
paths = [v.get("path") for v in data.get("vaults", {}).values()]
assert paths == [sys.argv[2]], paths
PY

# unlink_obsidian_vault removes owned link, preserves notes, and ignores foreign links & real dirs
OBSIDIAN_VAULT="$OBS_VAULT" unlink_obsidian_vault
[ ! -L "$OBS_VAULT/.obsidian" ] || fail "unlink_obsidian_vault did not remove owned .obsidian link"
[ -f "$OBS_VAULT/DailyNote.md" ] || fail "unlink_obsidian_vault touched user markdown note"

ln -s "/tmp/some-other-obsidian" "$OBS_VAULT/.obsidian"
OBSIDIAN_VAULT="$OBS_VAULT" unlink_obsidian_vault
[ -L "$OBS_VAULT/.obsidian" ] || fail "unlink_obsidian_vault removed a foreign .obsidian symlink"
rm -f "$OBS_VAULT/.obsidian"

mkdir -p "$OBS_VAULT/.obsidian"
printf '{}\n' > "$OBS_VAULT/.obsidian/app.json"
OBSIDIAN_VAULT="$OBS_VAULT" unlink_obsidian_vault
[ -d "$OBS_VAULT/.obsidian" ] && [ -f "$OBS_VAULT/.obsidian/app.json" ] \
  || fail "unlink_obsidian_vault touched a real .obsidian directory"

unlink_owned "$HOME/.config/obsidian"
[ ! -L "$HOME/.config/obsidian" ] || fail "unlink_owned did not remove ~/.config/obsidian"

grep -q 'for tool in .* obsidian' "$REPO/install.sh" || fail "install.sh missing obsidian in XDG tool loop"
grep -q 'setup_obsidian_vault' "$REPO/install.sh" || fail "install.sh missing setup_obsidian_vault call"
grep -q 'unlink_obsidian_vault' "$REPO/install.sh" || fail "install.sh missing unlink_obsidian_vault call"
DOTFILES_LIB_ONLY=0 "$REPO/install.sh" --help | grep -q "OBSIDIAN_VAULT" \
  || fail "install.sh --help missing OBSIDIAN_VAULT"
pass "Obsidian core config, .gitignore rules, vault symlink bridge, obsidian.json merge & uninstall work"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/install.test.sh`
Expected: FAIL with `setup_obsidian_vault: command not found`.

- [ ] **Step 3: Implement Obsidian wiring in `install.sh` and update `README.md` & `AGENTS.md`**

In `install.sh`:
1. Add `OBSIDIAN_VAULT=path` documentation in `usage()` (default: `~/Notes`).
2. Add seams next to `APPS_INSTALL_DIR`:
   - `OBSIDIAN_VAULT="${OBSIDIAN_VAULT:-$HOME/Notes}"`
   - `OBSIDIAN_APP_SUPPORT="${OBSIDIAN_APP_SUPPORT:-$HOME/Library/Application Support/obsidian}"`
3. Implement `register_obsidian_vault` (Python 3.9+ stdlib atomic temp+`os.replace`, `secrets.token_hex(8)` vault ID when adding, `os.path.normpath` deduplication, preserving existing vaults, warning without modifying on invalid JSON).
4. Implement `setup_obsidian_vault` (`expand_user_path`, `mkdir -p "$vault"`, `link "$CONFIG/obsidian" "$vault/.obsidian"`, `register_obsidian_vault "$vault" "$OBSIDIAN_APP_SUPPORT"`).
5. Implement `unlink_obsidian_vault` (`expand_user_path`, unlink `$vault/.obsidian` only if `[ -L "$dest" ]` and `readlink` is `$CONFIG/obsidian` or `$DOTFILES/obsidian`).
6. Add `obsidian` to both `for tool in ...` loops (Step 3 and `run_uninstall`), call `setup_obsidian_vault` in Step 3 right after linking `$CONFIG/$tool`, and call `unlink_obsidian_vault` in `run_uninstall` before `unlink_owned "$CONFIG/$tool"`.

Update subsystem lists in `README.md` and `AGENTS.md` to include `obsidian/`.

- [ ] **Step 4: Run full CI test suite to verify everything passes**

Run: `bash tests/run-all.sh`
Expected: `All dotfiles checks and tests passed.` with exit `0`.

---

### Task 3: Live local vault migration (`~/Notes/Notes` → `~/Notes`) & starter vault scaffold

**Files (local machine, outside `~/Developer/dotfiles`):**
- Modify: `~/Library/Application Support/obsidian/obsidian.json`
- Link: `~/.config/obsidian` → `~/Developer/dotfiles/obsidian`
- Link: `~/Notes/.obsidian` → `~/.config/obsidian`
- Remove: nested `~/Notes/Notes/` (only after verifying it holds nothing beyond default `Welcome.md` and `.obsidian/`)
- Create: `~/Notes/Daily/` (directory)
- Create: `~/Notes/Projects/` (directory)
- Create: `~/Notes/Inbox/` (directory)
- Create: `~/Notes/Attachments/` (directory)
- Create: `~/Notes/Templates/Daily Note.md`
- Create: `~/Notes/Templates/Project.md`
- Create: `~/Notes/Projects.base`

**Interfaces:**
- Consumes: `obsidian/*.json` from Task 1 and `setup_obsidian_vault` semantics from Task 2; Obsidian template placeholders (`{{date}}`) and Bases `.base` schema (`note.` prefix in `properties:`, uppercase `ASC`/`DESC` sort).
- Produces: live configured `~/Notes` vault ready to open in Obsidian.

- [ ] **Step 1: Verify Obsidian is closed and inspect `~/Notes/Notes` before migrating**

Confirm with the user (or quit Obsidian gracefully if running) so Obsidian does not overwrite `obsidian.json` on exit, and verify `~/Notes/Notes` contains only `Welcome.md` and `.obsidian/` (preserving any extra files if found).

- [ ] **Step 2: Wire live symlinks, flatten `~/Notes/Notes` → `~/Notes`, and update `obsidian.json`**

1. Link `~/.config/obsidian` → `~/Developer/dotfiles/obsidian`.
2. Link `~/Notes/.obsidian` → `~/.config/obsidian`.
3. Update `~/Library/Application Support/obsidian/obsidian.json` so the vault entry points to `~/Notes` (expanded path) with `"open": true` and no duplicate `~/Notes/Notes` entry.
4. Remove the empty nested `~/Notes/Notes` directory (containing only default `Welcome.md` and the unconfigured `.obsidian/`).

- [ ] **Step 3: Scaffold minimal folders, templates, and `Projects.base` in `~/Notes`**

Create empty directories `Daily/`, `Projects/`, `Inbox/`, `Attachments/`, `Templates/` inside `~/Notes`.

Create `~/Notes/Templates/Daily Note.md`:
```markdown
---
date: {{date}}
tags:
  - daily
---

# {{date}}

## Focus
- [ ]

## Projects
-

## Log
-

## Notes
-
```

Create `~/Notes/Templates/Project.md`:
```markdown
---
status: active
created: {{date}}
updated: {{date}}
tags:
  - project
---

# {{title}}

## Goal


## Next Steps
- [ ]

## Log
- [[{{date}}]] — Started
```

Create `~/Notes/Projects.base`:
```yaml
filters:
  and:
    - file.inFolder("Projects")
    - 'file.ext == "md"'

properties:
  note.status:
    displayName: "Status"
  note.updated:
    displayName: "Updated"
  note.created:
    displayName: "Created"

views:
  - type: table
    name: "Active Projects"
    filters:
      and:
        - 'status != "done"'
        - 'status != "archived"'
    sort:
      - property: updated
        direction: DESC
      - property: file.name
        direction: ASC
    order:
      - file.name
      - status
      - updated
      - created

  - type: table
    name: "All Projects"
    sort:
      - property: status
        direction: ASC
      - property: updated
        direction: DESC
    order:
      - file.name
      - status
      - updated
      - created
```

- [ ] **Step 4: Final verification**

1. Verify symlink chain: `readlink ~/.config/obsidian` → `~/Developer/dotfiles/obsidian` and `readlink ~/Notes/.obsidian` → `~/.config/obsidian`.
2. Verify `obsidian.json` parses cleanly and points to `~/Notes`.
3. Verify `Projects.base` parses cleanly as valid YAML (no syntax errors).
4. Run `bash tests/run-all.sh` and confirm exit `0`.
5. Confirm `git status` in `~/Developer/dotfiles` shows only expected tracked changes (no `workspace.json` or ephemeral Obsidian files).
