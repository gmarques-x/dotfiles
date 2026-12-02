#!/usr/bin/env python3
"""Zen-mode full-screen animated TUI for the dotfiles installer.

Zero external dependencies (Python 3.9+ stdlib only).
Drives `install.sh --worker` over a line-delimited JSON FD protocol, or runs
a realistic non-destructive `--demo` simulation.
"""

from __future__ import annotations

import argparse
import dataclasses
import glob
import json
import math
import os
import queue
import re
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import termios
import textwrap
import threading
import time
import tty
import unicodedata
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple


# ---------------------------------------------------------------------------
# Constants & ANSI helpers
# ---------------------------------------------------------------------------

ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]")

SPINNER_FRAMES = ("⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏")
BLOCK_SUBCHARS = (" ", "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█")

DEFAULT_STEPS = [
    "Command Line Tools & Homebrew",
    "OneDrive",
    "Apps & Command-Line Tools",
    "Folders & Configs",
    "~/.ssh in OneDrive",
    "Git & GitHub",
    "macOS Settings",
    "Privacy & Debloat",
    "Remove Apple Apps",
    "Theme & Shell",
]

DEFAULT_PALETTE: Dict[str, str] = {
    "name": "Everforest Dark",
    "mode": "dark",
    "accent": "green",
    "bg": "#2d353b",
    "bg_dim": "#232a2e",
    "bg1": "#343f44",
    "bg2": "#3d484d",
    "bg3": "#475258",
    "fg": "#d3c6aa",
    "grey": "#7a8478",
    "grey2": "#859289",
    "red": "#e67e80",
    "orange": "#e69875",
    "yellow": "#dbbc7f",
    "green": "#a7c080",
    "aqua": "#83c092",
    "blue": "#7fbbb3",
    "purple": "#d699b6",
}


def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


def char_width(ch: str) -> int:
    if ord(ch) < 32 or ord(ch) == 127:
        return 0
    if unicodedata.combining(ch):
        return 0
    eaw = unicodedata.east_asian_width(ch)
    return 2 if eaw in ("W", "F") else 1


def vis_len(text: str) -> int:
    plain = strip_ansi(text)
    return sum(char_width(ch) for ch in plain)


def truncate_vis(text: str, max_w: int, ellipsis: str = "…") -> str:
    if max_w <= 0:
        return ""
    if vis_len(text) <= max_w:
        return text
    ell_w = vis_len(ellipsis)
    if max_w <= ell_w:
        return ellipsis[:max_w]
    target = max_w - ell_w
    out: List[str] = []
    w = 0
    i = 0
    has_ansi = False
    while i < len(text):
        if text[i] == "\x1b":
            m = ANSI_RE.match(text, i)
            if m:
                out.append(m.group(0))
                has_ansi = True
                i = m.end()
                continue
        cw = char_width(text[i])
        if w + cw > target:
            break
        out.append(text[i])
        w += cw
        i += 1
    if has_ansi:
        out.append("\x1b[0m")
    out.append(ellipsis)
    return "".join(out)


def pad_vis(text: str, width: int, align: str = "left") -> str:
    cur = vis_len(text)
    if cur >= width:
        return truncate_vis(text, width)
    gap = width - cur
    if align == "right":
        return (" " * gap) + text
    if align == "center":
        left = gap // 2
        return (" " * left) + text + (" " * (gap - left))
    return text + (" " * gap)


def format_duration(seconds: float) -> str:
    if seconds < 0:
        seconds = 0.0
    if seconds < 10:
        return f"{seconds:.1f}s"
    if seconds < 60:
        return f"{int(round(seconds))}s"
    mins, secs = divmod(int(seconds), 60)
    if mins < 60:
        return f"{mins:02d}:{secs:02d}"
    hours, mins = divmod(mins, 60)
    return f"{hours}:{mins:02d}:{secs:02d}"


# ---------------------------------------------------------------------------
# Color & Theme Engine
# ---------------------------------------------------------------------------


