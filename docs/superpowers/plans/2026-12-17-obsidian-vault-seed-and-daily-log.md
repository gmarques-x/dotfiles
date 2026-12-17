# Obsidian Baseline Vault Seed & Daily Install Log Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Seed the baseline `~/Notes` Obsidian vault structure (folders, starter templates, `Projects.base`, `Projects/dotfiles.md`, `Projects/agent-skills.md`) during `install.sh` and create/update today's daily note (`Daily/YYYY-MM-DD.md`) with a concise installation summary block.

**Architecture:** Track the baseline vault seed in `obsidian-vault/` (sibling of `obsidian/`, keeping `~/.config/obsidian` / `.obsidian/` pure Obsidian config/themes/plugins). `setup_obsidian_vault` calls `seed_obsidian_vault` to ensure folders and copy-if-missing baseline files into `$OBSIDIAN_VAULT`. Right before `finish`, after all stages and manual actions are recorded, `install.sh` calls `update_obsidian_daily_note` (Python 3.9+ stdlib atomic write) to instantiate `Daily/YYYY-MM-DD.md` if missing, link `[[dotfiles]]` under `## Projects`, and insert or update a `%% dotfiles-install:start/end %%` callout block under `## Log`.

**Tech Stack:** Bash 3.2 (`/bin/bash`), Python 3.9+ stdlib (`python3 -B`), YAML (`.base`), Obsidian Flavored Markdown.

**Spec:** `docs/superpowers/specs/2026-12-17-obsidian-vault-seed-and-daily-log-design.md`

## Global Constraints

- Baseline seed lives at `obsidian-vault/`, never inside `obsidian/` (which symlinks to `~/.config/obsidian` and `$OBSIDIAN_VAULT/.obsidian`).
- Copy-if-missing only: never overwrite existing user-edited templates, project notes, `Projects.base`, or daily note content; never delete any `~/Notes` files on `--uninstall`.
- Bash 3.2 compatibility in `install.sh` and `tests/install.test.sh` (including safe empty-array handling under `set -u`); Python 3.9+ stdlib only in inline Python helpers.
- Zero secrets, tokens, private keys, or hardcoded `/Users/` paths in tracked files or generated daily notes.
- `bash tests/run-all.sh` must exit `0` after the final edit.

## Review Focus

- User-edited baseline files on re-run: `seed_obsidian_vault` must preserve customized `Projects.base`, `Templates/*.md`, and `Projects/*.md` untouched while still creating any missing baseline folders/files.
- Custom daily note without `## Projects` or `## Log`: `update_obsidian_daily_note` must not crash or lose user content—append the install block at EOF when `## Log` is absent, and skip inserting `- [[dotfiles]]` when `## Projects` is absent.
- Idempotent same-day re-runs and malformed markers: a second run on the same day must replace the `%% dotfiles-install:start %%` … `%% dotfiles-install:end %%` block in place (exactly one block, user text above/below preserved); an unmatched `start` marker without `end` must not truncate user text (append safely at EOF).
- Final stage status & empty Bash 3.2 arrays: `close_step` must run before `update_obsidian_daily_note` so the last stage (`Shell & Finish`) records its actual status, and empty `MANUAL_TITLES`/`STATUS` arrays must not trigger `unbound variable` under `set -u`.
- No secrets or `/Users/` path leaks: Test 14 scans `obsidian-vault/` for `/Users/`, and `update_obsidian_daily_note` formats local paths with `~` and logs zero secrets/keys/tokens.

---

### Task 1: Track baseline vault seed files in `obsidian-vault/` & `/Users/` leak guard

**Files:**
- Create: `obsidian-vault/Projects.base`
- Create: `obsidian-vault/Templates/Daily Note.md`
- Create: `obsidian-vault/Templates/Project.md`
- Create: `obsidian-vault/Projects/dotfiles.md`
- Create: `obsidian-vault/Projects/agent-skills.md`
- Modify: `tests/install.test.sh:648-652` (include `$REPO/obsidian-vault/` in Test 14)
- Modify: `tests/install.test.sh` (add Test 17a baseline seed checks)

**Interfaces:**
- Consumes: none.
- Produces: tracked baseline vault seed directory `obsidian-vault/` with 5 files matching `~/Notes` structure (`Projects.base`, `Templates/{Daily Note,Project}.md`, `Projects/{dotfiles,agent-skills}.md`).

- [ ] **Step 1: Add Test 14 scan coverage and failing Test 17a assertions in `tests/install.test.sh`**

Update Test 14 (`tests/install.test.sh:649`) to also include `"$REPO/obsidian-vault/"`.
Append Test 17a before `echo "all install tests passed"`:

