# Obsidian Core-Only Setup Design

**Date:** 2026-12-17
**Size:** Small change

## Intent & Why
Set up Obsidian as a lightweight daily note taker for life and daily projects using only built-in core plugins and the default theme. Keep all Obsidian settings (and any future plugins) tracked in `~/Developer/dotfiles/obsidian` and exposed via XDG at `~/.config/obsidian`, while keeping `~/Notes` strictly the Markdown vault.

## Goals, Non-Goals & Anti-Goals
- **Goals:**
  - Track core Obsidian settings in `~/Developer/dotfiles/obsidian/` (`app.json`, `appearance.json`, `core-plugins.json`, `daily-notes.json`, `templates.json`).
  - Wire `install.sh` (and `--uninstall`) to symlink `~/.config/obsidian → ~/Developer/dotfiles/obsidian` and `$OBSIDIAN_VAULT/.obsidian → ~/.config/obsidian` (defaulting `OBSIDIAN_VAULT` to `~/Notes`), plus seed `obsidian.json` on fresh setups when needed.
  - Ignore Obsidian's noisy runtime state files in `.gitignore` while keeping `obsidian/plugins/` trackable for future use.
  - Flatten the existing nested `~/Notes/Notes` vault into `~/Notes` directly and seed a minimal daily + projects vault structure (`Daily/`, `Projects/`, `Inbox/`, `Templates/`, `Attachments/`, `Projects.base`).
  - Add sandboxed fixture tests in `tests/install.test.sh` and pass `bash tests/run-all.sh`.
- **Non-Goals:** Community plugins, CSS snippets, `bin/themes` integration, multi-vault `workspace.json` sharing, Obsidian Sync setup.
- **Anti-Goals:** Never delete or overwrite user Markdown notes during install or `--uninstall`; never leave `git status` dirty from live `workspace.json` writes; never mutate real `~` inside fixture tests.

## Constraints
- Obsidian on macOS does not read `~/.config/obsidian` natively; it reads per-vault settings from `<vault>/.obsidian/` and its vault registry from `~/Library/Application Support/obsidian/obsidian.json`.
- `install.sh` must remain Bash 3.2 compatible (`/bin/bash`) and inline Python helpers Python 3.9+ stdlib only.
- `--uninstall` must only unlink `$OBSIDIAN_VAULT/.obsidian` when it points to `$CONFIG/obsidian` or `$DOTFILES/obsidian`, leaving foreign links/directories and all Markdown files untouched.

## Approaches Considered
1. **Directory symlink `<vault>/.obsidian → ~/.config/obsidian → ~/Developer/dotfiles/obsidian` + `.gitignore` runtime state (Picked):**
   - Live two-way link that survives Obsidian's atomic JSON saves, automatically supports plugins added later under `obsidian/plugins/`, and matches how `lazygit`, `nvim`, and `core` already handle runtime state in `.gitignore`.
   - Trade-off: assumes a single primary vault (two simultaneous vaults would share `workspace.json`) and is not suited to paid Obsidian Sync.
2. **Per-file symlinks inside a real `<vault>/.obsidian/` directory:**
   - Keeps `workspace.json` local to the vault, but Obsidian's atomic saves frequently replace individual file symlinks with regular files, silently detaching them from `dotfiles`.
3. **Copy/seed from `~/.config/obsidian` into `<vault>/.obsidian/`:**
   - Avoids symlinks inside the vault entirely, but is one-way — edits in Obsidian's Settings UI do not flow back into `dotfiles`.

## Decisions Settled
- **Core plugins only, Minimal theme (`obsidian/themes/Minimal/`), Vim mode off.**
- **Dotfiles config (`~/Developer/dotfiles/obsidian/`):**
  - `app.json`: `alwaysUpdateLinks: true`, `newFileLocation: "folder"`, `newFileFolderPath: "Inbox"`, `attachmentFolderPath: "Attachments"`, `readableLineLength: true`, `propertiesInDocument: "visible"`, `trashOption: "system"`, `vimMode: false`, `openBehavior: "daily"` (opens today's daily note on launch).
  - `daily-notes.json`: `folder: "Daily"`, `format: "YYYY-MM-DD"`, `template: "Templates/Daily Note"`.
  - `templates.json`: `folder: "Templates"`, `dateFormat: "YYYY-MM-DD"`, `timeFormat: "HH:mm"`.
  - `core-plugins.json`: core writing/daily/project plugins enabled (`file-explorer`, `global-search`, `switcher`, `graph`, `backlink`, `outgoing-link`, `canvas`, `tag-pane`, `properties`, `page-preview`, `daily-notes`, `templates`, `note-composer`, `command-palette`, `slash-command`, `editor-status`, `bookmarks`, `outline`, `word-count`, `file-recovery`, `bases`); unused ones disabled (`sync`, `publish`, `slides`, `audio-recorder`, `workspaces`, `webviewer`, `zk-prefixer`, `random-note`, `footnotes`).
  - `appearance.json`: preserves `{"showRibbon": false, "cssTheme": "Minimal"}` using tracked `obsidian/themes/Minimal/` (`kepano/obsidian-minimal`).
- **`.gitignore` runtime exclusions:** `obsidian/workspace.json`, `obsidian/workspace-mobile.json`, `obsidian/graph.json`, `obsidian/types.json`, `obsidian/core-plugins-migration.json`, `obsidian/obsidian-cache`.
- **Vault layout (`~/Notes`, flattened from `~/Notes/Notes`):**
  - `Daily/` — daily notes (`YYYY-MM-DD.md`)
  - `Projects/` — project notes (with `status` and `updated` YAML properties)
  - `Inbox/` — default destination for quick new notes
  - `Attachments/` — pasted images and files
  - `Templates/Daily Note.md` & `Templates/Project.md` — concise starter templates using standard Obsidian `{{date}}` placeholders and YAML properties
  - `Projects.base` — native Bases table over `Projects/` grouped/sorted by status

## Left to the Builder
- Exact helper implementation in `install.sh` (`setup_obsidian_vault`, `unlink_obsidian_vault`, `OBSIDIAN_VAULT` / `OBSIDIAN_APP_SUPPORT` test seams) and non-destructive registration in `obsidian.json`.
- Clean migration of the local `~/Notes/Notes` vault to `~/Notes` (stopping Obsidian briefly if open so `obsidian.json` isn't overwritten on quit).
- Updating `README.md` / `AGENTS.md` subsystem lists if appropriate and adding sandboxed fixture tests in `tests/install.test.sh`.