def parse_hex(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return (200, 200, 200)
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def mix_hex(a: str, b: str, t: float) -> str:
    t = max(0.0, min(1.0, t))
    ar, ag, ab = parse_hex(a)
    br, bg, bb = parse_hex(b)
    r = int(round(ar + (br - ar) * t))
    g = int(round(ag + (bg - ag) * t))
    bl = int(round(ab + (bb - ab) * t))
    return f"#{r:02x}{g:02x}{bl:02x}"


def rgb_to_256(r: int, g: int, b: int) -> int:
    # 6x6x6 color cube (16..231) and 24-step grayscale ramp (232..255)
    cube_levels = (0, 95, 135, 175, 215, 255)

    def nearest_cube(v: int) -> Tuple[int, int]:
        best_i = 0
        best_d = 999999
        for idx, lv in enumerate(cube_levels):
            d = abs(v - lv)
            if d < best_d:
                best_d = d
                best_i = idx
        return best_i, cube_levels[best_i]

    ri, rv = nearest_cube(r)
    gi, gv = nearest_cube(g)
    bi, bv = nearest_cube(b)
    cube_idx = 16 + 36 * ri + 6 * gi + bi
    cube_dist = (r - rv) ** 2 + (g - gv) ** 2 + (b - bv) ** 2

    gray_avg = (r + g + b) / 3.0
    gray_step = max(0, min(23, int(round((gray_avg - 8.0) / 10.0))))
    gray_val = 8 + gray_step * 10
    gray_idx = 232 + gray_step
    gray_dist = (r - gray_val) ** 2 + (g - gray_val) ** 2 + (b - gray_val) ** 2

    return gray_idx if gray_dist < cube_dist else cube_idx


def detect_truecolor() -> bool:
    ct = os.environ.get("COLORTERM", "").lower()
    if ct in ("truecolor", "24bit"):
        return True
    tp = os.environ.get("TERM_PROGRAM", "")
    if tp in ("ghostty", "iTerm.app", "WezTerm", "vscode", "Hyper"):
        return True
    term = os.environ.get("TERM", "").lower()
    if "direct" in term or "truecolor" in term:
        return True
    return False


class ColorEngine:
    def __init__(self, palette: Dict[str, str], truecolor: Optional[bool] = None) -> None:
        self.p = dict(DEFAULT_PALETTE)
        self.p.update(palette)
        self.truecolor = detect_truecolor() if truecolor is None else truecolor
        accent_key = self.p.get("accent", "green")
        self.accent_hex = self.p.get(accent_key, self.p["green"])
        self._fg_cache: Dict[str, str] = {}
        self._bg_cache: Dict[str, str] = {}

    def fg(self, hex_color: str) -> str:
        cached = self._fg_cache.get(hex_color)
        if cached is not None:
            return cached
        r, g, b = parse_hex(hex_color)
        if self.truecolor:
            code = f"\x1b[38;2;{r};{g};{b}m"
        else:
            code = f"\x1b[38;5;{rgb_to_256(r, g, b)}m"
        self._fg_cache[hex_color] = code
        return code

    def bg(self, hex_color: str) -> str:
        cached = self._bg_cache.get(hex_color)
        if cached is not None:
            return cached
        r, g, b = parse_hex(hex_color)
        if self.truecolor:
            code = f"\x1b[48;2;{r};{g};{b}m"
        else:
            code = f"\x1b[48;5;{rgb_to_256(r, g, b)}m"
        self._bg_cache[hex_color] = code
        return code

    def paint(self, hex_color: str, text: str, bold: bool = False, dim: bool = False) -> str:
        mods = ""
        if bold:
            mods += "\x1b[1m"
        if dim:
            mods += "\x1b[2m"
        return f"{mods}{self.fg(hex_color)}{text}\x1b[0m"


def load_palette(dotfiles: Path) -> Tuple[str, Dict[str, str]]:
    state_home = Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local" / "state")))
    theme_file = state_home / "dotfiles" / "theme"
    theme_id = "everforest-dark"
    try:
        if theme_file.is_file():
            val = theme_file.read_text(encoding="utf-8").strip()
            if val and (dotfiles / "themes" / f"{val}.sh").is_file():
                theme_id = val
    except OSError:
        pass

    sh_path = dotfiles / "themes" / f"{theme_id}.sh"
    palette = dict(DEFAULT_PALETTE)
    try:
        if sh_path.is_file():
            text = sh_path.read_text(encoding="utf-8")
            for k in (
                "name",
                "mode",
                "accent",
                "bg",
                "bg_dim",
                "bg1",
                "bg2",
                "bg3",
                "fg",
                "grey",
                "grey2",
                "red",
                "orange",
                "yellow",
                "green",
                "aqua",
                "blue",
                "purple",
            ):
                m = re.search(rf'\b{k}=(?:"([^"]*)"|\'([^\']*)\'|([^\s#;]+))', text)
                if m:
                    val = m.group(1) if m.group(1) is not None else (m.group(2) if m.group(2) is not None else m.group(3))
                    if val:
                        palette[k] = val
    except OSError:
        pass
    return theme_id, palette


# ---------------------------------------------------------------------------
# Brewfile & install catalog parser
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class AppOption:
    token: str
    description: str
    category: str
    installed: bool = False
    selected: bool = False
    kind: str = "cask"
    source: str = "apps"


def _parse_brewfile(path: Path, default_category: str = "Apps", source: str = "apps") -> List[AppOption]:
    items: List[AppOption] = []
    if not path.is_file():
        return items
    category = default_category
    cat_re = re.compile(r"^\s*#\s*(?:──|--)?\s*(.+?)\s*$")
    entry_re = re.compile(r'^\s*(cask|brew)\s+"([^"]+)"(?:\s*#\s*(.*))?$')
    for raw in path.read_text(encoding="utf-8").splitlines():
        m_entry = entry_re.match(raw)
        if m_entry:
            kind = m_entry.group(1)
            token = m_entry.group(2).strip()
            desc = (m_entry.group(3) or token).strip()
            items.append(
                AppOption(
                    token=token,
                    description=desc,
                    category=category,
                    kind=kind,
                    source=source,
                )
            )
            continue
        if raw.strip().startswith("# ──"):
            m_cat = cat_re.match(raw)
            if m_cat:
                category = m_cat.group(1).strip("─ ").strip()
    return items


def parse_brewfile_apps(path: Path) -> List[AppOption]:
    return _parse_brewfile(path, default_category="Apps", source="apps")


def parse_install_catalog(dotfiles: Path) -> List[AppOption]:
    """Return all selectable apps, CLI tools, fonts, and custom tools."""
    items: List[AppOption] = []
    items.extend(_parse_brewfile(dotfiles / "Brewfile.apps", default_category="Apps", source="apps"))
    cli_items = _parse_brewfile(dotfiles / "Brewfile", default_category="Command-Line Tools", source="cli")
    if (dotfiles / "lab-vpn" / "install.sh").is_file():
        lab_vpn = AppOption(
            token="lab-vpn",
            description="Lab VPN: WireGuard menu bar app (requires wireguard-tools)",
            category="Network & VPN",
            kind="custom",
            source="custom",
        )
        inserted = False
        for idx, item in enumerate(cli_items):
            if item.token == "wireguard-tools":
                cli_items.insert(idx + 1, lab_vpn)
                inserted = True
                break
        if not inserted:
            cli_items.append(lab_vpn)
    items.extend(cli_items)
    return items


def _child_pids(pid: int) -> List[int]:
    try:
        res = subprocess.run(
            ["pgrep", "-P", str(pid)],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=2,
            check=False,
        )
        return [int(line) for line in res.stdout.splitlines() if line.strip().isdigit()]
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


def _collect_descendants(pid: int) -> List[int]:
    descendants: List[int] = []
    for child in _child_pids(pid):
        descendants.extend(_collect_descendants(child))
        descendants.append(child)
    return descendants


def _terminate_process_tree(proc: subprocess.Popen[str]) -> None:
    own_pgid = os.getpgrp()
    descendants = _collect_descendants(proc.pid)
    child_pgids: set[int] = set()
    for pid in [proc.pid, *descendants]:
        try:
            pgid = os.getpgid(pid)
        except OSError:
            continue
        if pgid > 0 and pgid != own_pgid:
            child_pgids.add(pgid)

    for pid in descendants:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    for pgid in child_pgids:
        try:
            os.killpg(pgid, signal.SIGTERM)
        except OSError:
            pass
    try:
        proc.terminate()
        proc.wait(timeout=2)
    except (OSError, subprocess.SubprocessError):
        for pid in descendants:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        for pgid in child_pgids:
            try:
                os.killpg(pgid, signal.SIGKILL)
            except OSError:
                pass
        try:
            proc.kill()
        except OSError:
            pass
        try:
            proc.wait(timeout=1)
        except (OSError, subprocess.SubprocessError):
            pass
    else:
        if child_pgids:
            deadline = time.monotonic() + 0.5
            while time.monotonic() < deadline:
                still_alive = []
                for pgid in child_pgids:
                    try:
                        os.killpg(pgid, 0)
                        still_alive.append(pgid)
                    except OSError:
                        pass
                if not still_alive:
                    break
                time.sleep(0.05)
            else:
                for pgid in child_pgids:
                    try:
                        os.killpg(pgid, signal.SIGKILL)
                    except OSError:
                        pass


def _find_brew() -> Optional[str]:
    for candidate in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew"):
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return shutil.which("brew")


def probe_installed_casks(tokens: Sequence[str]) -> set[str]:
    installed: set[str] = set()
    brew = _find_brew()
    if brew is not None:
        for flag in ("--cask", "--formula"):
            try:
                res = subprocess.run(
                    [brew, "list", flag],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    timeout=5,
                    check=False,
                )
                if res.returncode == 0:
                    for line in res.stdout.splitlines():
                        t = line.strip()
                        if t:
                            installed.add(t)
            except (OSError, subprocess.SubprocessError):
                pass

    # Also detect well-known .app bundles or CLI binaries installed outside Homebrew
    fallback_checks: Dict[str, List[Path]] = {
        "ghostty": [Path("/Applications/Ghostty.app")],
        "google-chrome": [Path("/Applications/Google Chrome.app")],
        "visual-studio-code": [Path("/Applications/Visual Studio Code.app")],
        "obsidian": [Path("/Applications/Obsidian.app")],
        "wireshark-app": [Path("/Applications/Wireshark.app")],
        "claude": [Path("/Applications/Claude.app")],
        "claude-code": [Path("/opt/homebrew/bin/claude"), Path("/usr/local/bin/claude")],
        "chatgpt": [Path("/Applications/ChatGPT.app")],
        "codex": [Path("/opt/homebrew/bin/codex"), Path("/usr/local/bin/codex")],
        "antigravity": [Path("/Applications/Antigravity.app")],
        "antigravity-cli": [Path("/opt/homebrew/bin/agy"), Path("/usr/local/bin/agy")],
        "rectangle": [Path("/Applications/Rectangle.app")],
        "bettercmdtab": [Path("/Applications/BetterCmdTab.app")],
        "thor": [Path("/Applications/Thor.app")],
        "hyperkey": [Path("/Applications/Hyperkey.app")],
        "vorssaint": [Path("/Applications/Vorssaint.app")],
        "keka": [Path("/Applications/Keka.app")],
        "balenaetcher": [Path("/Applications/balenaEtcher.app")],
        "mailspring": [Path("/Applications/Mailspring.app")],
        "whatsapp": [Path("/Applications/WhatsApp.app")],
        "microsoft-teams": [Path("/Applications/Microsoft Teams.app")],
        "steam": [Path("/Applications/Steam.app")],
        "modrinth": [Path("/Applications/Modrinth App.app")],
        "blender": [Path("/Applications/Blender.app")],
        "lab-vpn": [Path.home() / "Applications" / "Lab VPN.app"],
        "gcloud-cli": [
            Path("/opt/homebrew/bin/gcloud"),
            Path("/usr/local/bin/gcloud"),
            Path("/opt/homebrew/share/google-cloud-sdk/bin/gcloud"),
            Path("/usr/local/share/google-cloud-sdk/bin/gcloud"),
        ],
        "flutter": [
            Path("/opt/homebrew/bin/flutter"),
            Path("/usr/local/bin/flutter"),
            Path("/opt/homebrew/share/flutter/bin/flutter"),
            Path("/usr/local/share/flutter/bin/flutter"),
        ],
    }
    for token in tokens:
        if token in installed:
            continue
        for p in fallback_checks.get(token, ()):
            if p.exists():
                installed.add(token)
                break
    return installed


DEFAULT_UNSELECTED_APPS: frozenset[str] = frozenset({"claude", "claude-code", "chatgpt", "codex"})


def default_selected_apps(apps: Sequence[AppOption], saved_file: Path) -> set[str]:
    """Return initially marked app tokens, honoring saved state when present."""
    if saved_file.is_file():
        return {ln.strip() for ln in saved_file.read_text(encoding="utf-8").splitlines() if ln.strip()}
    return {a.token for a in apps if a.token not in DEFAULT_UNSELECTED_APPS}


def default_selected_items(
    items: Sequence[AppOption],
    packages_file: Path,
    legacy_apps_file: Optional[Path] = None,
) -> set[str]:
    """Return initially marked tokens across apps and CLI tools.

    Honors ~/.local/state/dotfiles/packages strictly when present. When upgrading
    from an older install that only has ~/.local/state/dotfiles/apps, preserves
    those app choices while pre-selecting all CLI tools, fonts, and Lab VPN.
    """
    if packages_file.is_file():
        return {ln.strip() for ln in packages_file.read_text(encoding="utf-8").splitlines() if ln.strip()}
    if legacy_apps_file is not None and legacy_apps_file.is_file():
        legacy_chosen = {ln.strip() for ln in legacy_apps_file.read_text(encoding="utf-8").splitlines() if ln.strip()}
        return legacy_chosen | {a.token for a in items if a.source != "apps"}
    return {a.token for a in items if a.token not in DEFAULT_UNSELECTED_APPS}


# ---------------------------------------------------------------------------
# State Model
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class TaskItem:
    name: str
    status: str = "running"  # running, done, warn, skip
    note: str = ""


@dataclasses.dataclass
class StepState:
    index: int
    title: str
    status: str = "pending"  # pending, running, done, warn, skip, fail
    started_at: Optional[float] = None
    ended_at: Optional[float] = None
    warnings: int = 0
    tasks: List[TaskItem] = dataclasses.field(default_factory=list)
    detail: str = ""

    def duration(self, now: float) -> Optional[float]:
        if self.started_at is None:
            return None
        end = self.ended_at if self.ended_at is not None else now
        return max(0.0, end - self.started_at)


@dataclasses.dataclass
class LogEntry:
    ts: str
    level: str  # info, ok, warn, fail, raw
    text: str


@dataclasses.dataclass
class ModalState:
    kind: str  # apps, onedrive, prompt, select, confirm
    req_id: str
    title: str
    subtitle: str = ""
    # Apps picker
    apps: List[AppOption] = dataclasses.field(default_factory=list)
    app_rows: List[Tuple[str, Any]] = dataclasses.field(default_factory=list)  # ("cat", str) | ("app", int)
    cursor: int = 0
    scroll: int = 0
    filter_active: bool = False
    filter_text: str = ""
    # OneDrive
    onedrive_folders: List[str] = dataclasses.field(default_factory=list)
    onedrive_ssh_dir: str = "dot-ssh"
    onedrive_last_poll: float = 0.0
    onedrive_notice: str = ""
    # Prompt
    fields: List[Dict[str, str]] = dataclasses.field(default_factory=list)
    field_idx: int = 0
    error: str = ""
    # Select
    options: List[str] = dataclasses.field(default_factory=list)
    # Confirm
    items: List[str] = dataclasses.field(default_factory=list)
    confirm_label: str = "Confirm"
    cancel_label: str = "Cancel"
    # Password
    password_value: str = ""
    password_validating: bool = False
    # Lab VPN
    labvpn_host: str = ""
    labvpn_port: int = 445
    labvpn_reachable: bool = False
    labvpn_last_poll: float = 0.0
    labvpn_probing: bool = False


class AppState:
    def __init__(self, dotfiles: Path, theme_id: str, demo: bool = False) -> None:
        self.lock = threading.Lock()
        self.dotfiles = dotfiles
        self.theme_id = theme_id
        self.demo = demo
        self.start_time = time.monotonic()
        self.steps: List[StepState] = [StepState(i, t) for i, t in enumerate(DEFAULT_STEPS)]
        self.current_step: int = -1
        self.finished: bool = False
        self.finished_at: Optional[float] = None
        self.failed: bool = False
        self.fail_message: str = ""
        self.backup_path: str = ""
        self.next_hint: str = "Open Ghostty (or run: exec zsh) to start using the new setup."
        self.reboot_note: str = "Reboot recommended — restart your Mac to apply all macOS settings, shortcuts & agents."

        # Progress smoothing
        self.target_progress: float = 0.0
        self.display_progress: float = 0.0

        # Modals & overlays
        self.modal: Optional[ModalState] = None
        self.show_logs: bool = False
        self.log_scroll: int = 0
        self.log_follow: bool = True
        self.logs: List[LogEntry] = []
        self.warnings_list: List[Tuple[str, str]] = []
        self.log_file: Optional[Any] = None
        self.log_path: Optional[Path] = None

        # Worker lifecycle
        self.quit_requested: bool = False
        self.tty_suspended: bool = False

    def add_log(self, level: str, text: str) -> None:
        ts = time.strftime("%H:%M:%S")
        clean = strip_ansi(text).rstrip()
        if not clean:
            return
        self.logs.append(LogEntry(ts=ts, level=level, text=clean))
        if len(self.logs) > 2000:
            self.logs = self.logs[-1500:]
        if self.log_file is not None:
            try:
                self.log_file.write(f"[{ts}] [{level.upper()}] {clean}\n")
                self.log_file.flush()
            except OSError:
                pass
        if level == "warn":
            step_title = (
                self.steps[self.current_step].title
                if 0 <= self.current_step < len(self.steps)
                else "Installer"
            )
            msg = clean.lstrip(" !")
            if msg and (step_title, msg) not in self.warnings_list:
                self.warnings_list.append((step_title, msg))

    def _close_current_step(self, now: float) -> None:
        if 0 <= self.current_step < len(self.steps):
            st = self.steps[self.current_step]
            if st.status == "running":
                # Finalize any trailing running sub-tasks as done
                for tk in st.tasks:
                    if tk.status == "running":
                        tk.status = "done"
                if any(tk.status == "skip" for tk in st.tasks) and not any(
                    tk.status in ("done", "warn") for tk in st.tasks
                ):
                    st.status = "skip"
                elif st.warnings > 0:
                    st.status = "warn"
                else:
                    st.status = "done"
                st.ended_at = now
                st.detail = ""

    def recompute_target_progress(self) -> None:
        total = max(1, len(self.steps))
        if self.finished and not self.failed:
            self.target_progress = 1.0
            return
        done = sum(1 for s in self.steps if s.status in ("done", "warn", "skip"))
        active_bonus = 0.0
        if 0 <= self.current_step < len(self.steps):
            cur = self.steps[self.current_step]
            if cur.status == "running":
                if cur.tasks:
                    finished_tasks = sum(1 for t in cur.tasks if t.status != "running")
                    active_bonus = min(0.85, (finished_tasks + 0.35) / max(len(cur.tasks) + 1, 2))
                else:
                    active_bonus = 0.25
        self.target_progress = min(0.99, (done + active_bonus) / total)

    def handle_event(self, ev: Dict[str, Any]) -> None:
        now = time.monotonic()
        etype = ev.get("type", "")

        if etype == "init":
            titles = ev.get("steps")
            if isinstance(titles, list) and titles:
                self.steps = [StepState(i, str(t)) for i, t in enumerate(titles)]
                self.current_step = -1
            return

        if etype == "step":
            self._close_current_step(now)
            idx = int(ev.get("index", self.current_step + 1))
            title = str(ev.get("title", ""))
            if 0 <= idx < len(self.steps):
                st = self.steps[idx]
                if title:
                    st.title = title
                st.status = "running"
                st.started_at = now
                st.ended_at = None
                st.detail = ""
                self.current_step = idx
                self.add_log("info", f"[{idx + 1}/{len(self.steps)}] {st.title}")
            self.recompute_target_progress()
            return

        if etype == "step_skip":
            if 0 <= self.current_step < len(self.steps):
                st = self.steps[self.current_step]
                st.status = "skip"
                st.ended_at = now
                st.detail = ""
                self.add_log("info", f"– {st.title} (skipped)")
            self.recompute_target_progress()
            return

        if etype == "task_start":
            name = str(ev.get("name", ""))
            if 0 <= self.current_step < len(self.steps) and name:
                st = self.steps[self.current_step]
                for tk in st.tasks:
                    if tk.status == "running":
                        tk.status = "done"
                st.tasks.append(TaskItem(name=name, status="running"))
                st.detail = ""
                self.add_log("info", f"  ▸ {name}")
            self.recompute_target_progress()
            return

        if etype in ("task_done", "task_warn", "task_skip"):
            name = str(ev.get("name", ""))
            note = str(ev.get("note", ""))
            status = {"task_done": "done", "task_warn": "warn", "task_skip": "skip"}[etype]
            if 0 <= self.current_step < len(self.steps):
                st = self.steps[self.current_step]
                matched = None
                for tk in reversed(st.tasks):
                    if tk.status == "running" and (not name or tk.name == name):
                        matched = tk
                        break
                if matched is None and name:
                    matched = TaskItem(name=name, status=status, note=note)
                    st.tasks.append(matched)
                elif matched is not None:
                    matched.status = status
                    if note:
                        matched.note = note
                if status == "warn":
                    st.warnings += 1
                    self.add_log("warn", f"  ! {name}{': ' + note if note else ''}")
                elif status == "done":
                    self.add_log("ok", f"  ✓ {name}{': ' + note if note else ''}")
                else:
                    self.add_log("info", f"  – {name} (skipped)")
                st.detail = ""
            self.recompute_target_progress()
            return

        if etype == "detail":
            text = str(ev.get("text", "")).strip()
            if 0 <= self.current_step < len(self.steps):
                self.steps[self.current_step].detail = text
            return

        if etype == "log":
            level = str(ev.get("level", "info"))
            msg = str(ev.get("msg", ""))
            self.add_log(level, msg)
            if 0 <= self.current_step < len(self.steps):
                st = self.steps[self.current_step]
                if level == "warn":
                    st.warnings += 1
                elif level == "info" and msg.strip():
                    st.detail = strip_ansi(msg).strip()
            return

        if etype == "finish":
            self._close_current_step(now)
            self.finished = True
            self.finished_at = now
            self.backup_path = str(ev.get("backup", ""))
            if ev.get("next"):
                self.next_hint = str(ev["next"])
            if ev.get("reboot_note"):
                self.reboot_note = str(ev["reboot_note"])
            self.target_progress = 1.0
            self.add_log("ok", "Installation complete.")
            if self.reboot_note:
                self.add_log("info", self.reboot_note)
            return

        if etype == "fail":
            msg = str(ev.get("msg", "Installation failed"))
            if 0 <= self.current_step < len(self.steps):
                st = self.steps[self.current_step]
                st.status = "fail"
                st.ended_at = now
                st.detail = msg
            self.failed = True
            self.finished = True
            self.finished_at = now
            self.fail_message = msg
            self.add_log("fail", f"✗ {msg}")
            return


# ---------------------------------------------------------------------------
# Zen Renderer
# ---------------------------------------------------------------------------


def build_app_rows(apps: Sequence[AppOption], filter_text: str) -> List[Tuple[str, Any]]:
    q = filter_text.strip().lower()
    rows: List[Tuple[str, Any]] = []
    last_cat: Optional[str] = None
    for idx, app in enumerate(apps):
        if q:
            hay = f"{app.token} {app.description} {app.category}".lower()
            if q not in hay:
                continue
        if app.category != last_cat:
            rows.append(("cat", app.category))
            last_cat = app.category
        rows.append(("app", idx))
    return rows


def extract_live_detail(line: str) -> Optional[str]:
    clean = strip_ansi(line).strip()
    if not clean:
        return None
    if clean.startswith("==> "):
        return clean[4:].strip()
    for prefix in (
        "Installing ",
        "Pouring ",
        "Downloading ",
        "Fetching ",
        "Upgrading ",
        "Reinstalling ",
        "Using ",
        "Moving App ",
        "Linking ",
        "Compiling ",
        "Building ",
        "Cloning ",
    ):
        if clean.startswith(prefix):
            return clean
    return None


class ZenRenderer:
    def __init__(self, ce: ColorEngine) -> None:
        self.ce = ce

    def render(self, state: AppState, cols: int, rows: int, now: float) -> str:
        ce = self.ce
        p = ce.p

        # Responsive Zen card geometry
        card_w = min(max(cols - 6, 44), 76)
        if cols < 48:
            card_w = max(cols - 2, 26)
        inner_w = max(16, card_w - 4)  # 2 spaces left/right padding inside border

        with state.lock:
            lines = self._build_card_lines(state, inner_w, rows, now)

        # Wrap lines inside subtle rounded Zen border
        border_col = p["bg3"]
        top_border = ce.paint(border_col, "╭" + ("─" * (card_w - 2)) + "╮")
        bot_border = ce.paint(border_col, "╰" + ("─" * (card_w - 2)) + "╯")
        side_l = ce.paint(border_col, "│")
        side_r = ce.paint(border_col, "│")

        framed: List[str] = [top_border]
        for ln in lines:
            content = pad_vis(ln, inner_w)
            framed.append(f"{side_l} {content} {side_r}")
        framed.append(bot_border)

        # Center vertically & horizontally in the terminal
        box_h = len(framed)
        if box_h > rows and rows >= 6:
            # Safety trim from middle if terminal is extremely short
            keep_top = max(2, rows // 2 - 1)
            keep_bot = max(2, rows - keep_top - 1)
            framed = framed[:keep_top] + framed[-keep_bot:]
            box_h = len(framed)

        pad_top = max(0, (rows - box_h) // 2)
        pad_left = max(0, (cols - card_w) // 2)
        margin = " " * pad_left

        # Synchronized output + home + clear + centered rows
        buf: List[str] = ["\x1b[?2026h\x1b[H\x1b[2J"]
        for _ in range(pad_top):
            buf.append("\r\n")
        for i, fln in enumerate(framed):
            buf.append(f"{margin}{fln}")
            if i < len(framed) - 1:
                buf.append("\r\n")
        buf.append("\x1b[?2026l")
        return "".join(buf)

    def _divider(self, w: int) -> str:
        return self.ce.paint(self.ce.p["bg3"], "─" * w)

    def _build_header(self, state: AppState, w: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        # Subtle breathing accent on the ✦ emblem
        pulse = 0.5 + 0.5 * math.sin(now * 2.6)
        emblem_hex = mix_hex(p["aqua"], ce.accent_hex, pulse)
        emblem = ce.paint(emblem_hex, "✦", bold=True)
        brand = ce.paint(p["fg"], "d o t f i l e s", bold=True)
        if state.demo:
            brand += " " + ce.paint(p["yellow"], "demo")

        elapsed = (state.finished_at or now) - state.start_time
        meta = f"{p['name'].lower()} · {format_duration(elapsed)}"
        left = f"{emblem}  {brand}"
        right = ce.paint(p["grey2"], meta)
        gap = max(1, w - vis_len(left) - vis_len(right))
        if vis_len(left) + 1 + vis_len(right) > w:
            right = ce.paint(p["grey2"], format_duration(elapsed))
            gap = max(1, w - vis_len(left) - vis_len(right))
        return [left + (" " * gap) + right]

    def _build_progress_bar(self, state: AppState, w: int, now: float) -> str:
        ce = self.ce
        p = ce.p
        total = max(1, len(state.steps))
        done_count = sum(1 for s in state.steps if s.status in ("done", "warn", "skip"))
        if state.finished and not state.failed:
            done_count = total

        # Smooth easing toward target
        diff = state.target_progress - state.display_progress
        snap = 0.01 if state.finished else 0.002
        rate = 0.48 if state.finished else 0.24
        if abs(diff) < snap:
            state.display_progress = state.target_progress
        else:
            state.display_progress += diff * rate

        pct = int(round(state.display_progress * 100))
        label = ce.paint(p["grey2"], f" {done_count:>2}/{total} · {pct:>3}%")
        bar_w = max(8, w - vis_len(label) - 1)

        fill_exact = max(0.0, min(float(bar_w), state.display_progress * bar_w))
        full_cells = int(fill_exact)
        frac_idx = int((fill_exact - full_cells) * 8)

        shimmer_pos = (now * 16.0) % max(1, bar_w + 8)
        bar_parts: List[str] = []
        base_col = p["red"] if state.failed else ce.accent_hex
        hi_col = p["yellow"] if state.failed else mix_hex(p["aqua"], "#ffffff", 0.35)

        for i in range(bar_w):
            if i < full_cells:
                dist = abs(i - shimmer_pos)
                if not state.finished and dist < 2.2:
                    t = 1.0 - (dist / 2.2)
                    col = mix_hex(base_col, hi_col, t * 0.65)
                else:
                    col = base_col
                bar_parts.append(ce.fg(col) + "█")
            elif i == full_cells and frac_idx > 0:
                bar_parts.append(ce.fg(base_col) + BLOCK_SUBCHARS[frac_idx])
            else:
                bar_parts.append(ce.fg(p["bg2"]) + "─")
        bar_parts.append("\x1b[0m")
        return "".join(bar_parts) + " " + label

    def _build_card_lines(self, state: AppState, w: int, term_rows: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        lines: List[str] = []
        lines.extend(self._build_header(state, w, now))
        lines.append("")

        if state.modal is not None:
            lines.extend(self._build_modal_view(state, state.modal, w, term_rows, now))
            return lines

        if state.show_logs:
            lines.extend(self._build_log_view(state, w, term_rows))
            return lines

        lines.append(self._build_progress_bar(state, w, now))
        lines.append(self._divider(w))
        lines.append("")

        # Main centered section list + inline active task tree
        spin = SPINNER_FRAMES[int(now * 12) % len(SPINNER_FRAMES)]
        wave_elapsed = (now - state.finished_at) if state.finished_at is not None else -1.0

        for idx, st in enumerate(state.steps):
            dur = st.duration(now)
            if st.status == "done":
                if 0.0 <= wave_elapsed < 1.2 and abs(wave_elapsed * 12 - idx) < 1.8:
                    icon = ce.paint(mix_hex(p["green"], "#ffffff", 0.45), "✓", bold=True)
                else:
                    icon = ce.paint(p["green"], "✓")
                title = ce.paint(p["fg"], st.title)
                meta = ce.paint(p["grey"], format_duration(dur) if dur is not None else "done")
            elif st.status == "warn":
                icon = ce.paint(p["yellow"], "▲", bold=True)
                title = ce.paint(p["fg"], st.title)
                wtxt = f"{st.warnings} warning{'s' if st.warnings != 1 else ''}" if st.warnings else "warning"
                meta = ce.paint(p["yellow"], wtxt)
            elif st.status == "skip":
                icon = ce.paint(p["grey"], "–", dim=True)
                title = ce.paint(p["grey"], st.title, dim=True)
                meta = ce.paint(p["grey"], "skipped", dim=True)
            elif st.status == "fail":
                icon = ce.paint(p["red"], "✗", bold=True)
                title = ce.paint(p["red"], st.title, bold=True)
                meta = ce.paint(p["red"], "failed")
            elif st.status == "running":
                icon = ce.paint(p["aqua"], spin, bold=True)
                title = ce.paint(p["fg"], st.title, bold=True)
                meta = ce.paint(p["aqua"], format_duration(dur) if dur is not None else "running")
            else:
                icon = ce.paint(p["grey"], "○", dim=True)
                title = ce.paint(p["grey2"], st.title, dim=True)
                meta = ""

            left_max = max(10, w - vis_len(meta) - 4)
            row_left = f" {icon}  {truncate_vis(title, left_max)}"
            gap = max(1, w - vis_len(row_left) - vis_len(meta))
            lines.append(row_left + (" " * gap) + meta)

            # Expanded inline task tree for the active step (or failed step)
            if st.status in ("running", "fail") and (st.tasks or st.detail):
                rail = ce.paint(p["bg3"], "│")
                # Keep the most relevant sub-tasks compact so the Zen layout stays centered
                visible_tasks = st.tasks[-4:] if len(st.tasks) > 4 else st.tasks
                if len(st.tasks) > 4:
                    lines.append(f"     {rail}  {ce.paint(p['grey'], f'… {len(st.tasks) - 4} earlier', dim=True)}")
                for tk in visible_tasks:
                    if tk.status == "done":
                        ti = ce.paint(p["green"], "✓")
                        tn = ce.paint(p["grey2"], tk.name)
                    elif tk.status == "warn":
                        ti = ce.paint(p["yellow"], "▲")
                        tn = ce.paint(p["yellow"], tk.name)
                    elif tk.status == "skip":
                        ti = ce.paint(p["grey"], "–", dim=True)
                        tn = ce.paint(p["grey"], tk.name, dim=True)
                    else:
                        ti = ce.paint(p["aqua"], spin)
                        tn = ce.paint(p["fg"], tk.name)
                    note = f"  {ce.paint(p['grey'], tk.note, dim=True)}" if tk.note else ""
                    task_str = truncate_vis(f"{ti} {tn}{note}", max(10, w - 8))
                    lines.append(f"     {rail}  {task_str}")
                if st.detail:
                    dots = "." * (int(now * 3) % 4) if st.status == "running" else ""
                    detail_txt = st.detail.rstrip(".") + dots
                    col = p["red"] if st.status == "fail" else p["grey2"]
                    lines.append(f"     {rail}  {ce.paint(p['grey'], '↳')} {truncate_vis(ce.paint(col, detail_txt), max(10, w - 10))}")

        lines.append("")
        if state.finished:
            lines.append(self._divider(w))
            warn_total = sum(s.warnings for s in state.steps)
            if state.failed:
                summary = ce.paint(p["red"], f"✗ {truncate_vis(state.fail_message, w - 4)}", bold=True)
            elif warn_total > 0:
                summary = ce.paint(p["yellow"], f"▲ Setup complete with {warn_total} warning{'s' if warn_total != 1 else ''}", bold=True)
            else:
                summary = ce.paint(p["green"], "✓ Environment ready", bold=True)
            lines.append(f" {summary}")
            if not state.failed and state.reboot_note:
                wrapped_reboot = textwrap.wrap(
                    f"↻ {state.reboot_note}",
                    width=max(16, w - 2),
                    subsequent_indent="  ",
                )
                for rline in wrapped_reboot[:2]:
                    lines.append(" " + ce.paint(p["yellow"], truncate_vis(rline, w - 2), bold=True))
            if state.backup_path:
                lines.append(" " + ce.paint(p["grey2"], truncate_vis(f"Backup saved: {state.backup_path}", w - 2)))
            lines.append(" " + ce.paint(p["grey2"], truncate_vis(state.next_hint, w - 2)))
            lines.append("")
            footer = f" {ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'exit')}   ·   {ce.paint(p['fg'], 'l')} {ce.paint(p['grey'], 'view logs')}"
        else:
            lines.append(self._divider(w))
            footer = f" {ce.paint(p['fg'], 'l')} {ce.paint(p['grey'], 'logs')}   ·   {ce.paint(p['fg'], 'q')} {ce.paint(p['grey'], 'quit')}"
        lines.append(footer)
        return lines

    def _build_log_view(self, state: AppState, w: int, term_rows: int) -> List[str]:
        ce = self.ce
        p = ce.p
        lines: List[str] = [
            ce.paint(p["fg"], "Installation Log", bold=True)
            + "  "
            + ce.paint(p["grey"], f"({len(state.logs)} lines)"),
            self._divider(w),
        ]
        view_h = max(6, min(22, term_rows - 11))
        total = len(state.logs)
        if state.log_follow:
            start = max(0, total - view_h)
            state.log_scroll = start
        else:
            state.log_scroll = max(0, min(state.log_scroll, max(0, total - view_h)))
            start = state.log_scroll
        chunk = state.logs[start : start + view_h]
        for entry in chunk:
            col = {
                "ok": p["green"],
                "warn": p["yellow"],
                "fail": p["red"],
                "info": p["fg"],
                "raw": p["grey2"],
            }.get(entry.level, p["grey2"])
            ts = ce.paint(p["grey"], entry.ts, dim=True)
            msg = ce.paint(col, truncate_vis(entry.text, max(10, w - 10)))
            lines.append(f"{ts} {msg}")
        for _ in range(view_h - len(chunk)):
            lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], '↑/↓')} {ce.paint(p['grey'], 'scroll')}   ·   "
            f"{ce.paint(p['fg'], 'g/G')} {ce.paint(p['grey'], 'top/end')}   ·   "
            f"{ce.paint(p['fg'], 'l / esc')} {ce.paint(p['grey'], 'back')}"
        )
        return lines

    def _build_modal_view(self, state: AppState, modal: ModalState, w: int, term_rows: int, now: float) -> List[str]:
        if modal.kind == "apps":
            return self._build_apps_modal(modal, w, term_rows)
        if modal.kind == "onedrive":
            return self._build_onedrive_modal(modal, w, now)
        if modal.kind == "prompt":
            return self._build_prompt_modal(modal, w, now)
        if modal.kind == "select":
            return self._build_select_modal(modal, w)
        if modal.kind == "confirm":
            return self._build_confirm_modal(modal, w)
        if modal.kind == "password":
            return self._build_password_modal(modal, w, now)
        if modal.kind == "labvpn":
            return self._build_labvpn_modal(modal, w, now)
        return [self.ce.paint(self.ce.p["fg"], modal.title)]

    def _build_apps_modal(self, modal: ModalState, w: int, term_rows: int) -> List[str]:
        ce = self.ce
        p = ce.p
        selected_count = sum(1 for a in modal.apps if a.selected)
        head_r = ce.paint(ce.accent_hex, f"{selected_count} selected", bold=True)
        head_l = ce.paint(p["fg"], modal.title, bold=True)
        gap = max(1, w - vis_len(head_l) - vis_len(head_r))
        lines: List[str] = [head_l + (" " * gap) + head_r]

        if modal.filter_active or modal.filter_text:
            f_icon = ce.paint(p["aqua"], "/")
            f_cur = ce.paint(p["aqua"], "▏") if modal.filter_active else ""
            lines.append(f"{f_icon} {ce.paint(p['fg'], modal.filter_text)}{f_cur}")
        elif modal.subtitle:
            lines.append(ce.paint(p["grey2"], truncate_vis(modal.subtitle, w)))
        lines.append(self._divider(w))

        rows = modal.app_rows
        view_h = max(6, min(20, term_rows - 12))
        if not rows:
            lines.append("")
            lines.append(ce.paint(p["grey"], "  No matching apps or tools."))
            for _ in range(view_h - 2):
                lines.append("")
        else:
            # Ensure cursor is inside visible window
            if modal.cursor < modal.scroll:
                modal.scroll = modal.cursor
            elif modal.cursor >= modal.scroll + view_h:
                modal.scroll = modal.cursor - view_h + 1
            # Keep category header above cursor visible when scrolling up
            if modal.scroll > 0 and rows[modal.scroll][0] == "app" and rows[modal.scroll - 1][0] == "cat":
                if modal.cursor == modal.scroll:
                    modal.scroll -= 1
            modal.scroll = max(0, min(modal.scroll, max(0, len(rows) - view_h)))
            window = rows[modal.scroll : modal.scroll + view_h]
            tok_w = 24 if w >= 72 else 20
            for r_idx, (kind, payload) in enumerate(window):
                actual_idx = modal.scroll + r_idx
                if kind == "cat":
                    lines.append(ce.paint(p["blue"], f"  {payload}", bold=True))
                    continue
                app = modal.apps[payload]
                is_cur = actual_idx == modal.cursor
                ptr = ce.paint(p["aqua"], "▸", bold=True) if is_cur else " "
                chk = ce.paint(p["green"], "◉") if app.selected else ce.paint(p["grey"], "◯")
                badge = ce.paint(p["grey"], "installed") if app.installed else ""
                tok_label = truncate_vis(app.token, tok_w)
                name_str = ce.paint(p["fg"], f"{tok_label:<{tok_w}}", bold=is_cur)
                desc_budget = max(8, w - (tok_w + 6) - (vis_len(badge) + 2 if badge else 0))
                # Show app description cleanly after token
                desc = truncate_vis(app.description, desc_budget)
                desc_painted = ce.paint(p["fg"] if is_cur else p["grey2"], desc)
                left_part = f"{ptr} {chk} {name_str} {desc_painted}"
                if badge:
                    g = max(1, w - vis_len(left_part) - vis_len(badge))
                    row_line = left_part + (" " * g) + badge
                else:
                    row_line = left_part
                if is_cur:
                    row_line = f"{ce.bg(p['bg1'])}{pad_vis(row_line, w)}\x1b[0m"
                lines.append(row_line)
            for _ in range(view_h - len(window)):
                lines.append("")

        lines.append(self._divider(w))
        if modal.filter_active:
            lines.append(
                f" {ce.paint(p['fg'], 'type')} {ce.paint(p['grey'], 'filter')}   ·   "
                f"{ce.paint(p['fg'], 'enter / esc')} {ce.paint(p['grey'], 'done filtering')}"
            )
        else:
            lines.append(
                f" {ce.paint(p['fg'], 'space')} {ce.paint(p['grey'], 'toggle')}   ·   "
                f"{ce.paint(p['fg'], 'a')} {ce.paint(p['grey'], 'all')}   ·   "
                f"{ce.paint(p['fg'], '/')} {ce.paint(p['grey'], 'filter')}   ·   "
                f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'install')}   ·   "
                f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'keep')}"
            )
        return lines

    def _build_onedrive_modal(self, modal: ModalState, w: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        spin = SPINNER_FRAMES[int(now * 10) % len(SPINNER_FRAMES)]
        lines: List[str] = [
            ce.paint(p["fg"], modal.title, bold=True),
            self._divider(w),
            "",
            f"  {ce.paint(p['fg'], 'OneDrive is opening. Finish its setup wizard:')}",
            "",
            f"    {ce.paint(p['aqua'], '•')} Sign in to your Microsoft account",
            f"    {ce.paint(p['aqua'], '•')} Wait until {ce.paint(p['fg'], modal.onedrive_ssh_dir, bold=True)} finishes syncing",
            f"    {ce.paint(p['aqua'], '•')} Optionally turn on Desktop & Documents backup",
            "",
        ]
        if modal.onedrive_folders:
            for folder in modal.onedrive_folders[:3]:
                pretty = folder.replace(str(Path.home()), "~", 1)
                lines.append(f"  {ce.paint(p['green'], '✓', bold=True)} {ce.paint(p['green'], truncate_vis(f'Detected: {pretty}', w - 6))}")
        else:
            lines.append(f"  {ce.paint(p['yellow'], spin)} {ce.paint(p['grey2'], 'Waiting for ~/Library/CloudStorage/OneDrive…')}")
        if modal.onedrive_notice:
            lines.append(f"  {ce.paint(p['yellow'], '!')} {ce.paint(p['yellow'], truncate_vis(modal.onedrive_notice, w - 6))}")
        lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'continue')}   ·   "
            f"{ce.paint(p['fg'], 's')} {ce.paint(p['grey'], 'skip (~/.ssh stays local)')}"
        )
        return lines

    def _build_prompt_modal(self, modal: ModalState, w: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        blink = int(now * 2) % 2 == 0
        lines: List[str] = [
            ce.paint(p["fg"], modal.title, bold=True),
        ]
        if modal.subtitle:
            lines.append(ce.paint(p["grey2"], truncate_vis(modal.subtitle, w)))
        lines.append(self._divider(w))
        lines.append("")
        for idx, fld in enumerate(modal.fields):
            active = idx == modal.field_idx
            lbl = ce.paint(p["fg"] if active else p["grey2"], fld["label"], bold=active)
            val = fld.get("value", "")
            caret = ce.paint(p["aqua"], "▏") if (active and blink) else (" " if active else "")
            box_bg = ce.bg(p["bg1"]) if active else ce.bg(p["bg_dim"])
            box_content = pad_vis(f" {ce.paint(p['fg'], truncate_vis(val, max(10, w - 8)))}{caret}", max(12, w - 4))
            lines.append(f"  {lbl}")
            lines.append(f"  {box_bg}{box_content}\x1b[0m")
            lines.append("")
        if modal.error:
            lines.append(f"  {ce.paint(p['red'], '✗ ' + truncate_vis(modal.error, w - 6))}")
            lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], 'tab / ↑↓')} {ce.paint(p['grey'], 'switch field')}   ·   "
            f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'submit')}"
        )
        return lines

    def _build_select_modal(self, modal: ModalState, w: int) -> List[str]:
        ce = self.ce
        p = ce.p
        lines: List[str] = [ce.paint(p["fg"], modal.title, bold=True)]
        if modal.subtitle:
            lines.append(ce.paint(p["grey2"], truncate_vis(modal.subtitle, w)))
        lines.append(self._divider(w))
        lines.append("")
        for idx, opt in enumerate(modal.options):
            is_cur = idx == modal.cursor
            ptr = ce.paint(p["aqua"], "▸", bold=True) if is_cur else " "
            dot = ce.paint(p["green"], "◉") if is_cur else ce.paint(p["grey"], "◯")
            row = f"{ptr} {dot} {ce.paint(p['fg'], truncate_vis(opt, w - 6), bold=is_cur)}"
            if is_cur:
                row = f"{ce.bg(p['bg1'])}{pad_vis(row, w)}\x1b[0m"
            lines.append(row)
        lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], '↑/↓')} {ce.paint(p['grey'], 'choose')}   ·   "
            f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'confirm')}"
        )
        return lines

    def _build_confirm_modal(self, modal: ModalState, w: int) -> List[str]:
        ce = self.ce
        p = ce.p
        lines: List[str] = [ce.paint(p["fg"], modal.title, bold=True)]
        if modal.subtitle:
            lines.append(ce.paint(p["grey2"], truncate_vis(modal.subtitle, w)))
        lines.append(self._divider(w))
        lines.append("")
        for item in modal.items[:10]:
            lines.append(f"  {ce.paint(p['yellow'], '•')} {ce.paint(p['fg'], truncate_vis(item, w - 6))}")
        if len(modal.items) > 10:
            lines.append(ce.paint(p["grey"], f"  … and {len(modal.items) - 10} more"))
        lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['green'], 'y')} {ce.paint(p['fg'], modal.confirm_label)}   ·   "
            f"{ce.paint(p['grey2'], 'n / esc')} {ce.paint(p['grey'], modal.cancel_label)}"
        )
        return lines

    def _build_password_modal(self, modal: ModalState, w: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        blink = int(now * 2) % 2 == 0
        lines: List[str] = [ce.paint(p["fg"], modal.title, bold=True)]
        if modal.subtitle:
            lines.append(ce.paint(p["grey2"], truncate_vis(modal.subtitle, w)))
        lines.append(ce.paint(p["grey"], truncate_vis("Stays in memory only — never written to disk or logs", w)))
        lines.append(self._divider(w))
        lines.append("")
        masked = "•" * len(modal.password_value)
        caret = ce.paint(p["aqua"], "▏") if (blink and not modal.password_validating) else " "
        box_bg = ce.bg(p["bg1"])
        box_content = pad_vis(f" {ce.paint(p['fg'], truncate_vis(masked, max(10, w - 8)))}{caret}", max(12, w - 4))
        lines.append(f"  {ce.paint(p['fg'], 'Password', bold=True)}")
        lines.append(f"  {box_bg}{box_content}\x1b[0m")
        lines.append("")
        if modal.password_validating:
            spin = SPINNER_FRAMES[int(now * 10) % len(SPINNER_FRAMES)]
            lines.append(f"  {ce.paint(p['aqua'], spin)} {ce.paint(p['grey2'], 'Verifying password…')}")
            lines.append("")
        elif modal.error:
            lines.append(f"  {ce.paint(p['red'], '✗ ' + truncate_vis(modal.error, w - 6))}")
            lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'confirm')}   ·   "
            f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'cancel')}"
        )
        return lines

    def _build_labvpn_modal(self, modal: ModalState, w: int, now: float) -> List[str]:
        ce = self.ce
        p = ce.p
        spin = SPINNER_FRAMES[int(now * 10) % len(SPINNER_FRAMES)]
        target = f"{modal.labvpn_host}:{modal.labvpn_port}" if modal.labvpn_host else "Seedvault"
        lines: List[str] = [
            ce.paint(p["fg"], modal.title, bold=True),
            self._divider(w),
            "",
            f"  {ce.paint(p['fg'], 'Lab VPN is opening in your menu bar (shield icon):')}",
            "",
            f"    {ce.paint(p['aqua'], '•')} Connect your Home Lab tunnel (or add your profile on a fresh Mac)",
            f"    {ce.paint(p['aqua'], '•')} Once connected, Seedvault becomes reachable automatically",
            "",
        ]
        if modal.labvpn_reachable:
            msg = truncate_vis(f"Seedvault reachable ({target})", w - 6)
            lines.append(f"  {ce.paint(p['green'], '✓', bold=True)} {ce.paint(p['green'], msg)}")
        else:
            msg = truncate_vis(f"Waiting for Seedvault ({target})…", w - 6)
            lines.append(f"  {ce.paint(p['yellow'], spin)} {ce.paint(p['grey2'], msg)}")
        lines.append("")
        lines.append(self._divider(w))
        lines.append(
            f" {ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'continue')}   ·   "
            f"{ce.paint(p['fg'], 's')} {ce.paint(p['grey'], 'skip Seedvault')}"
        )
        return lines


