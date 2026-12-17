# Obsidian Baseline Vault Seed & Daily Install Log Design

**Date:** 2026-12-17
**Size:** Small change

## Intent & Why
Make a fresh `./install.sh` reproduce the exact current `~/Notes` Obsidian vault baseline (folders, starter templates, `Projects.base`, and the `dotfiles` + `agent-skills` project hub notes) and automatically create or update today's Daily Note (`Daily/YYYY-MM-DD.md`) with a summary of the dotfiles installation run.

## Goals, Non-Goals & Anti-Goals
- **Goals:**
  - Track the baseline vault seed in `~/Developer/dotfiles/obsidian-vault/` (`Projects.base`, `Templates/Daily Note.md`, `Templates/Project.md`, `Projects/dotfiles.md`, `Projects/agent-skills.md`), kept separate from `obsidian/` so `~/.config/obsidian` / `.obsidian/` stays pure Obsidian config/themes/plugins.
  - Extend `setup_obsidian_vault` in `install.sh` to create the baseline vault directories (`Daily/`, `Projects/`, `Inbox/`, `Attachments/`, `Templates/`) and copy-if-missing every file from `obsidian-vault/` into `$OBSIDIAN_VAULT`.
  - Add `update_obsidian_daily_note` in `install.sh`, called at the end of an install run (after Step 9 and manual actions are collected, when `should_setup_obsidian_vault` is true and `! skip configs`), to create `Daily/YYYY-MM-DD.md` from `Templates/Daily Note.md` if missing and insert or update a concise `%% dotfiles-install:start %%` … `%% dotfiles-install:end %%` installation details block (host, macOS version, commit SHA, stage statuses, selected packages/apps, SSH mode, active theme, backup path, and any remaining manual actions).
  - Cover both vault seeding (fresh + non-destructive re-run preserving edited files) and daily note creation/in-place update in sandboxed `tests/install.test.sh` and pass `bash tests/run-all.sh`.
- **Non-Goals:** Scanning `~/Developer/*` for arbitrary repos; syncing or pushing `~/Notes` to git; removing seeded notes or daily notes on `--uninstall`.
- **Anti-Goals:** Never overwrite user-modified templates, project notes, `Projects.base`, or daily note content; never log secrets, SSH private keys, or tokens into daily notes; never pollute `.obsidian/` with non-config seed folders; never mutate real `~` in fixture tests.

## Constraints
- `dotfiles` is a public GitHub repo — every file in `obsidian-vault/` must contain zero secrets, tokens, or hardcoded `/Users/` paths.
- `install.sh` must stay Bash 3.2 compatible (`/bin/bash`) and inline Python helpers Python 3.9+ stdlib only.
- Existing `should_setup_obsidian_vault` gating and `--uninstall` safety (unlink only owned `.obsidian` symlinks; never delete `~/Notes` contents) remain unchanged.

## Approaches Considered
1. **Tracked baseline seed in `obsidian-vault/` + copy-if-missing + marker-bounded daily note update (Picked):**
   - Deterministic fresh-Mac baseline matching `~/Notes` right now, works before `agent-skills` is cloned, keeps `.obsidian/` completely clean of seed files, preserves all user edits, and updates same-day re-runs in place via hidden Obsidian comments (`%% dotfiles-install:start/end %%`).
   - Trade-off: adding future baseline projects requires updating `obsidian-vault/Projects/`.
2. **Tracked seed + dynamic `~/Developer/` scan:**
   - Also creates stub notes for other folders in `~/Developer/`, at the risk of cluttering `Projects/` with throwaway clones.
3. **Dynamic `~/Developer/` scan only:**
   - Only finds `dotfiles` on a fresh Mac before other repos are cloned, missing `agent-skills` and curated project details.

## Decisions Settled
- **Seed directory location:** `obsidian-vault/` (sibling of `obsidian/`, so `~/.config/obsidian` and `<vault>/.obsidian` contain only Obsidian config/themes/plugins).
- **Baseline vault contents seeded copy-if-missing:**
  - Empty directories ensured: `Daily/`, `Projects/`, `Inbox/`, `Attachments/`, `Templates/`
  - Files seeded if missing: `Projects.base`, `Templates/Daily Note.md`, `Templates/Project.md`, `Projects/dotfiles.md`, `Projects/agent-skills.md`
- **Daily note creation & update (`update_obsidian_daily_note`):**
  - Target: `$OBSIDIAN_VAULT/Daily/<YYYY-MM-DD>.md` (with `OBSIDIAN_DATE` and `OBSIDIAN_TIME` test seams).
  - If missing, instantiated from `$OBSIDIAN_VAULT/Templates/Daily Note.md` (falling back to `$DOTFILES/obsidian-vault/Templates/Daily Note.md`), expanding `{{date}}` and `{{time}}`.
  - Ensures `- [[dotfiles]]` is present under `## Projects` (without duplicating if already linked).
  - Inserts (under `## Log`, or appended at EOF if `## Log` was removed by the user) or updates in-place a hidden-comment-delimited block (`%% dotfiles-install:start %%` … `%% dotfiles-install:end %%`) containing a clean Obsidian `> [!info] Dotfiles Install (YYYY-MM-DD HH:MM)` callout with:
    - Host, macOS version, repo commit (`short SHA`)
    - Stage summary (done / warn / skipped per `STEPS[@]`)
    - Selected packages count + native apps (`Core.app`, `VPN.app`), SSH mode/target (`pretty` path), active theme, backup directory (if created)
    - Remaining manual actions (if any) as checklist items
  - Also sync the updated baseline `Projects/dotfiles.md` (with the already-committed item checked off) cleanly between `obsidian-vault/Projects/dotfiles.md` and `~/Notes/Projects/dotfiles.md`.

## Left to the Builder
- Exact Python helper inside `update_obsidian_daily_note` for safe marker-bounded updates and atomic `os.replace` writes.
- Capturing final stage status before `update_obsidian_daily_note` runs right ahead of `finish` in `install.sh`.
- Sandboxed fixture tests in `tests/install.test.sh` (fresh seed, existing-file preservation, fresh daily note creation, existing daily note preservation + idempotent same-day update, manual-action rendering, Test 14 `/Users/` scan covering `obsidian-vault/`).
- Updating `README.md` and `AGENTS.md` subsystem lists with `obsidian-vault/`.
