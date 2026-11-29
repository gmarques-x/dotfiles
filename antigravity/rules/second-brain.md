---
trigger: always_on
description: "Consult ~/Developer/second-brain before planning features or debugging, and follow vault conventions."
---

# Second Brain Recall & Capture Rule

Your local, Git-backed Markdown Second Brain lives at `~/Developer/second-brain`.

## Before Planning or Debugging

1. Check `~/Developer/second-brain/01-Projects/<repo-name>/` (where `<repo-name>` matches the active repository folder) for:
   - `overview.md` — architecture, goals, and key commands
   - `decisions.md` and `adr-*.md` — past Architecture Decision Records
   - `artifacts/` — previously approved plans and design specs
2. Search recent session logs in `~/Developer/second-brain/04-Sessions/` and relevant notes in `02-Areas/` or `03-Resources/` using the `second-brain` MCP server (or `rg` / `fd` when available) for prior context, debugging findings, or trade-offs.
3. Briefly note any relevant prior decisions or context you find before proposing a new plan.

## Automatic Capture & Knowledge Maintenance

- Lifecycle hooks automatically register every project folder under `~/Developer/` in `~/Developer/second-brain/01-Projects/` and log completed Antigravity and `agy` conversations into `04-Sessions/YYYY-MM/`.
- Whenever a conversation uncovers durable knowledge—such as architecture changes, debugging root causes, non-obvious environment setup, or reusable patterns—proactively update `01-Projects/<repo>/overview.md`, `02-Areas/`, or `03-Resources/` (and use `/adr` for architectural trade-offs, `/wrap` for curated session wrap-ups).

## Conventions & Safety

- Follow the vault map, naming conventions, and YAML frontmatter schema in `~/Developer/second-brain/AGENTS.md`.
- Suggest `/adr` when a significant architectural trade-off is decided, and `/wrap` at the end of substantial work sessions.
- Never write secrets, API keys, tokens, passwords, or private keys into `~/Developer/second-brain`.