# ---------------------------------------------------------------------------
# Key Input Decoder
# ---------------------------------------------------------------------------


def read_key(fd: int) -> str:
    b = os.read(fd, 1)
    if not b:
        return ""
    if b == b"\x1b":
        # Check quickly if an escape sequence follows
        r, _, _ = select.select([fd], [], [], 0.03)
        if not r:
            return "ESC"
        seq = os.read(fd, 8)
        if seq.startswith(b"[A") or seq.startswith(b"OA"):
            return "UP"
        if seq.startswith(b"[B") or seq.startswith(b"OB"):
            return "DOWN"
        if seq.startswith(b"[C") or seq.startswith(b"OC"):
            return "RIGHT"
        if seq.startswith(b"[D") or seq.startswith(b"OD"):
            return "LEFT"
        if seq.startswith(b"[5~"):
            return "PGUP"
        if seq.startswith(b"[6~"):
            return "PGDN"
        if seq.startswith(b"[H"):
            return "HOME"
        if seq.startswith(b"[F"):
            return "END"
        return "ESC"
    if b in (b"\r", b"\n"):
        return "ENTER"
    if b == b"\t":
        return "TAB"
    if b in (b"\x7f", b"\x08"):
        return "BACKSPACE"
    if b == b"\x03":
        return "CTRL_C"
    if b == b" ":
        return "SPACE"
    if b[0] >= 0x80:
        need = 1 if b[0] < 0xE0 else (2 if b[0] < 0xF0 else 3)
        extra = os.read(fd, need)
        b += extra
    try:
        return b.decode("utf-8", errors="ignore")
    except UnicodeDecodeError:
        return ""