```bash
# 17. Obsidian baseline vault seed (obsidian-vault/) and daily note install log
for rel in "Projects.base" "Templates/Daily Note.md" "Templates/Project.md" \
           "Projects/dotfiles.md" "Projects/agent-skills.md"; do
  [ -s "$REPO/obsidian-vault/$rel" ] || fail "missing tracked obsidian-vault/$rel"
done
python3 -B - "$REPO/obsidian-vault" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
base = (root / "Projects.base").read_text(encoding="utf-8")
assert 'file.inFolder("Projects")' in base and "note.status:" in base and "direction: DESC" in base, base
for proj in ("dotfiles.md", "agent-skills.md"):
    txt = (root / "Projects" / proj).read_text(encoding="utf-8")
    assert txt.startswith("---\n") and "\nstatus: active\n" in txt, proj
    assert "\ncreated: " in txt and "\nupdated: " in txt, proj
daily_tpl = (root / "Templates" / "Daily Note.md").read_text(encoding="utf-8")
assert "{{date}}" in daily_tpl and "## Projects" in daily_tpl and "## Log" in daily_tpl, daily_tpl
PY
pass "Obsidian baseline vault seed files exist and validate cleanly"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/install.test.sh`
Expected: FAIL with `missing tracked obsidian-vault/Projects.base` (or Test 14 grep error because `obsidian-vault/` does not exist yet).

- [ ] **Step 3: Create the 5 baseline files under `obsidian-vault/`**

