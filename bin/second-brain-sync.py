#!/usr/bin/env python3
"""Automatic Second Brain project indexer and Antigravity / agy conversation capturer.

Modes:
  second-brain-sync --scan-developer   Ensure every folder in ~/Developer has a project note
  second-brain-sync --hook             Handle Antigravity / agy lifecycle hook JSON on stdin
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple


STACK_MARKERS: Tuple[Tuple[str, str], ...] = (
    ("package.json", "Node.js"),
    ("pyproject.toml", "Python"),
    ("requirements.txt", "Python"),
    ("Cargo.toml", "Rust"),
    ("go.mod", "Go"),
    ("Package.swift", "Swift"),
    ("Brewfile", "Homebrew"),
    ("Makefile", "Make"),
    ("Dockerfile", "Docker"),
    ("wrangler.jsonc", "Cloudflare Workers"),
    ("wrangler.toml", "Cloudflare Workers"),
    ("firebase.json", "Firebase"),
)

PEM_RE = re.compile(
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
    re.MULTILINE,
)
SECRET_PREFIX_RE = re.compile(
    r"\b(?:sk-ant-[A-Za-z0-9_-]{12,}|sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{20,}|"
    r"ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|"
    r"AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{12,})\b"
)
BEARER_RE = re.compile(r"(?i)\b(Bearer\s+)[A-Za-z0-9._~+/=-]{16,}")
ASSIGN_SECRET_RE = re.compile(
    r"(?i)\b((?:api[_-]?key|secret|password|passwd|token|auth[_-]?token)\s*[:=]\s*['\"]?)([^\s'\",;]{6,})"
)


def redact_secrets(text: str) -> str:
    if not text:
        return ""
    out = PEM_RE.sub("[REDACTED_PRIVATE_KEY]", text)
    out = SECRET_PREFIX_RE.sub("[REDACTED_TOKEN]", out)
    out = BEARER_RE.sub(r"\1[REDACTED]", out)
    out = ASSIGN_SECRET_RE.sub(r"\1[REDACTED]", out)
    return out


def slugify(value: str, fallback: str = "note") -> str:
    s = re.sub(r"[^a-zA-Z0-9._-]+", "-", value.strip().lower()).strip("-._")
    return s[:48] or fallback


def write_text_atomic(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.tmp.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp_name, 0o644)
        os.replace(tmp_name, str(path))
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def get_paths() -> Tuple[Path, Path, Path, set[str]]:
    home = Path.home()
    dev_dir = Path(os.environ.get("DEVELOPER_DIR", str(home / "Developer"))).expanduser()
    vault_dir = Path(os.environ.get("SECOND_BRAIN_DIR", str(dev_dir / "second-brain"))).expanduser()
    state_home = Path(os.environ.get("XDG_STATE_HOME", str(home / ".local" / "state"))).expanduser()
    ignore_raw = os.environ.get("SECOND_BRAIN_IGNORE_DIRS", "second-brain")
    ignore = {part.strip() for part in ignore_raw.split(",") if part.strip()}
    return dev_dir, vault_dir, state_home / "dotfiles", ignore


def detect_git_remote(project_dir: Path) -> str:
    if not (project_dir / ".git").exists():
        return ""
    try:
        res = subprocess.run(
            ["git", "-C", str(project_dir), "remote", "get-url", "origin"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=2,
            check=False,
        )
        return res.stdout.strip() if res.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def detect_stack(project_dir: Path) -> List[str]:
    found: List[str] = []
    seen: set[str] = set()
    for fname, label in STACK_MARKERS:
        if (project_dir / fname).exists() and label not in seen:
            seen.add(label)
            found.append(label)
    return found


def extract_readme_summary(project_dir: Path) -> str:
    for name in ("README.md", "readme.md", "README.txt", "README"):
        p = project_dir / name
        if not p.is_file():
            continue
        try:
            lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            continue
        para: List[str] = []
        in_code = False
        for raw in lines[:60]:
            ln = raw.strip()
            if ln.startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            if not ln:
                if para:
                    break
                continue
            if ln.startswith("#") or ln.startswith("![") or ln.startswith("[!["):
                continue
            para.append(ln)
            if len(" ".join(para)) >= 220:
                break
        if para:
            text = " ".join(para)
            return redact_secrets(text[:260] + ("…" if len(text) > 260 else ""))
    return ""


def ensure_project(project_dir: Path, vault_dir: Path, today: Optional[str] = None) -> bool:
    if not vault_dir.is_dir() or not project_dir.is_dir():
        return False

    name = project_dir.name
    day = today or dt.date.today().isoformat()
    proj_vault = vault_dir / "01-Projects" / name
    artifacts_dir = proj_vault / "artifacts"
    artifacts_dir.mkdir(parents=True, exist_ok=True)
    gitkeep = artifacts_dir / ".gitkeep"
    if not gitkeep.exists():
        gitkeep.touch()

    created_any = False
    overview_path = proj_vault / "overview.md"
    if not overview_path.exists():
        remote = detect_git_remote(project_dir)
        stack = detect_stack(project_dir)
        summary = extract_readme_summary(project_dir)

        purpose_line = summary or f"Active project workspace at `~/Developer/{name}`."
        arch_lines = [f"- Local path: `~/Developer/{name}`"]
        if remote:
            arch_lines.append(f"- Git remote: `{redact_secrets(remote)}`")
        if stack:
            arch_lines.append(f"- Detected stack: {', '.join(stack)}")

        overview_content = (
            "---\n"
            f'title: "{name} Overview"\n'
            "type: project\n"
            "status: active\n"
            f"project: {name}\n"
            f"created: {day}\n"
            f"updated: {day}\n"
            "tags:\n"
            "  - project\n"
            "  - auto-indexed\n"
            "---\n\n"
            f"# {name}\n\n"
            "## Purpose & Goals\n\n"
            f"{purpose_line}\n\n"
            "## Architecture Summary\n\n"
            + "\n".join(arch_lines)
            + "\n\n"
            "## Links & References\n\n"
            "- Decision log: [[decisions]]\n"
            "- Home: [[Dashboard]]\n"
            "- Archived artifacts: `artifacts/`\n"
        )
        write_text_atomic(overview_path, overview_content)
        created_any = True

    decisions_path = proj_vault / "decisions.md"
    if not decisions_path.exists():
        decisions_content = (
            "---\n"
            f'title: "{name} Decisions"\n'
            "type: project\n"
            "status: active\n"
            f"project: {name}\n"
            f"created: {day}\n"
            f"updated: {day}\n"
            "tags:\n"
            "  - decisions\n"
            "  - adr\n"
            "---\n\n"
            f"# Architecture Decisions — {name}\n\n"
            f"Index of Architecture Decision Records for [[overview|{name}]]. Use `/adr` to add a new record.\n\n"
            "| ID | Date | Decision | Status | Record |\n"
            "| --- | --- | --- | --- | --- |\n"
        )
        write_text_atomic(decisions_path, decisions_content)
        created_any = True

    return created_any


def scan_developer(dev_dir: Path, vault_dir: Path, ignore: set[str]) -> List[str]:
    if not dev_dir.is_dir() or not vault_dir.is_dir():
        return []
    created: List[str] = []
    for entry in sorted(dev_dir.iterdir(), key=lambda p: p.name.lower()):
        if not entry.is_dir():
            continue
        if entry.name.startswith(".") or entry.name in ignore:
            continue
        if ensure_project(entry, vault_dir):
            created.append(entry.name)
    return created


def resolve_project(payload: Dict[str, Any], dev_dir: Path, ignore: set[str]) -> Tuple[str, Optional[Path]]:
    try:
        dev_resolved = dev_dir.resolve()
    except OSError:
        return "general", None

    candidates: List[str] = []
    ws = payload.get("workspacePaths")
    if isinstance(ws, list):
        candidates.extend(str(p) for p in ws if p)
    cwd = payload.get("cwd")
    if isinstance(cwd, str) and cwd:
        candidates.append(cwd)

    for raw_path in candidates:
        try:
            p = Path(raw_path).expanduser().resolve()
        except OSError:
            continue
        try:
            rel = p.relative_to(dev_resolved)
        except ValueError:
            continue
        if not rel.parts:
            continue
        proj_name = rel.parts[0]
        if proj_name.startswith(".") or proj_name in ignore:
            continue
        proj_dir = dev_resolved / proj_name
        if proj_dir.is_dir():
            return proj_name, proj_dir

    return "general", None


def detect_surface(payload: Dict[str, Any]) -> str:
    combined = f"{payload.get('transcriptPath', '')} {payload.get('artifactDirectoryPath', '')}"
    if "antigravity-cli" in combined:
        return "agy"
    if "antigravity-ide" in combined:
        return "antigravity-ide"
    return "antigravity"


def compact_text(text: str, limit: int) -> str:
    cleaned = redact_secrets(text).strip()
    if len(cleaned) <= limit:
        return cleaned
    cut = cleaned[:limit].rsplit(" ", 1)[0].rstrip()
    return (cut or cleaned[:limit]) + "…"


def distill_transcript(
    transcript_path: str,
    vault_dir: Path,
    fallback_prompt: str = "",
) -> Tuple[List[Dict[str, str]], List[str]]:
    turns: List[Dict[str, str]] = []
    files_touched: List[str] = []
    seen_files: set[str] = set()

    try:
        vault_resolved = vault_dir.resolve()
    except OSError:
        vault_resolved = vault_dir

    def record_file(raw: str) -> None:
        if not raw:
            return
        try:
            rp = Path(raw).expanduser().resolve()
            try:
                rp.relative_to(vault_resolved)
                return  # Avoid listing notes inside second-brain itself
            except ValueError:
                pass
            shown = str(rp).replace(str(Path.home()), "~", 1)
        except OSError:
            shown = raw
        if shown not in seen_files:
            seen_files.add(shown)
            files_touched.append(shown)

    p = Path(transcript_path).expanduser() if transcript_path else None
    if p and p.is_file():
        cur_prompt = ""
        cur_reply = ""
        cur_has_edits = False

        def flush_turn() -> None:
            nonlocal cur_prompt, cur_reply, cur_has_edits
            if cur_prompt and (cur_has_edits or len(cur_reply.strip()) >= 120):
                turns.append(
                    {
                        "prompt": compact_text(" ".join(cur_prompt.split()), 180),
                        "reply": compact_text(cur_reply, 600),
                    }
                )
            cur_prompt = ""
            cur_reply = ""
            cur_has_edits = False

        try:
            raw_lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            raw_lines = []

        for raw in raw_lines:
            raw = raw.strip()
            if not raw:
                continue
            try:
                ev = json.loads(raw)
            except json.JSONDecodeError:
                continue
            etype = ev.get("type", "")
            if etype == "USER_INPUT":
                flush_turn()
                cur_prompt = str(ev.get("content", "")).strip()
            elif etype == "PLANNER_RESPONSE":
                tool_calls = ev.get("tool_calls") or []
                for tc in tool_calls:
                    if not isinstance(tc, dict):
                        continue
                    tname = str(tc.get("name", ""))
                    args = tc.get("args") or {}
                    if isinstance(args, dict) and tname in ("write_file", "edit_file"):
                        target = str(args.get("Path", ""))
                        if target:
                            cur_has_edits = True
                            record_file(target)
                content = str(ev.get("content", "")).strip()
                if content:
                    cur_reply = content
        flush_turn()

    if not turns and len(fallback_prompt.strip()) >= 25:
        turns.append(
            {
                "prompt": compact_text(" ".join(fallback_prompt.split()), 180),
                "reply": "",
            }
        )

    return turns, files_touched


def load_session_index(index_path: Path) -> Dict[str, Dict[str, str]]:
    if not index_path.is_file():
        return {}
    try:
        data = json.loads(index_path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def sync_conversation_note(
    payload: Dict[str, Any],
    vault_dir: Path,
    dev_dir: Path,
    state_dir: Path,
    ignore: set[str],
) -> Optional[Path]:
    if not vault_dir.is_dir():
        return None

    term_reason = str(payload.get("terminationReason", "") or "")
    if term_reason and term_reason != "NO_TOOL_CALL":
        return None

    conv_id = str(payload.get("conversationId", "") or "").strip()
    if not conv_id:
        return None

    proj_name, _ = resolve_project(payload, dev_dir, ignore)
    surface = detect_surface(payload)
    turns, files_touched = distill_transcript(
        str(payload.get("transcriptPath", "") or ""),
        vault_dir,
        fallback_prompt=str(payload.get("lastUserInput", "") or ""),
    )
    if not turns and not files_touched:
        return None

    today = dt.date.today().isoformat()
    month = today[:7]
    index_path = state_dir / "second-brain-sessions.json"
    sessions = load_session_index(index_path)

    entry = sessions.get(conv_id)
    if isinstance(entry, dict) and entry.get("path"):
        note_path = Path(entry["path"])
        created = str(entry.get("created") or today)
    else:
        short_id = slugify(conv_id.replace("-", "")[:8], fallback="conv")
        note_path = vault_dir / "04-Sessions" / month / f"{today}-{slugify(proj_name)}-{short_id}.md"
        created = today
        sessions[conv_id] = {"path": str(note_path), "created": created, "project": proj_name}
        write_text_atomic(index_path, json.dumps(sessions, indent=2) + "\n")

    first_prompt = turns[0]["prompt"] if turns else f"{proj_name} session"
    title_text = compact_text(first_prompt, 72).replace('"', "'")

    lines: List[str] = [
        "---",
        f'title: "{created} — {title_text}"',
        "type: session",
        "status: active",
        f"project: {proj_name}",
        f"created: {created}",
        f"updated: {today}",
        "tags:",
        "  - session",
        "  - auto-captured",
        f"  - {surface}",
        "---",
        "",
        f"# {title_text}",
        "",
        f"- **Surface**: `{surface}` · **Project**: `{proj_name}` · **Conversation**: `{conv_id[:8]}`",
        "",
        "## Conversation Highlights",
        "",
    ]

    for idx, turn in enumerate(turns[-12:], 1):
        lines.append(f"### Turn {idx}: {turn['prompt']}")
        lines.append("")
        if turn["reply"]:
            lines.append(turn["reply"])
            lines.append("")

    if files_touched:
        lines.append("## Files Touched")
        lines.append("")
        for fp in files_touched[:30]:
            lines.append(f"- `{fp}`")
        lines.append("")

    lines.append("## Links")
    lines.append("")
    if proj_name != "general":
        lines.append(f"- Project: [[overview|{proj_name}]] · [[decisions]]")
    lines.append("- Dashboard: [[Dashboard]]")
    lines.append("")

    write_text_atomic(note_path, "\n".join(lines))
    return note_path


def trigger_backup() -> None:
    if os.environ.get("SECOND_BRAIN_NO_AUTO_BACKUP"):
        return
    candidates = [
        Path(__file__).resolve().parent / "second-brain-backup",
        Path.home() / ".local" / "bin" / "second-brain-backup",
    ]
    for script in candidates:
        if script.is_file() and os.access(script, os.X_OK):
            try:
                subprocess.Popen(
                    ["/bin/bash", str(script)],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
            except OSError:
                pass
            return


def parse_frontmatter(text: str) -> Tuple[Dict[str, str], str]:
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---\n", 4)
    if end == -1:
        return {}, text
    meta: Dict[str, str] = {}
    for line in text[4:end].splitlines():
        if ":" in line and not line.startswith(" ") and not line.startswith("-"):
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip().strip('"').strip("'")
    return meta, text[end + 5 :]


def extract_overview_excerpt(overview_path: Path, limit: int = 600) -> str:
    if not overview_path.is_file():
        return ""
    try:
        _, body = parse_frontmatter(overview_path.read_text(encoding="utf-8", errors="replace"))
    except OSError:
        return ""
    lines: List[str] = []
    for raw in body.splitlines():
        s = raw.strip()
        if not lines and (not s or s.startswith("# ")):
            continue
        if s == "## Links & References":
            break
        lines.append(s)
    text = re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()
    return compact_text(text, limit) if text else ""


def extract_adr_rows(decisions_path: Path, max_rows: int = 5) -> List[str]:
    if not decisions_path.is_file():
        return []
    try:
        lines = decisions_path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return []
    rows: List[str] = []
    for raw in lines:
        s = raw.strip()
        if s.startswith("| ADR-") and "adr-0001-example" not in s:
            rows.append(compact_text(s, 160))
    return rows[-max_rows:]


def extract_recent_sessions(vault_dir: Path, proj_name: str, limit: int = 2) -> List[str]:
    sessions_dir = vault_dir / "04-Sessions"
    if not sessions_dir.is_dir():
        return []
    matches: List[str] = []
    candidates = sorted(
        (p for p in sessions_dir.rglob("*.md") if p.is_file()),
        key=lambda p: p.name,
        reverse=True,
    )
    for path in candidates:
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        meta, body = parse_frontmatter(text)
        if meta.get("project") != proj_name:
            continue
        date = meta.get("updated") or meta.get("created") or path.name[:10]
        title = meta.get("title") or path.stem
        turns = [
            compact_text(ln.strip()[4:], 110)
            for ln in body.splitlines()
            if ln.strip().startswith("### Turn ")
        ]
        summary = f"- [{date}] {compact_text(title, 90)}"
        if turns:
            summary += " — " + "; ".join(turns[-2:])
        matches.append(summary)
        if len(matches) >= limit:
            break
    return matches


def build_session_context(proj_name: str, vault_dir: Path, max_chars: int = 1800) -> str:
    proj_dir = vault_dir / "01-Projects" / proj_name
    footer = (
        f"Second Brain files: `~/Developer/second-brain/01-Projects/{proj_name}/overview.md` "
        "and `decisions.md` (check before planning or debugging)."
    )
    sections: List[str] = [f"## Second Brain Memory — `{proj_name}`"]

    excerpt = extract_overview_excerpt(proj_dir / "overview.md", limit=600)
    if excerpt:
        sections.append(excerpt)

    adrs = extract_adr_rows(proj_dir / "decisions.md", max_rows=5)
    if adrs:
        sections.append("### Recent Decisions\n" + "\n".join(adrs))

    recent = extract_recent_sessions(vault_dir, proj_name, limit=2)
    if recent:
        sections.append("### Recent Sessions\n" + "\n".join(recent))

    sections.append(footer)
    msg = redact_secrets("\n\n".join(sections))
    if len(msg) <= max_chars:
        return msg
    budget = max(0, max_chars - len(footer) - 6)
    head = "\n\n".join(sections[:-1])
    head = redact_secrets(head)[:budget].rstrip() + "…"
    return f"{head}\n\n{footer}"[:max_chars]


def handle_hook(raw_stdin: str) -> Dict[str, Any]:
    dev_dir, vault_dir, state_dir, ignore = get_paths()
    if not raw_stdin.strip():
        return {}
    payload = json.loads(raw_stdin)
    if not isinstance(payload, dict):
        return {}

    event = str(payload.get("hookEventName", "") or "")
    proj_name, proj_dir = resolve_project(payload, dev_dir, ignore)

    if event == "SessionStart":
        if proj_dir is not None:
            ensure_project(proj_dir, vault_dir)
        overview = vault_dir / "01-Projects" / proj_name / "overview.md"
        if proj_name != "general" and overview.is_file():
            msg = build_session_context(proj_name, vault_dir)
            return {"injectSteps": [{"systemMessage": {"systemMessage": msg}}]}
        return {}

    if event == "Stop":
        created = False
        if proj_dir is not None:
            created = ensure_project(proj_dir, vault_dir)
        note_path = sync_conversation_note(payload, vault_dir, dev_dir, state_dir, ignore)
        if created or note_path is not None:
            trigger_backup()
        return {"decision": "allow"}

    return {}


def main() -> int:
    parser = argparse.ArgumentParser(description="Automatic Second Brain sync & Antigravity hook")
    parser.add_argument("--scan-developer", action="store_true", help="Index all projects in ~/Developer")
    parser.add_argument("--hook", action="store_true", help="Run as an Antigravity / agy lifecycle hook")
    args = parser.parse_args()

    dev_dir, vault_dir, _, ignore = get_paths()

    if args.scan_developer:
        created = scan_developer(dev_dir, vault_dir, ignore)
        for name in created:
            print(name)
        return 0

    if args.hook:
        try:
            raw = sys.stdin.read()
            resp = handle_hook(raw)
        except Exception:
            resp = {}
        print(json.dumps(resp))
        return 0

    parser.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