# ---------------------------------------------------------------------------
# Demo Runner (non-destructive simulation)
# ---------------------------------------------------------------------------


def run_demo_worker(
    dotfiles: Path,
    event_q: "queue.Queue[Dict[str, Any]]",
    reply_fn: Callable[[Dict[str, Any]], Dict[str, Any]],
    auto_demo: bool = False,
) -> None:
    def emit(ev: Dict[str, Any]) -> None:
        event_q.put(ev)

    def step(idx: int) -> None:
        emit({"type": "step", "index": idx, "title": DEFAULT_STEPS[idx]})

    def pause(sec: float) -> None:
        time.sleep(0.03 if auto_demo else sec)

    # 1. CLT & Homebrew
    step(0)
    emit({"type": "task_start", "name": "Checking Command Line Tools"})
    pause(0.35)
    emit({"type": "task_done", "name": "Checking Command Line Tools", "note": "installed"})
    emit({"type": "task_start", "name": "Checking Homebrew"})
    pause(0.3)
    emit({"type": "task_done", "name": "Checking Homebrew", "note": "/opt/homebrew/bin/brew"})

    # 2. OneDrive
    step(1)
    emit({"type": "task_start", "name": "OneDrive app"})
    pause(0.25)
    emit({"type": "task_done", "name": "OneDrive app", "note": "ready"})
    emit({"type": "task_start", "name": "Sync folder"})
    pause(0.25)
    emit({"type": "task_done", "name": "Sync folder", "note": "~/Library/CloudStorage/OneDrive"})

    # 3. Apps & CLI
    step(2)
    emit({"type": "task_start", "name": "Choosing apps & tools"})
    if auto_demo:
        chosen = ["ghostty", "obsidian", "hyperkey", "antigravity", "eza", "zoxide", "neovim", "lab-vpn"]
    else:
        reply = reply_fn({
            "type": "request_apps",
            "id": "demo-apps",
            "title": "Select Apps & Tools to Install",
            "subtitle": "Preview mode — nothing is installed in --demo",
        })
        chosen = reply.get("chosen", []) or ["ghostty", "obsidian", "hyperkey", "antigravity", "eza", "zoxide"]
    emit({"type": "task_done", "name": "Choosing apps & tools", "note": f"{len(chosen)} chosen"})

    catalog = parse_install_catalog(dotfiles)
    cli_tokens = {a.token for a in catalog if a.source == "cli"}
    app_tokens = {a.token for a in catalog if a.source == "apps"}
    chosen_cli = [tok for tok in chosen if tok in cli_tokens]
    chosen_apps = [tok for tok in chosen if tok in app_tokens]

    emit({"type": "task_start", "name": "CLI tools & fonts (Brewfile)"})
    for pkg in chosen_cli[:7]:
        emit({"type": "detail", "text": f"Using {pkg}"})
        pause(0.08)
    emit({"type": "task_done", "name": "CLI tools & fonts (Brewfile)", "note": "all present" if chosen_cli else "none selected"})

    if "lab-vpn" in chosen:
        emit({"type": "task_start", "name": "Lab VPN"})
        emit({"type": "detail", "text": "Verifying code signature of Lab VPN.app"})
        pause(0.35)
        emit({"type": "task_done", "name": "Lab VPN", "note": "~/Applications/Lab VPN.app"})

    if chosen_apps:
        emit({"type": "task_start", "name": f"Installing {len(chosen_apps)} selected apps"})
        for app in chosen_apps[:5]:
            emit({"type": "detail", "text": f"Checking {app}"})
            pause(0.18)
        emit({"type": "task_done", "name": f"Installing {len(chosen_apps)} selected apps", "note": "up to date"})

    # 4. Folders & Configs
    step(3)
    for task_name, detail in (
        ("XDG folders & ~/Developer", "Creating ~/.config, ~/.cache, ~/.local/share, ~/.local/state"),
        ("Symlinking dotfiles", "ghostty, zsh, starship, git, nvim, yazi, bat, eza"),
        ("App configs (Thor, Rectangle, VS Code)", "Preserving existing local preferences"),
        ("Neovim plugins (LazyVim)", "Syncing plugins headlessly"),
        ("Seedvault SMB share", f"smb://{os.environ.get('USER', 'user')}@10.150.10.12/Seedvault → /Volumes/Seedvault"),
    ):
        emit({"type": "task_start", "name": task_name})
        emit({"type": "detail", "text": detail})
        pause(0.32)
        emit({"type": "task_done", "name": task_name})

    # 5. SSH
    step(4)
    emit({"type": "task_start", "name": "~/.ssh → OneDrive/dot-ssh"})
    pause(0.25)
    emit({"type": "task_done", "name": "~/.ssh → OneDrive/dot-ssh", "note": "linked"})

    # 6. Git & GitHub
    step(5)
    emit({"type": "task_start", "name": "Git identity & SSH signing"})
    pause(0.3)
    emit({"type": "task_done", "name": "Git identity & SSH signing"})
    emit({"type": "task_start", "name": "GitHub CLI & SSH keys"})
    pause(0.3)
    emit({"type": "task_done", "name": "GitHub CLI & SSH keys"})

    # 7. macOS Settings
    step(6)
    emit({"type": "task_start", "name": "System preferences & Finder sidebar"})
    emit({"type": "detail", "text": "Dock, Trackpad, Keyboard shortcuts, Finder, Displays"})
    pause(0.45)
    emit({"type": "task_done", "name": "System preferences & Finder sidebar"})

    # 8. Debloat
    step(7)
    emit({"type": "task_start", "name": "Disable Siri, suggestions & telemetry"})
    pause(0.3)
    emit({"type": "task_done", "name": "Disable Siri, suggestions & telemetry", "note": "15 agents disabled"})

    # 9. Apple Apps
    step(8)
    emit({"type": "task_start", "name": "Scanning removable Apple apps"})
    pause(0.25)
    emit({"type": "task_done", "name": "Scanning removable Apple apps", "note": "none installed"})

    # 10. Theme
    step(9)
    emit({"type": "task_start", "name": "Choose theme & wallpaper"})
    emit({"type": "detail", "text": "Updating Ghostty, zsh, starship, Neovim, VS Code & wallpaper"})
    pause(0.4)
    emit({"type": "task_done", "name": "Choose theme & wallpaper", "note": "everforest-dark"})

    emit({
        "type": "finish",
        "backup": "",
        "reboot": True,
        "reboot_note": "Reboot recommended — restart your Mac to apply all macOS settings, shortcuts & agents.",
        "next": "Demo complete — run ./install.sh to run the live installer.",
    })