Create exact baseline copies matching `~/Notes`:
- `obsidian-vault/Projects.base` (matching `~/Notes/Projects.base`)
- `obsidian-vault/Templates/Daily Note.md` (matching `~/Notes/Templates/Daily Note.md`)
- `obsidian-vault/Templates/Project.md` (matching `~/Notes/Templates/Project.md`)
- `obsidian-vault/Projects/dotfiles.md` (matching `~/Notes/Projects/dotfiles.md`, with Next Steps updated so it doesn't carry already-committed todos and documents `obsidian-vault/` + daily install log)
- `obsidian-vault/Projects/agent-skills.md` (matching `~/Notes/Projects/agent-skills.md`)

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/install.test.sh`
Expected: `all install tests passed` with exit `0`.

---

### Task 2: Implement `seed_obsidian_vault` & `update_obsidian_daily_note` in `install.sh` + docs

**Files:**
- Modify: `install.sh:1280-1292` (add `seed_obsidian_vault`, call it inside `setup_obsidian_vault`, add `update_obsidian_daily_note`)
- Modify: `install.sh:2440-2475` (call `close_step` + gated `update_obsidian_daily_note` right before `finish`)
- Modify: `tests/install.test.sh` (extend Test 17 with sandboxed `seed_obsidian_vault` and `update_obsidian_daily_note` tests)
- Modify: `README.md`
- Modify: `AGENTS.md`

**Interfaces:**
- Consumes: `obsidian-vault/` from Task 1; `expand_user_path`, `pretty`, `close_step`, `should_setup_obsidian_vault`, `STEPS`, `STATUS`, `MANUAL_TITLES`, `MANUAL_STEPS`, `STATE`, `BACKUP`, `APPS_INSTALL_DIR` in `install.sh`.
- Produces:
  - `seed_obsidian_vault [VAULT_PATH]` — creates `Daily`, `Projects`, `Inbox`, `Attachments`, `Templates` inside `$vault` and copies missing files from `$DOTFILES/obsidian-vault/` into `$vault/` without ever overwriting existing files or symlinks.
  - `update_obsidian_daily_note [VAULT_PATH]` — creates `$vault/Daily/$today.md` from template if missing (expanding `{{date}}`/`{{time}}`), links `- [[dotfiles]]` under `## Projects` if present and not already linked, and inserts (under `## Log`) or updates in-place a `%% dotfiles-install:start %%` … `%% dotfiles-install:end %%` callout block via atomic write. Honors test seams `OBSIDIAN_DATE`, `OBSIDIAN_TIME`, `OBSIDIAN_HOST`, `OBSIDIAN_OS`, `OBSIDIAN_COMMIT`.

- [ ] **Step 1: Extend Test 17 in `tests/install.test.sh` with failing sandboxed tests**

Replace the `pass` line of Test 17 with full sandboxed tests covering:
1. Fresh `setup_obsidian_vault` seeds all 5 folders (`Daily`, `Projects`, `Inbox`, `Attachments`, `Templates`) and all 5 baseline files (`Projects.base`, `Templates/{Daily Note,Project}.md`, `Projects/{dotfiles,agent-skills}.md`).
2. User edits to `Projects/dotfiles.md` and `Projects.base` survive a second `seed_obsidian_vault` call untouched, while deleting `Templates/Project.md` and re-running restores only the missing file.
3. Fresh `update_obsidian_daily_note` (with `OBSIDIAN_DATE=2026-12-17`, `OBSIDIAN_TIME=09:30`, `OBSIDIAN_HOST=TestMac`, `OBSIDIAN_OS=15.5`, `OBSIDIAN_COMMIT=abc1234`, populated `STEPS`/`STATUS`, empty and non-empty `MANUAL_TITLES`/`MANUAL_STEPS`, `$STATE/theme`, `$STATE/ssh-source`, `$BACKUP`) creates `Daily/2026-12-17.md` from template, expands `{{date}}`, adds `- [[dotfiles]]` under `## Projects`, and inserts `%% dotfiles-install:start %%` … `%% dotfiles-install:end %%` under `## Log` with host/OS/commit/stages/manual actions and zero unexpanded `{{date}}`.
4. Same-day second run with user text added above and below the markers updates the marker block in place (`OBSIDIAN_TIME=10:45`, still exactly 1 `start` and 1 `end` marker, user notes intact, no duplicate `- [[dotfiles]]`).
5. Custom existing daily note with NO `## Projects` and NO `## Log` headings preserves existing text and appends the marker block cleanly at EOF; a note with an unmatched `%% dotfiles-install:start %%` (no `end`) preserves all text and appends safely without truncating.
6. Empty `MANUAL_TITLES` / `STATUS` arrays under `set -u` succeed without error.
7. `install.sh` grep assertions verify `seed_obsidian_vault` and `update_obsidian_daily_note` are wired into `install.sh`.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/install.test.sh`
Expected: FAIL with `seed_obsidian_vault: command not found` (or missing seeded file).

- [ ] **Step 3: Implement `seed_obsidian_vault` and `update_obsidian_daily_note` in `install.sh`, and update `README.md` & `AGENTS.md`**

In `install.sh`:
1. Implement `seed_obsidian_vault`:
   - `local vault; vault="$(expand_user_path "${1:-${OBSIDIAN_VAULT:-$HOME/Notes}}")"`
   - Ensure `$vault/{Daily,Projects,Inbox,Attachments,Templates}` exist.
   - If `[ -d "$DOTFILES/obsidian-vault" ]`, iterate all regular files under `$DOTFILES/obsidian-vault` (`find` with `LC_ALL=C sort`), copy each to `$vault/$rel` ONLY when `[ ! -e "$dest" ] && [ ! -L "$dest" ]`.
2. Call `seed_obsidian_vault "$vault"` inside `setup_obsidian_vault`.
3. Implement `update_obsidian_daily_note`:
   - Resolve `vault`, `today`, `now_time`, `host`, `os_ver`, `commit`, `theme`, `ssh_summary`, `pkg_count`, `native_apps`, `backup_shown`, serialized stage lines (safe under `set -u`), and serialized manual action titles/steps (safe under `set -u`).
   - Run atomic Python 3.9+ stdlib updater (`tmp = f"{daily_path}.tmp.{os.getpid()}"`, `os.replace`) that:
     - Loads existing `Daily/$today.md` or instantiates from `$vault/Templates/Daily Note.md` (fallback `$DOTFILES/obsidian-vault/Templates/Daily Note.md`, fallback minimal frontmatter + headings) replacing `{{date}}` and `{{time}}`.
     - Ensures `[[dotfiles]]` under `## Projects` (only if `## Projects` heading exists and `[[dotfiles]]` isn't already in that section; replaces a bare `-` placeholder line if present).
     - Builds the `%% dotfiles-install:start %%` … `%% dotfiles-install:end %%` block containing a `> [!info] Dotfiles Install (YYYY-MM-DD HH:MM)` callout.
     - If both `start` and `end` markers exist with `start < end`, replaces that exact span; else if `## Log` exists, inserts into the `## Log` section (replacing a lone empty `-` placeholder if it's the only line in `## Log`); else appends cleanly at EOF.
4. Before `finish` at the end of `install.sh`:
   ```bash
   close_step
   if ! skip configs && should_setup_obsidian_vault; then
     update_obsidian_daily_note
   fi
   ```
5. Update `README.md` and `AGENTS.md` to document `obsidian-vault/` and the daily install log.

- [ ] **Step 4: Run full CI suite to verify it passes**

Run: `bash tests/run-all.sh`
Expected: `All dotfiles checks and tests passed.` with exit `0`.

---

### Task 3: Sync live `~/Notes/Projects/dotfiles.md` & final verification

**Files (local vault outside repo):**
- Modify: `~/Notes/Projects/dotfiles.md` (keep aligned with `obsidian-vault/Projects/dotfiles.md`)

**Interfaces:**
- Consumes: `obsidian-vault/Projects/dotfiles.md` from Task 1.
- Produces: live `~/Notes/Projects/dotfiles.md` matching the committed baseline.

- [ ] **Step 1: Sync `~/Notes/Projects/dotfiles.md` with `obsidian-vault/Projects/dotfiles.md`**

Copy updated baseline text to `~/Notes/Projects/dotfiles.md` (preserving `~/Notes/Daily/2026-12-17.md` and `~/Notes/Projects/agent-skills.md`).

- [ ] **Step 2: Run full CI verification and inspect `git status`**

Run: `bash tests/run-all.sh`
Expected: `All dotfiles checks and tests passed.` with exit `0`.
Verify `git status --short` lists only expected tracked files and zero ephemeral `obsidian/` runtime files.
