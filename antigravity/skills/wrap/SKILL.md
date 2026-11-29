---
name: wrap
description: >-
  Summarizes the current work session into ~/Developer/second-brain/04-Sessions/YYYY-MM/,
  archives approved artifacts into 01-Projects/<repo>/artifacts/, updates project overview/decisions
  if needed, and logs major choices. Use when the user invokes /wrap or asks to wrap up or archive a session.
---

# Wrap Session into Second Brain

Capture the current session's outcomes, decisions, and approved artifacts into `~/Developer/second-brain`.

## Steps

1. **Identify context**:
   - Determine `<repo-name>` from the current workspace or Git repository root (or `general` if not inside a repo).
   - Get today's date (`YYYY-MM-DD`) and month folder (`YYYY-MM`).
2. **Ensure project folder exists**:
   - Check `~/Developer/second-brain/01-Projects/<repo-name>/`.
   - If missing, create it with `artifacts/`, `overview.md` (seeded from `01-Projects/_template/overview.md`), and `decisions.md` (seeded from `01-Projects/_template/decisions.md`).
3. **Write the session log**:
   - Create `~/Developer/second-brain/04-Sessions/YYYY-MM/YYYY-MM-DD-<repo-name>-<slug>.md` using `03-Resources/templates/session.md` and the YAML frontmatter schema in `~/Developer/second-brain/AGENTS.md` (`type: session`, `status: active`, `project: <repo-name>`).
   - Fill in **Summary**, **Key Changes**, **Decisions Made**, **Open Questions & Next Steps**, and **Linked Artifacts**.
4. **Archive approved artifacts**:
   - Copy any approved plans, architecture notes, or design specs from this session into `~/Developer/second-brain/01-Projects/<repo-name>/artifacts/` using kebab-case filenames (`YYYY-MM-DD-<slug>.md`) and link them from the session log.
5. **Log major choices**:
   - If a significant architectural trade-off was decided and lacks an ADR, create `01-Projects/<repo-name>/adr-NNNN-<slug>.md` (following `/adr` conventions) and add it to `01-Projects/<repo-name>/decisions.md`.
   - Update `01-Projects/<repo-name>/overview.md` (`updated: YYYY-MM-DD`) if core architecture or commands changed.
6. **Verify & report**:
   - Confirm valid YAML frontmatter and that no secrets, tokens, or credentials were written.
   - Report the created/updated file paths and offer to commit the vault changes in `~/Developer/second-brain`.