# ---------------------------------------------------------------------------
# Main TUI Controller
# ---------------------------------------------------------------------------


class InstallerTUI:
    def __init__(self, dotfiles: Path, demo: bool = False, auto_demo: bool = False, worker_args: Sequence[str] = ()) -> None:
        self.dotfiles = dotfiles
        self.demo = demo
        self.auto_demo = auto_demo
        self.worker_args = list(worker_args)

        theme_id, palette = load_palette(dotfiles)
        self.ce = ColorEngine(palette)
        self.renderer = ZenRenderer(self.ce)
        self.state = AppState(dotfiles=dotfiles, theme_id=theme_id, demo=demo)

        self.tty_fd: Optional[int] = None
        self.old_termios: Any = None
        self.in_alt_screen: bool = False

        self.event_q: "queue.Queue[Dict[str, Any]]" = queue.Queue()
        self.reply_lock = threading.Lock()
        self.pending_replies: Dict[str, Tuple[threading.Event, Dict[str, Any]]] = {}
        self.reply_write_fd: Optional[int] = None
        self.proc: Optional[subprocess.Popen[str]] = None

        self.cached_installed_casks: Optional[set[str]] = None
        self._cask_probe_had_brew: bool = False
        self._pending_pw_validation: Optional[Tuple[ModalState, str]] = None

        self._askpass_dir: Optional[Path] = None
        self._askpass_sock: Optional[socket.socket] = None
        self._askpass_script: Optional[Path] = None
        self._cached_sudo_pw: Optional[str] = None
        self._sudo_cancel_until: float = 0.0
        self._askpass_waiter: Optional[Tuple[threading.Event, Dict[str, Any]]] = None
        self._askpass_lock = threading.Lock()

    def _reload_theme(self) -> None:
        """Reload the active theme palette from state after an external TTY step."""
        theme_id, pal = load_palette(self.dotfiles)
        with self.state.lock:
            self.state.theme_id = theme_id
        self.ce = ColorEngine(pal, truecolor=self.ce.truecolor)
        self.renderer = ZenRenderer(self.ce)

    def _enter_screen(self) -> None:
        if self.tty_fd is None:
            return
        if self.old_termios is None:
            self.old_termios = termios.tcgetattr(self.tty_fd)
        tty.setcbreak(self.tty_fd)
        os.write(self.tty_fd, b"\x1b[?1049h\x1b[?25l\x1b[2J")
        self.in_alt_screen = True

    def _leave_screen(self) -> None:
        if self.tty_fd is None:
            return
        if self.in_alt_screen:
            try:
                os.write(self.tty_fd, b"\x1b[0m\x1b[?25h\x1b[?1049l")
            except OSError:
                pass
            self.in_alt_screen = False
        if self.old_termios is not None:
            try:
                termios.tcsetattr(self.tty_fd, termios.TCSADRAIN, self.old_termios)
            except termios.error:
                pass
            self.old_termios = None

    def _send_reply(self, req_id: str, payload: Dict[str, Any]) -> None:
        if self.demo:
            pair = self.pending_replies.get(req_id)
            if pair:
                ev, box = pair
                box.update(payload)
                ev.set()
            return
        if self.reply_write_fd is not None:
            line = json.dumps(payload) + "\n"
            with self.reply_lock:
                os.write(self.reply_write_fd, line.encode("utf-8"))

    def _demo_request_reply(self, req: Dict[str, Any]) -> Dict[str, Any]:
        req_id = str(req.get("id", "demo"))
        ev = threading.Event()
        box: Dict[str, Any] = {}
        self.pending_replies[req_id] = (ev, box)
        self.event_q.put(req)
        ev.wait()
        self.pending_replies.pop(req_id, None)
        return box

    def _open_modal_from_event(self, ev: Dict[str, Any]) -> None:
        kind = ev.get("type", "")
        req_id = str(ev.get("id", ""))
        if kind == "request_apps":
            apps = parse_install_catalog(self.dotfiles)
            state_dir = Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local" / "state"))) / "dotfiles"
            packages_file = state_dir / "packages"
            legacy_apps_file = state_dir / "apps"
            selected_tokens = default_selected_items(apps, packages_file, legacy_apps_file)
            installed = self.cached_installed_casks
            brew_now = _find_brew() is not None
            if installed is None or (not self._cask_probe_had_brew and brew_now):
                installed = probe_installed_casks([a.token for a in apps])
                self._cask_probe_had_brew = brew_now
                self.cached_installed_casks = installed
            for a in apps:
                a.installed = a.token in installed
                a.selected = a.token in selected_tokens
            rows = build_app_rows(apps, "")
            first_app = next((i for i, (rk, _) in enumerate(rows) if rk == "app"), 0)
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="apps",
                    req_id=req_id,
                    title=str(ev.get("title", "Choose Apps & Tools to Install")),
                    subtitle=str(ev.get("subtitle", "Saved choices are remembered for dots-sync")),
                    apps=apps,
                    app_rows=rows,
                    cursor=first_app,
                )
        elif kind == "request_onedrive":
            ssh_dir = str(ev.get("ssh_dir", "dot-ssh"))
            folders = sorted(glob.glob(str(Path.home() / "Library" / "CloudStorage" / "OneDrive*")))
            folders = [f for f in folders if os.path.isdir(f)]
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="onedrive",
                    req_id=req_id,
                    title=str(ev.get("title", "OneDrive Setup")),
                    onedrive_folders=folders,
                    onedrive_ssh_dir=ssh_dir,
                    onedrive_last_poll=time.monotonic(),
                )
        elif kind == "request_prompt":
            fields = [
                {"key": str(f.get("key", f"f{i}")), "label": str(f.get("label", "")), "value": str(f.get("default", ""))}
                for i, f in enumerate(ev.get("fields", []))
            ]
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="prompt",
                    req_id=req_id,
                    title=str(ev.get("title", "Input Required")),
                    subtitle=str(ev.get("subtitle", "")),
                    fields=fields,
                    field_idx=0,
                )
        elif kind == "request_select":
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="select",
                    req_id=req_id,
                    title=str(ev.get("title", "Choose an option")),
                    subtitle=str(ev.get("subtitle", "")),
                    options=[str(x) for x in ev.get("options", [])],
                    cursor=0,
                )
        elif kind == "request_confirm":
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="confirm",
                    req_id=req_id,
                    title=str(ev.get("title", "Confirm")),
                    subtitle=str(ev.get("subtitle", "")),
                    items=[str(x) for x in ev.get("items", [])],
                    confirm_label=str(ev.get("confirm_label", "Confirm")),
                    cancel_label=str(ev.get("cancel_label", "Keep")),
                )
        elif kind == "request_labvpn":
            host = str(ev.get("host", "10.150.10.12"))
            port = int(ev.get("port", 445))
            with self.state.lock:
                self.state.show_logs = False
                self.state.modal = ModalState(
                    kind="labvpn",
                    req_id=req_id,
                    title=str(ev.get("title", "Lab VPN")),
                    labvpn_host=host,
                    labvpn_port=port,
                    labvpn_last_poll=0.0,
                )
            self._probe_labvpn_async(host, port)

    def _handle_key(self, key: str) -> bool:
        """Handle a keypress. Returns True if TUI should exit."""
        pending_pw: Optional[Tuple[ModalState, str]] = None
        should_exit = False
        with self.state.lock:
            modal = self.state.modal
            if modal is not None:
                self._pending_pw_validation = None
                should_exit = self._handle_modal_key(modal, key)
                pending_pw = self._pending_pw_validation
                self._pending_pw_validation = None
            elif self.state.show_logs:
                if key in ("l", "L", "ESC", "q", "Q"):
                    self.state.show_logs = False
                elif key in ("UP", "k"):
                    self.state.log_follow = False
                    self.state.log_scroll = max(0, self.state.log_scroll - 1)
                elif key in ("DOWN", "j"):
                    self.state.log_follow = False
                    self.state.log_scroll += 1
                elif key == "PGUP":
                    self.state.log_follow = False
                    self.state.log_scroll = max(0, self.state.log_scroll - 10)
                elif key == "PGDN":
                    self.state.log_follow = False
                    self.state.log_scroll += 10
                elif key == "g":
                    self.state.log_follow = False
                    self.state.log_scroll = 0
                elif key == "G":
                    self.state.log_follow = True
                return False
            elif key in ("l", "L"):
                self.state.show_logs = True
                self.state.log_follow = True
                return False
            elif self.state.finished and key in ("ENTER", "ESC", "q", "Q", " "):
                return True
            elif key in ("q", "Q", "CTRL_C"):
                self.state.quit_requested = True
                return True

        if pending_pw is not None:
            self._run_password_validation(*pending_pw)
        return should_exit

    def _handle_modal_key(self, modal: ModalState, key: str) -> bool:
        if key == "CTRL_C":
            if modal.kind == "password":
                modal.password_validating = False
                modal.password_value = ""
            self.state.quit_requested = True
            return True

        if modal.kind == "apps":
            if modal.filter_active:
                if key in ("ESC", "ENTER"):
                    modal.filter_active = False
                elif key == "BACKSPACE":
                    modal.filter_text = modal.filter_text[:-1]
                    modal.app_rows = build_app_rows(modal.apps, modal.filter_text)
                    modal.cursor = next((i for i, (rk, _) in enumerate(modal.app_rows) if rk == "app"), 0)
                else:
                    ch = " " if key == "SPACE" else key
                    if len(ch) == 1 and ch.isprintable():
                        modal.filter_text += ch
                        modal.app_rows = build_app_rows(modal.apps, modal.filter_text)
                        modal.cursor = next((i for i, (rk, _) in enumerate(modal.app_rows) if rk == "app"), 0)
                return False

            app_indices = [i for i, (rk, _) in enumerate(modal.app_rows) if rk == "app"]
            if key in ("UP", "k") and app_indices:
                pos = app_indices.index(modal.cursor) if modal.cursor in app_indices else 0
                modal.cursor = app_indices[(pos - 1) % len(app_indices)]
            elif key in ("DOWN", "j") and app_indices:
                pos = app_indices.index(modal.cursor) if modal.cursor in app_indices else -1
                modal.cursor = app_indices[(pos + 1) % len(app_indices)]
            elif key == "SPACE" and modal.cursor in app_indices:
                app_idx = modal.app_rows[modal.cursor][1]
                modal.apps[app_idx].selected = not modal.apps[app_idx].selected
                pos = app_indices.index(modal.cursor)
                if pos + 1 < len(app_indices):
                    modal.cursor = app_indices[pos + 1]
            elif key in ("a", "A") and app_indices:
                visible_apps = [modal.apps[modal.app_rows[i][1]] for i in app_indices]
                target = not all(a.selected for a in visible_apps)
                for a in visible_apps:
                    a.selected = target
            elif key == "/":
                modal.filter_active = True
            elif key == "ENTER":
                chosen = [a.token for a in modal.apps if a.selected]
                self.state.modal = None
                self._send_reply(modal.req_id, {"cancelled": False, "chosen": chosen})
            elif key == "ESC":
                self.state.modal = None
                self._send_reply(modal.req_id, {"cancelled": True, "chosen": []})
            return False

        if modal.kind == "onedrive":
            if key in ("s", "S", "ESC"):
                self.state.modal = None
                self._send_reply(modal.req_id, {"action": "skip"})
            elif key == "ENTER":
                folders = sorted(glob.glob(str(Path.home() / "Library" / "CloudStorage" / "OneDrive*")))
                folders = [f for f in folders if os.path.isdir(f)]
                modal.onedrive_folders = folders
                if folders:
                    self.state.modal = None
                    self._send_reply(modal.req_id, {"action": "continue", "folders": folders})
                else:
                    modal.onedrive_notice = "No OneDrive folder found in ~/Library/CloudStorage yet; wait a moment or press s to skip."
            return False

        if modal.kind == "prompt":
            fld = modal.fields[modal.field_idx]
            if key in ("TAB", "DOWN") and len(modal.fields) > 1:
                modal.field_idx = (modal.field_idx + 1) % len(modal.fields)
                modal.error = ""
            elif key == "UP" and len(modal.fields) > 1:
                modal.field_idx = (modal.field_idx - 1) % len(modal.fields)
                modal.error = ""
            elif key == "BACKSPACE":
                fld["value"] = fld["value"][:-1]
                modal.error = ""
            elif key == "ENTER":
                if modal.field_idx < len(modal.fields) - 1:
                    modal.field_idx += 1
                else:
                    empty = [f["label"] for f in modal.fields if not f["value"].strip()]
                    if empty:
                        modal.error = f"Required: {empty[0]}"
                    else:
                        values = {f["key"]: f["value"].strip() for f in modal.fields}
                        self.state.modal = None
                        self._send_reply(modal.req_id, {"cancelled": False, "values": values})
            elif key == "ESC":
                self.state.modal = None
                self._send_reply(modal.req_id, {"cancelled": True, "values": {}})
            else:
                ch = " " if key == "SPACE" else key
                if len(ch) == 1 and ch.isprintable():
                    fld["value"] += ch
                    modal.error = ""
            return False

        if modal.kind == "select":
            if key in ("UP", "k") and modal.options:
                modal.cursor = (modal.cursor - 1) % len(modal.options)
            elif key in ("DOWN", "j") and modal.options:
                modal.cursor = (modal.cursor + 1) % len(modal.options)
            elif key == "ENTER":
                self.state.modal = None
                self._send_reply(modal.req_id, {"index": modal.cursor, "value": modal.options[modal.cursor]})
            elif key == "ESC":
                self.state.modal = None
                self._send_reply(modal.req_id, {"index": 0, "value": modal.options[0] if modal.options else ""})
            return False

        if modal.kind == "confirm":
            if key in ("y", "Y", "ENTER"):
                self.state.modal = None
                self._send_reply(modal.req_id, {"confirmed": True})
            elif key in ("n", "N", "ESC"):
                self.state.modal = None
                self._send_reply(modal.req_id, {"confirmed": False})
            return False

        if modal.kind == "password":
            if key == "ESC":
                self._sudo_cancel_until = time.monotonic() + 5.0
                modal.password_validating = False
                modal.password_value = ""
                self.state.modal = None
                waiter = self._askpass_waiter
                if waiter is not None:
                    ev, box = waiter
                    box.clear()
                    box["ok"] = False
                    ev.set()
            elif modal.password_validating:
                return False
            elif key == "BACKSPACE":
                modal.password_value = modal.password_value[:-1]
                modal.error = ""
            elif key == "ENTER":
                pw = modal.password_value
                if not pw:
                    modal.error = "Password cannot be empty"
                else:
                    modal.error = ""
                    modal.password_validating = True
                    self._pending_pw_validation = (modal, pw)
            else:
                ch = " " if key == "SPACE" else key
                if len(ch) == 1 and ch.isprintable():
                    modal.password_value += ch
                    modal.error = ""
            return False

        if modal.kind == "labvpn":
            if key in ("s", "S", "ESC"):
                self.state.modal = None
                self._send_reply(modal.req_id, {"action": "skip"})
            elif key == "ENTER":
                self.state.modal = None
                self._send_reply(modal.req_id, {"action": "continue", "reachable": modal.labvpn_reachable})
            return False

        return False

    def _apply_password_validation_result(self, modal: ModalState, pw: str, ok: bool) -> None:
        with self.state.lock:
            if self.state.quit_requested or self.state.modal is not modal or not modal.password_validating:
                return
            modal.password_validating = False
            if ok:
                self._cached_sudo_pw = pw
                modal.password_value = ""
                self.state.modal = None
                waiter = self._askpass_waiter
                if waiter is not None:
                    ev, box = waiter
                    box.clear()
                    box["ok"] = True
                    box["password"] = pw
                    ev.set()
            else:
                modal.password_value = ""
                modal.error = "Incorrect password — try again"

    def _run_password_validation(self, modal: ModalState, pw: str) -> None:
        def job() -> None:
            try:
                ok = self._validate_sudo_password(pw)
            except Exception:
                ok = False
            self._apply_password_validation_result(modal, pw, ok)

        if self.tty_fd is None:
            job()
        else:
            threading.Thread(target=job, daemon=True).start()

    def _validate_sudo_password(self, pw: str) -> bool:
        try:
            res = subprocess.run(
                ["/usr/bin/sudo", "-k", "-S", "-v"],
                input=pw + "\n",
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                text=True,
                timeout=5,
                check=False,
            )
            return res.returncode == 0
        except (OSError, subprocess.SubprocessError):
            return False

    def _probe_labvpn_async(self, host: str, port: int) -> None:
        if not host:
            return
        with self.state.lock:
            modal = self.state.modal
            if modal is None or modal.kind != "labvpn" or modal.labvpn_probing:
                return
            modal.labvpn_probing = True
            modal.labvpn_last_poll = time.monotonic()

        def job() -> None:
            ok_conn = False
            try:
                with socket.create_connection((host, port), timeout=1.5):
                    ok_conn = True
            except OSError:
                ok_conn = False
            with self.state.lock:
                cur = self.state.modal
                if cur is not None and cur.kind == "labvpn":
                    cur.labvpn_reachable = ok_conn
                    cur.labvpn_probing = False

        threading.Thread(target=job, daemon=True).start()

    def _start_askpass_server(self) -> None:
        if self._askpass_sock is not None:
            return
        tmp_dir = Path(tempfile.mkdtemp(prefix="dotfiles-askpass-"))
        os.chmod(tmp_dir, 0o700)
        sock_path = tmp_dir / "askpass.sock"
        script_path = tmp_dir / "askpass.py"

        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        os.chmod(sock_path, 0o600)
        srv.listen(4)

        client_src = (
            f"#!{sys.executable} -B\n"
            "import json, socket, sys\n"
            f"sock_path = {str(sock_path)!r}\n"
            "prompt = ' '.join(sys.argv[1:]).strip()\n"
            "s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)\n"
            "try:\n"
            "    s.connect(sock_path)\n"
            "    s.sendall((json.dumps({'prompt': prompt}) + '\\n').encode('utf-8'))\n"
            "    chunks = []\n"
            "    while True:\n"
            "        data = s.recv(4096)\n"
            "        if not data:\n"
            "            break\n"
            "        chunks.append(data)\n"
            "        if b'\\n' in data:\n"
            "            break\n"
            "    resp = json.loads(b''.join(chunks).decode('utf-8'))\n"
            "finally:\n"
            "    s.close()\n"
            "if resp.get('ok'):\n"
            "    sys.stdout.write(resp.get('password', '') + '\\n')\n"
            "    sys.exit(0)\n"
            "sys.exit(1)\n"
        )
        script_path.write_text(client_src, encoding="utf-8")
        os.chmod(script_path, 0o700)

        self._askpass_dir = tmp_dir
        self._askpass_sock = srv
        self._askpass_script = script_path

        def serve() -> None:
            while True:
                try:
                    conn, _ = srv.accept()
                except OSError:
                    break
                with conn:
                    with self._askpass_lock:
                        try:
                            raw = conn.recv(4096).decode("utf-8", errors="ignore").strip()
                            req = json.loads(raw) if raw else {}
                        except (OSError, json.JSONDecodeError):
                            req = {}
                        prompt = str(req.get("prompt", "")).strip()

                        if self._cached_sudo_pw is not None:
                            resp: Dict[str, Any] = {"ok": True, "password": self._cached_sudo_pw}
                        elif time.monotonic() < self._sudo_cancel_until:
                            resp = {"ok": False}
                        else:
                            with self.state.lock:
                                suspended = self.state.tty_suspended
                            if suspended:
                                resp = {"ok": False}
                            else:
                                ev = threading.Event()
                                box: Dict[str, Any] = {}
                                self._askpass_waiter = (ev, box)
                                self.event_q.put({"type": "_request_sudo_password", "prompt": prompt})
                                ev.wait(timeout=300)
                                self._askpass_waiter = None
                                if box.get("ok"):
                                    resp = {"ok": True, "password": str(box.get("password", ""))}
                                else:
                                    resp = {"ok": False}

                        try:
                            conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))
                        except OSError:
                            pass

        threading.Thread(target=serve, daemon=True).start()

    def _stop_askpass_server(self) -> None:
        self._cached_sudo_pw = None
        waiter = self._askpass_waiter
        if waiter is not None:
            ev, box = waiter
            box.clear()
            box["ok"] = False
            ev.set()
            self._askpass_waiter = None
        if self._askpass_sock is not None:
            try:
                self._askpass_sock.close()
            except OSError:
                pass
            self._askpass_sock = None
        if self._askpass_dir is not None:
            shutil.rmtree(self._askpass_dir, ignore_errors=True)
            self._askpass_dir = None
        self._askpass_script = None

    def _start_background_cask_probe(self) -> None:
        def job() -> None:
            apps = parse_install_catalog(self.dotfiles)
            had_brew = _find_brew() is not None
            probed = probe_installed_casks([a.token for a in apps])
            if self.cached_installed_casks is None or (had_brew and not self._cask_probe_had_brew):
                self._cask_probe_had_brew = had_brew
                self.cached_installed_casks = probed

        threading.Thread(target=job, daemon=True).start()

    def _start_worker(self) -> None:
        if self.demo:
            threading.Thread(
                target=run_demo_worker,
                args=(self.dotfiles, self.event_q, self._demo_request_reply, self.auto_demo),
                daemon=True,
            ).start()
            return

        ev_r, ev_w = os.pipe()
        rp_r, rp_w = os.pipe()
        os.set_inheritable(ev_w, True)
        os.set_inheritable(rp_r, True)
        self.reply_write_fd = rp_w

        env = dict(os.environ)
        env["DOTFILES_EVENT_FD"] = str(ev_w)
        env["DOTFILES_REPLY_FD"] = str(rp_r)
        if self._askpass_script is not None:
            env["SUDO_ASKPASS"] = str(self._askpass_script)
            env["DOTFILES_TUI_ASKPASS"] = "1"

        cmd = ["bash", str(self.dotfiles / "install.sh"), "--worker", *self.worker_args]
        self.proc = subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            pass_fds=(ev_w, rp_r),
            env=env,
            text=True,
            bufsize=1,
        )
        os.close(ev_w)
        os.close(rp_r)

        def read_events() -> None:
            with os.fdopen(ev_r, "r", encoding="utf-8", errors="replace") as f:
                for raw in f:
                    raw = raw.strip()
                    if not raw:
                        continue
                    try:
                        ev = json.loads(raw)
                        self.event_q.put(ev)
                    except json.JSONDecodeError:
                        self.event_q.put({"type": "log", "level": "raw", "msg": raw})

        def read_stdout() -> None:
            assert self.proc is not None and self.proc.stdout is not None
            for raw in self.proc.stdout:
                line = raw.rstrip("\r\n")
                self.event_q.put({"type": "log", "level": "raw", "msg": line})
                detail = extract_live_detail(line)
                if detail:
                    self.event_q.put({"type": "detail", "text": detail})
            rc = self.proc.wait()
            self.event_q.put({"type": "_worker_exit", "rc": rc})

        threading.Thread(target=read_events, daemon=True).start()
        threading.Thread(target=read_stdout, daemon=True).start()

    def run(self) -> int:
        # Use stdio directly when both stdin and stdout are TTYs (supports PTYs cleanly);
        # fall back to /dev/tty if stdin/stdout were redirected.
        self._owns_tty_fd = False
        if sys.stdin.isatty() and sys.stdout.isatty():
            self.tty_fd = sys.stdout.fileno()
            self._in_fd = sys.stdin.fileno()
        else:
            try:
                self.tty_fd = os.open("/dev/tty", os.O_RDWR)
                self._in_fd = self.tty_fd
                self._owns_tty_fd = True
            except OSError:
                self.tty_fd = sys.stdout.fileno()
                self._in_fd = sys.stdin.fileno()

        if not self.demo:
            log_path = (
                Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local" / "state")))
                / "dotfiles"
                / "last-install.log"
            )
            try:
                log_path.parent.mkdir(parents=True, exist_ok=True)
                fh = log_path.open("w", encoding="utf-8")
                fh.write(f"dotfiles install log — {time.strftime('%Y-%m-%d %H:%M:%S')}\n")
                fh.flush()
                with self.state.lock:
                    self.state.log_file = fh
                    self.state.log_path = log_path
            except OSError:
                pass

        if not self.demo:
            self._start_askpass_server()
        self._start_background_cask_probe()
        self._start_worker()

        resized = {"flag": False}
        resumed = {"flag": False}

        def on_winch(_sig: int, _frame: Any) -> None:
            resized["flag"] = True

        def on_tstp(_sig: int, _frame: Any) -> None:
            if not self.state.tty_suspended:
                self._leave_screen()
            signal.signal(signal.SIGTSTP, signal.SIG_DFL)
            os.kill(os.getpid(), signal.SIGTSTP)

        def on_cont(_sig: int, _frame: Any) -> None:
            signal.signal(signal.SIGTSTP, on_tstp)
            resumed["flag"] = True

        prev_winch = signal.signal(signal.SIGWINCH, on_winch)
        prev_tstp = signal.signal(signal.SIGTSTP, on_tstp)
        prev_cont = signal.signal(signal.SIGCONT, on_cont)
        try:
            self._enter_screen()
            auto_exit_at: Optional[float] = None

            while True:
                now = time.monotonic()

                # Drain worker events
                while True:
                    try:
                        ev = self.event_q.get_nowait()
                    except queue.Empty:
                        break
                    etype = ev.get("type", "")
                    if etype == "_worker_exit":
                        rc = int(ev.get("rc", 0))
                        with self.state.lock:
                            if not self.state.finished:
                                if rc == 0:
                                    self.state.handle_event({"type": "finish"})
                                else:
                                    self.state.handle_event({"type": "fail", "msg": f"Installer exited with code {rc}"})
                    elif etype == "tty_suspend":
                        reason = str(ev.get("reason", "Interactive step"))
                        with self.state.lock:
                            self.state.tty_suspended = True
                        self._leave_screen()
                        if self.tty_fd is not None:
                            msg = f"\n── {reason} ──\n"
                            os.write(self.tty_fd, msg.encode("utf-8"))
                        self._send_reply("", {"ok": True})
                    elif etype == "tty_resume":
                        self._reload_theme()
                        self._enter_screen()
                        with self.state.lock:
                            self.state.tty_suspended = False
                        self._send_reply("", {"ok": True})
                    elif etype == "_request_sudo_password":
                        prompt_text = str(ev.get("prompt", "")).strip()
                        with self.state.lock:
                            if self.state.tty_suspended:
                                waiter = self._askpass_waiter
                                if waiter is not None:
                                    w_ev, w_box = waiter
                                    w_box.clear()
                                    w_box["ok"] = False
                                    w_ev.set()
                            else:
                                self.state.show_logs = False
                                self.state.modal = ModalState(
                                    kind="password",
                                    req_id="sudo",
                                    title="Administrator Password",
                                    subtitle=prompt_text or "Required for macOS administrator actions",
                                )
                    elif etype in ("request_apps", "request_onedrive", "request_labvpn", "request_prompt", "request_select", "request_confirm"):
                        self._open_modal_from_event(ev)
                    else:
                        with self.state.lock:
                            self.state.handle_event(ev)

                # Poll OneDrive folder / Lab VPN reachability while their modals are open
                labvpn_probe_target: Optional[Tuple[str, int]] = None
                with self.state.lock:
                    modal = self.state.modal
                    if modal is not None and modal.kind == "onedrive" and (now - modal.onedrive_last_poll) >= 1.0:
                        modal.onedrive_last_poll = now
                        folders = sorted(glob.glob(str(Path.home() / "Library" / "CloudStorage" / "OneDrive*")))
                        modal.onedrive_folders = [f for f in folders if os.path.isdir(f)]
                    elif (
                        modal is not None
                        and modal.kind == "labvpn"
                        and not modal.labvpn_probing
                        and (now - modal.labvpn_last_poll) >= 1.5
                    ):
                        labvpn_probe_target = (modal.labvpn_host, modal.labvpn_port)

                    finished = self.state.finished
                    suspended = self.state.tty_suspended

                if labvpn_probe_target is not None:
                    self._probe_labvpn_async(*labvpn_probe_target)

                if resumed["flag"]:
                    resumed["flag"] = False
                    if not suspended:
                        self._enter_screen()

                if self.auto_demo and finished:
                    if auto_exit_at is None:
                        auto_exit_at = now + 0.55
                    elif now >= auto_exit_at and self.state.display_progress >= 0.999:
                        break

                if not suspended:
                    sz = shutil.get_terminal_size((100, 32))
                    frame = self.renderer.render(self.state, sz.columns, sz.lines, now)
                    if self.tty_fd is not None:
                        os.write(self.tty_fd, frame.encode("utf-8"))

                # Wait up to 50ms (~20 FPS) for keypress
                if not suspended and self._in_fd is not None:
                    r, _, _ = select.select([self._in_fd], [], [], 0.05)
                    if r:
                        key = read_key(self._in_fd)
                        if key and self._handle_key(key):
                            break
                else:
                    time.sleep(0.05)

                if resized["flag"]:
                    resized["flag"] = False

        finally:
            signal.signal(signal.SIGWINCH, prev_winch)
            signal.signal(signal.SIGTSTP, prev_tstp)
            signal.signal(signal.SIGCONT, prev_cont)
            self._leave_screen()
            if self._owns_tty_fd and self.tty_fd is not None:
                try:
                    os.close(self.tty_fd)
                except OSError:
                    pass
            if self.reply_write_fd is not None:
                try:
                    os.close(self.reply_write_fd)
                except OSError:
                    pass
            if self.proc is not None and self.proc.poll() is None:
                _terminate_process_tree(self.proc)
            self._stop_askpass_server()
            with self.state.lock:
                if self.state.log_file is not None:
                    try:
                        self.state.log_file.close()
                    except OSError:
                        pass
                    self.state.log_file = None

        self._print_post_summary()
        return 1 if (self.state.failed or self.state.quit_requested and not self.state.finished) else 0

    def _print_post_summary(self) -> None:
        ce = self.ce
        p = ce.p
        with self.state.lock:
            done_n = sum(1 for s in self.state.steps if s.status == "done")
            warn_n = sum(1 for s in self.state.steps if s.status == "warn")
            skip_n = sum(1 for s in self.state.steps if s.status == "skip")
            warnings_list = list(self.state.warnings_list)
            log_path = self.state.log_path
            pretty_log = ""
            if log_path is not None:
                home_str = str(Path.home())
                s_log = str(log_path)
                pretty_log = "~" + s_log[len(home_str):] if s_log.startswith(home_str) else s_log
            if self.state.quit_requested and not self.state.finished:
                print(ce.paint(p["yellow"], "Installer cancelled."))
                if pretty_log:
                    print(ce.paint(p["grey2"], f"  Log: {pretty_log}"))
                return
            if self.state.failed:
                print(ce.paint(p["red"], f"✗ {self.state.fail_message}", bold=True))
                if pretty_log:
                    print(ce.paint(p["grey2"], f"  Log: {pretty_log}"))
                return
            print(
                ce.paint(p["green"], "✓ dotfiles", bold=True)
                + ce.paint(p["grey2"], f"  {done_n} done · {warn_n} warned · {skip_n} skipped")
            )
            if warnings_list:
                print(ce.paint(p["yellow"], "  Warnings:", bold=True))
                for step_title, msg in warnings_list:
                    print(ce.paint(p["yellow"], f"    ! [{step_title}] ") + ce.paint(p["grey2"], msg))
            if pretty_log:
                print(ce.paint(p["grey2"], f"  Log: {pretty_log}"))
            if self.state.backup_path:
                print(ce.paint(p["grey2"], f"  Backup: {self.state.backup_path}"))
            print(ce.paint(p["grey2"], "  macOS Permissions (System Settings > Privacy & Security):"))
            print(ce.paint(p["grey2"], "    · Full Disk Access: Terminal / Ghostty (Accessibility settings) and /bin/bash (Second Brain backup agent)"))
            print(ce.paint(p["grey2"], "    · Accessibility: Hyperkey, Rectangle, BetterCmdTab"))
            print(ce.paint(p["grey2"], "    · Automation -> System Events: Terminal / Ghostty (Login Items & theme dark mode)"))
            if self.state.reboot_note:
                print(ce.paint(p["yellow"], f"  ↻ {self.state.reboot_note}", bold=True))
            print(ce.paint(p["grey2"], f"  {self.state.next_hint} Run `dots-doctor` anytime to verify setup."))


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main() -> int:
    parser = argparse.ArgumentParser(description="Zen-mode dotfiles installer TUI")
    parser.add_argument("--dotfiles", default=str(Path(__file__).resolve().parent.parent))
    parser.add_argument("--demo", action="store_true", help="Run a non-destructive animated demo")
    parser.add_argument("--demo-auto", action="store_true", help="Run demo automatically and exit (for testing)")
    args, unknown = parser.parse_known_args()

    dotfiles = Path(args.dotfiles).resolve()
    tui = InstallerTUI(
        dotfiles=dotfiles,
        demo=args.demo or args.demo_auto,
        auto_demo=args.demo_auto,
        worker_args=unknown,
    )
    return tui.run()


if __name__ == "__main__":
    sys.exit(main())
