#!/usr/bin/env python3
"""Custom adaptive status line for Antigravity CLI (agy).

Reads agy's statusLine JSON payload on stdin and renders a two-line status bar
with agent state, model, context window fill, and live Google AI quota usage.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Tuple


RESET = "\x1b[0m"
BOLD = "\x1b[1m"
DIM = "\x1b[2m"

DEFAULT_COLORS: Dict[str, str] = {
    "red": "\x1b[31m",
    "green": "\x1b[32m",
    "yellow": "\x1b[33m",
    "blue": "\x1b[34m",
    "magenta": "\x1b[35m",
    "cyan": "\x1b[36m",
    "gray": "\x1b[90m",
}


def _hex_fg(hex_color: Any) -> str:
    if not isinstance(hex_color, str):
        return ""
    h = hex_color.lstrip("#").strip()
    if len(h) != 6:
        return ""
    try:
        r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    except ValueError:
        return ""
    return f"\x1b[38;2;{r};{g};{b}m"


def _load_theme_colors() -> Dict[str, str]:
    colors = dict(DEFAULT_COLORS)
    override = os.environ.get("AGY_THEME_PATH", "").strip()
    theme_path = (
        Path(override)
        if override
        else Path(__file__).resolve().parent.parent / "antigravity" / "theme.json"
    )
    if not theme_path.is_file():
        return colors
    try:
        data = json.loads(theme_path.read_text(encoding="utf-8"))
        palette = data.get("colors") if isinstance(data, dict) else None
        if not isinstance(palette, dict):
            return colors
        mapping = {
            "red": palette.get("red"),
            "green": palette.get("green"),
            "yellow": palette.get("yellow"),
            "blue": palette.get("blue"),
            "magenta": palette.get("purple"),
            "cyan": palette.get("aqua"),
            "gray": palette.get("grey2") or palette.get("grey"),
        }
        for key, hex_val in mapping.items():
            esc = _hex_fg(hex_val)
            if esc:
                colors[key] = esc
    except Exception:
        pass
    return colors


_C = _load_theme_colors()
RED = _C["red"]
GREEN = _C["green"]
YELLOW = _C["yellow"]
BLUE = _C["blue"]
MAGENTA = _C["magenta"]
CYAN = _C["cyan"]
GRAY = _C["gray"]

STATE_STYLE: Dict[str, Tuple[str, str]] = {
    "idle": (GREEN, "● READY"),
    "working": (CYAN, "✦ WORKING"),
    "tool_use": (BLUE, "⚙ TOOL"),
    "reviewing": (YELLOW, "◎ REVIEW"),
    "authenticating": (MAGENTA, "◈ AUTH"),
    "initializing": (GRAY, "◌ INIT"),
    "error": (RED, "✖ ERROR"),
}


def fmt_tokens(n: Any) -> str:
    try:
        val = max(0, int(round(float(n))))
    except (TypeError, ValueError):
        return "0"
    if val >= 1_000_000:
        return f"{val / 1_000_000:.1f}M"
    if val >= 1_000:
        return f"{val / 1_000:.0f}K" if val >= 100_000 else f"{val / 1_000:.1f}K"
    return str(val)


def fmt_countdown(seconds: Any) -> str:
    try:
        sec = max(0, int(float(seconds)))
    except (TypeError, ValueError):
        return ""
    if sec <= 0:
        return "now"
    days, rem = divmod(sec, 86400)
    hours, rem = divmod(rem, 3600)
    mins = rem // 60
    if days > 0:
        return f"{days}d {hours}h"
    if hours > 0:
        return f"{hours}h {mins:02d}m"
    return f"{mins}m"


def usage_color(pct: float) -> str:
    if pct >= 80:
        return RED
    if pct >= 60:
        return YELLOW
    return GREEN


def render_bar(pct: float, width: int = 8) -> str:
    clamped = max(0.0, min(100.0, pct))
    filled = int(round((clamped / 100.0) * width))
    if clamped > 0 and filled == 0:
        filled = 1
    empty = max(0, width - filled)
    color = usage_color(clamped)
    return f"{color}{'█' * filled}{GRAY}{'░' * empty}{RESET}"


def format_bucket_label(bucket_id: str) -> str:
    low = bucket_id.lower()
    if "week" in low or "7d" in low:
        return "weekly"
    if "5h" in low or "current" in low or "session" in low or "short" in low:
        return "5h"
    cleaned = bucket_id.replace("gemini-", "").replace("_", "-")
    return cleaned[:16] or "quota"


def bucket_sort_key(item: Tuple[str, Dict[str, Any]]) -> Tuple[int, str]:
    bid = item[0].lower()
    if "5h" in bid or "current" in bid or "session" in bid or "short" in bid:
        return (0, bid)
    if "week" in bid or "7d" in bid:
        return (1, bid)
    return (2, bid)


def format_status_lines(payload: Dict[str, Any]) -> str:
    width = int(payload.get("terminal_width") or 100)
    compact = width < 80
    bar_w = 6 if compact else 8

    # Line 1: state, mode, model, context bar, live runtime counters
    agent_state = str(payload.get("agent_state") or "idle").lower()
    st_color, st_label = STATE_STYLE.get(agent_state, (GRAY, f"● {agent_state.upper()}"))
    line1_parts: List[str] = [f"{st_color}{BOLD}{st_label}{RESET}"]

    cycle_mode = payload.get("cycle_mode")
    if isinstance(cycle_mode, str) and cycle_mode:
        line1_parts.append(f"{MAGENTA}{cycle_mode.upper()}{RESET}")

    model_obj = payload.get("model")
    if isinstance(model_obj, dict):
        m_name = str(model_obj.get("display_name") or model_obj.get("id") or "").strip()
        if m_name:
            if compact and len(m_name) > 22:
                m_name = m_name[:21] + "…"
            line1_parts.append(f"{BOLD}{m_name}{RESET}")

    cw = payload.get("context_window")
    if isinstance(cw, dict):
        cw_size = float(cw.get("context_window_size") or 0)
        used_pct_raw = cw.get("used_percentage")
        cur = cw.get("current_usage") if isinstance(cw.get("current_usage"), dict) else None
        if cur:
            cur_tokens = (
                float(cur.get("input_tokens") or 0)
                + float(cur.get("cache_read_input_tokens") or 0)
                + float(cur.get("cache_creation_input_tokens") or 0)
            )
        else:
            cur_tokens = float(cw.get("total_input_tokens") or 0)

        if isinstance(used_pct_raw, (int, float)):
            used_pct = max(0.0, min(100.0, float(used_pct_raw)))
        elif cw_size > 0:
            used_pct = max(0.0, min(100.0, (cur_tokens / cw_size) * 100.0))
        else:
            used_pct = 0.0

        c_col = usage_color(used_pct)
        ctx_str = f"{render_bar(used_pct, bar_w)} {c_col}{used_pct:.1f}%{RESET}"
        if not compact and cw_size > 0:
            used_tok = cur_tokens if cur else (used_pct / 100.0) * cw_size
            ctx_str += f" {DIM}{fmt_tokens(used_tok)}/{fmt_tokens(cw_size)}{RESET}"
        line1_parts.append(ctx_str)

    subagents = payload.get("subagents")
    if isinstance(subagents, list):
        running_subs = sum(1 for s in subagents if isinstance(s, dict) and s.get("status") == "running")
        if running_subs > 0:
            line1_parts.append(f"{CYAN}{running_subs} sub{'' if running_subs == 1 else 's'}{RESET}")

    task_count = payload.get("task_count")
    if isinstance(task_count, int) and task_count > 0:
        line1_parts.append(f"{BLUE}{task_count} task{'' if task_count == 1 else 's'}{RESET}")

    sandbox = payload.get("sandbox")
    if isinstance(sandbox, dict) and sandbox.get("enabled") is True and not compact:
        line1_parts.append(f"{DIM}sandbox{RESET}")

    line1 = f" {GRAY}│{RESET} ".join(line1_parts)

    # Line 2: plan tier + live quota percentages & resets + cost
    line2_parts: List[str] = []
    plan_tier = payload.get("plan_tier")
    if isinstance(plan_tier, str) and plan_tier.strip():
        line2_parts.append(f"{BOLD}{plan_tier.strip()}{RESET}")

    quota_obj = payload.get("quota")
    if isinstance(quota_obj, dict):
        items = [
            (k, v)
            for k, v in quota_obj.items()
            if isinstance(k, str) and isinstance(v, dict) and v.get("disabled") is not True
        ]
        items.sort(key=bucket_sort_key)
        for bid, q in items[:3]:
            label = format_bucket_label(bid)
            rem_frac = q.get("remaining_fraction")
            reset_s = fmt_countdown(q.get("reset_in_seconds"))
            if isinstance(rem_frac, (int, float)):
                used_q = max(0.0, min(100.0, (1.0 - float(rem_frac)) * 100.0))
                q_col = usage_color(used_q)
                seg = f"{DIM}{label}{RESET} "
                if not compact:
                    seg += f"{render_bar(used_q, 6)} "
                seg += f"{q_col}{used_q:.0f}%{RESET}"
            elif isinstance(q.get("remaining_amount"), (int, float)):
                seg = f"{DIM}{label}{RESET} {CYAN}{q['remaining_amount']} left{RESET}"
            else:
                continue
            if reset_s:
                seg += f" {DIM}↺{reset_s}{RESET}"
            line2_parts.append(seg)

    cost_obj = payload.get("cost")
    if isinstance(cost_obj, dict) and isinstance(cost_obj.get("total_usd"), (int, float)) and not compact:
        if cost_obj["total_usd"] > 0:
            line2_parts.append(f"{DIM}${cost_obj['total_usd']:.2f}{RESET}")

    if not line2_parts:
        return line1

    line2 = f" {GRAY}│{RESET} ".join(line2_parts)
    return f"{line1}\n{line2}"


def main() -> int:
    try:
        raw = sys.stdin.read()
        if not raw or not raw.strip():
            return 0
        payload = json.loads(raw)
        if not isinstance(payload, dict):
            return 0
        out = format_status_lines(payload)
        if out:
            sys.stdout.write(out + "\n")
    except Exception:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
