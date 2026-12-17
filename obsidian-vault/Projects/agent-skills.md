---
status: active
created: 2026-12-17
updated: 2026-12-17
repo: https://github.com/gmarques-x/agent-skills
local_path: ~/Developer/agent-skills
tags:
  - project
  - ai
  - agent-skills
---

# agent-skills

> [!info] Summary
> Lean, non-destructive, **skills-only** multi-agent skill installer for **Antigravity / Gemini**, **Claude Code**, and **Codex**. Bundles official Google Gemini Demolab skills alongside lightweight workflow and UI QA skills without ever touching global agent rules or settings.

- **Repository:** [gmarques-x/agent-skills](https://github.com/gmarques-x/agent-skills) (`~/Developer/agent-skills`)
- **Related:** [[dotfiles]] (shares `bin/install-tui.py` Zen TUI and registers a health-check seam at `~/.config/dotfiles/doctor.d/agent-skills`)

---

## Included Skills (5)

| Skill | Source | License | Purpose |
| :--- | :--- | :--- | :--- |
| `deep-research` | [google-gemini/demolab](https://github.com/google-gemini/demolab) | Apache-2.0 | Parallel multi-agent research and cited report synthesis |
| `gemini-frontend-design` | [google-gemini/demolab](https://github.com/google-gemini/demolab) | Apache-2.0 | Visual direction, typography, color, imagery, and motion for web UIs |
| `nano-banana-parallax` | [google-gemini/demolab](https://github.com/google-gemini/demolab) | Apache-2.0 | Scroll-driven 4K multi-plane 2.5D parallax storytelling sites + contrast QA |
| `repo-agents-init` | Local | MIT | Scaffolds compact, swarm-ready root `AGENTS.md` files |
| `break-ui` | [emilkowalski/skills](https://github.com/emilkowalski/skills) | MIT | Adversarial UI stress-testing checklist for edge cases and overflow |

Full third-party attribution lives in `THIRD_PARTY_NOTICES.md` and each vendored skill's `LICENSE` / `LICENSE.md` file.

---

## Install Targets & Coexistence Model

```mermaid
flowchart LR
    Repo["~/Developer/agent-skills/skills/name"] --> G["~/.gemini/config/skills/name"]
    Repo --> C["~/.claude/skills/name"]
    Repo --> X["~/.agents/skills/name"]
    Doc["bin/agent-skills-doctor"] --> D["~/.config/dotfiles/doctor.d/agent-skills"]
```

- **Per-skill symlinks only:** Never symlinks the parent `skills/` directory, so sibling toolkits and user-authored skills coexist cleanly.
- **Safe migration & backups:** Legacy whole-directory symlinks at a target `skills/` path (absolute or relative) are converted to real directories while preserving sibling entries. Colliding non-owned files/links are backed up under `~/.local/state/agent-skills/backup/<timestamp>/`.
- **Clean `--uninstall`:** Removes only skill symlinks and the doctor hook owned by `agent-skills`.

---

## Entrypoints & Commands

```sh
# Install / manage skills
./install.sh                                          # Interactive Zen TUI (auto-detects installed agents)
./install.sh --agent all --non-interactive            # Link into Gemini, Claude, and Codex without prompts
./install.sh --agent gemini,claude --plain            # Plain CLI output for specific agents
./install.sh --skills deep-research,repo-agents-init  # Install a specific subset
./install.sh --uninstall                              # Remove only owned symlinks & doctor hook
./install.sh --demo                                   # Preview Zen TUI without system writes

# Upstream sync (Google Gemini demolab)
./bin/sync-demolab --dry-run                          # Preview upstream changes without modifying files
./bin/sync-demolab                                    # Pull latest demolab skills + LICENSE, then inspect git diff

# Health check & tests
bash bin/agent-skills-doctor                          # Read-only check across ~/.gemini, ~/.claude, ~/.codex
bash tests/install.test.sh                            # Full sandboxed test suite (temp $HOME)
bash -n install.sh bin/agent-skills-doctor bin/sync-demolab tests/install.test.sh && python3 -m py_compile bin/install-tui.py
```

---

## Guardrails
> [!warning] Never Rules
> - Never symlink parent `skills/` directories—always create per-skill symlinks.
> - Never touch global agent config files (`GEMINI.md`, `CLAUDE.md`, `AGENTS.md`, `hooks.json`, `settings.json`).
> - Never commit `.env*`, API keys, tokens, private keys, or hardcoded personal paths (absolute home paths, personal vault paths)—this repo is public.
> - Keep every vendored skill's license file and `THIRD_PARTY_NOTICES.md` attribution intact.

---

## Next Steps
- [ ] Periodically run `./bin/sync-demolab --dry-run` to track upstream Google Gemini Demolab skill updates
- [ ] Evaluate any new portable skills worth bundling alongside the current 5

## Log
- [[2026-12-17]] — Documented project in Obsidian and linked with [[dotfiles]].
