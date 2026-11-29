---
name: adr
description: >-
  Creates a numbered Architecture Decision Record (ADR) in ~/Developer/second-brain/01-Projects/<repo>/
  and indexes it in decisions.md. Use when the user invokes /adr or asks to record an architectural
  or technical decision.
---

# Record an Architecture Decision (ADR)

Create a concise, numbered Architecture Decision Record in `~/Developer/second-brain` and update the project's decision index.

## Steps

1. **Identify target project**:
   - Determine `<repo-name>` from the active repository or workspace folder (or use `general` if cross-project).
   - Ensure `~/Developer/second-brain/01-Projects/<repo-name>/` and `decisions.md` exist; if missing, seed them from `01-Projects/_template/`.
2. **Pick the next ADR number**:
   - List existing `adr-*.md` files in `~/Developer/second-brain/01-Projects/<repo-name>/` and increment the highest 4-digit number (starting at `0001`).
   - Choose a short lowercase kebab-case `<slug>` describing the decision.
3. **Write the ADR file**:
   - Create `~/Developer/second-brain/01-Projects/<repo-name>/adr-NNNN-<slug>.md` following `03-Resources/templates/adr.md` and the YAML frontmatter schema in `~/Developer/second-brain/AGENTS.md`:
     - `title: "ADR-NNNN: <Decision Title>"`
     - `type: adr`
     - `status: accepted` (or `draft` if still proposed)
     - `project: <repo-name>`
     - `created: YYYY-MM-DD`, `updated: YYYY-MM-DD`
   - Include **Context**, **Decision**, **Alternatives Considered**, and **Consequences** (positive outcomes + trade-offs/risks).
4. **Update `decisions.md`**:
   - Append a row to the table in `~/Developer/second-brain/01-Projects/<repo-name>/decisions.md` (`| ADR-NNNN | YYYY-MM-DD | <Decision Title> | <status> | [[adr-NNNN-<slug>]] |`), removing the template's `adr-0001-example` row if still present.
   - Update `updated: YYYY-MM-DD` in `decisions.md` frontmatter.
5. **Verify & report**:
   - Confirm no secrets or credentials were written and report the ADR file path and updated index entry.
