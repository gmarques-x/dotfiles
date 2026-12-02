#!/usr/bin/env python3
"""Zen-mode full-screen Theme & Wallpaper switcher TUI.

Zero external dependencies (Python 3.9+ stdlib only).
Interactive theme & wallpaper browser with live-retheming preview,
ImageMagick half-block wallpaper art, `--select-once` onboarding mode,
and `--auto-demo` headless PTY verification mode.
"""

from __future__ import annotations

import argparse
import dataclasses
import math
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import termios
import threading
import time
import tty
import unicodedata
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple


# ---------------------------------------------------------------------------
# Constants & ANSI / Unicode width helpers
# ---------------------------------------------------------------------------

ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]")

SPINNER_FRAMES = ("⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏")

DEFAULT_THEME_ID = "everforest-dark"

DEFAULT_PALETTE: Dict[str, str] = {
    "id": DEFAULT_THEME_ID,
    "name": "Everforest Dark",
    "mode": "dark",
    "accent": "green",
    "ghostty": "everforest-dark-medium",
    "bat": "everforest",
    "yazi": "Chromium-3-Oxide/everforest-medium",
    "nvim_colorscheme": "everforest",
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
    "diff_del": "#4c3743",
    "diff_add": "#3c4841",
}

THEME_KEYS = (
    "name",
    "mode",
    "accent",
    "ghostty",
    "bat",
    "yazi",
    "nvim_colorscheme",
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
    "diff_del",
    "diff_add",
)

HEX_COLOR_RE = re.compile(r"^#[0-9a-fA-F]{6}$")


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
    return sum(char_width(ch) for ch in strip_ansi(text))


def truncate_vis(text: str, max_w: int, ellipsis: str = "…", reset_seq: str = "\x1b[0m") -> str:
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
    if has_ansi and reset_seq:
        out.append(reset_seq)
    out.append(ellipsis)
    return "".join(out)


def pad_vis(text: str, width: int, align: str = "left", reset_seq: str = "\x1b[0m") -> str:
    cur = vis_len(text)
    if cur >= width:
        return truncate_vis(text, width, reset_seq=reset_seq)
    gap = width - cur
    if align == "right":
        return (" " * gap) + text
    if align == "center":
        left = gap // 2
        return (" " * left) + text + (" " * (gap - left))
    return text + (" " * gap)


# ---------------------------------------------------------------------------
# Color & Theme Engine
# ---------------------------------------------------------------------------


def parse_hex(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return (200, 200, 200)
    try:
        return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))
    except ValueError:
        return (200, 200, 200)


def mix_hex(a: str, b: str, t: float) -> str:
    t = max(0.0, min(1.0, t))
    ar, ag, ab = parse_hex(a)
    br, bg, bb = parse_hex(b)
    r = int(round(ar + (br - ar) * t))
    g = int(round(ag + (bg - ag) * t))
    bl = int(round(ab + (bb - ab) * t))
    return f"#{r:02x}{g:02x}{bl:02x}"


def rgb_to_256(r: int, g: int, b: int) -> int:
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


def resolve_accent_hex(palette: Dict[str, str]) -> str:
    accent_key = palette.get("accent", "blue")
    mapping = {
        "red": palette.get("red", DEFAULT_PALETTE["red"]),
        "orange": palette.get("orange", DEFAULT_PALETTE["orange"]),
        "yellow": palette.get("yellow", DEFAULT_PALETTE["yellow"]),
        "green": palette.get("green", DEFAULT_PALETTE["green"]),
        "aqua": palette.get("aqua", DEFAULT_PALETTE["aqua"]),
        "blue": palette.get("blue", DEFAULT_PALETTE["blue"]),
        "purple": palette.get("purple", DEFAULT_PALETTE["purple"]),
        "pink": palette.get("red", DEFAULT_PALETTE["red"]),
        "graphite": palette.get("grey", DEFAULT_PALETTE["grey"]),
    }
    return mapping.get(accent_key, palette.get("blue", DEFAULT_PALETTE["blue"]))


class ColorEngine:
    def __init__(self, palette: Dict[str, str], truecolor: Optional[bool] = None) -> None:
        self.p = dict(DEFAULT_PALETTE)
        self.p.update(palette)
        self.truecolor = detect_truecolor() if truecolor is None else truecolor
        self.accent_hex = resolve_accent_hex(self.p)
        self.on_accent_hex = self.p["bg_dim"] if self.p.get("mode") == "dark" else self.p["bg"]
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

    def fg_rgb(self, r: int, g: int, b: int) -> str:
        if self.truecolor:
            return f"\x1b[38;2;{r};{g};{b}m"
        return f"\x1b[38;5;{rgb_to_256(r, g, b)}m"

    def bg_rgb(self, r: int, g: int, b: int) -> str:
        if self.truecolor:
            return f"\x1b[48;2;{r};{g};{b}m"
        return f"\x1b[48;5;{rgb_to_256(r, g, b)}m"

    def paint(self, hex_color: str, text: str, bold: bool = False, dim: bool = False) -> str:
        """Paint foreground only, preserving any active card/row background."""
        mods = ""
        if bold:
            mods += "\x1b[1m"
        if dim:
            mods += "\x1b[2m"
        return f"{mods}{self.fg(hex_color)}{text}\x1b[22m\x1b[39m"

    def paint_pill(
        self,
        fg_hex: str,
        bg_hex: str,
        text: str,
        bold: bool = False,
        restore_bg: Optional[str] = None,
    ) -> str:
        mods = "\x1b[1m" if bold else ""
        tail = self.bg(restore_bg) if restore_bg else "\x1b[49m"
        return f"{mods}{self.bg(bg_hex)}{self.fg(fg_hex)}{text}\x1b[22m\x1b[39m{tail}"


# ---------------------------------------------------------------------------
# Theme & Wallpaper Data Model and Loaders
# ---------------------------------------------------------------------------


@dataclasses.dataclass
class ThemeInfo:
    id: str
    name: str
    mode: str
    accent: str
    ghostty: str
    bat: str
    yazi: str
    nvim_colorscheme: str
    palette: Dict[str, str]

    @property
    def yazi_short(self) -> str:
        if not self.yazi:
            return "terminal colours"
        tail = self.yazi.split(":")[-1].split("/")[-1]
        return tail or "terminal colours"


@dataclasses.dataclass
class WallpaperInfo:
    key: str
    label: str
    style: str
    path: Path


def _state_dir() -> Path:
    state_home = Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local" / "state")))
    return state_home / "dotfiles"


def parse_theme_file(sh_path: Path) -> ThemeInfo:
    theme_id = sh_path.stem
    palette: Dict[str, str] = {
        "id": theme_id,
        "name": theme_id,
        "mode": "dark",
        "accent": "blue",
        "ghostty": "",
        "bat": "ansi",
        "yazi": "",
        "nvim_colorscheme": "",
        "bg": DEFAULT_PALETTE["bg"],
        "bg_dim": DEFAULT_PALETTE["bg_dim"],
        "bg1": DEFAULT_PALETTE["bg1"],
        "bg2": DEFAULT_PALETTE["bg2"],
        "bg3": DEFAULT_PALETTE["bg3"],
        "fg": DEFAULT_PALETTE["fg"],
        "grey": DEFAULT_PALETTE["grey"],
        "grey2": DEFAULT_PALETTE["grey2"],
        "red": DEFAULT_PALETTE["red"],
        "orange": DEFAULT_PALETTE["orange"],
        "yellow": DEFAULT_PALETTE["yellow"],
        "green": DEFAULT_PALETTE["green"],
        "aqua": DEFAULT_PALETTE["aqua"],
        "blue": DEFAULT_PALETTE["blue"],
        "purple": DEFAULT_PALETTE["purple"],
    }

    text = sh_path.read_text(encoding="utf-8")
    for k in THEME_KEYS:
        m = re.search(rf'(?:^|[\s;]){k}=(?:"([^"]*)"|\'([^\']*)\'|([^\s#;]+))', text)
        if m:
            val = m.group(1) if m.group(1) is not None else (m.group(2) if m.group(2) is not None else m.group(3))
            palette[k] = val

    if not palette.get("diff_del"):
        palette["diff_del"] = mix_hex(palette["bg"], palette["red"], 0.18)
    if not palette.get("diff_add"):
        palette["diff_add"] = mix_hex(palette["bg"], palette["green"], 0.15)

    return ThemeInfo(
        id=theme_id,
        name=palette["name"],
        mode=palette["mode"],
        accent=palette["accent"],
        ghostty=palette["ghostty"],
        bat=palette["bat"],
        yazi=palette["yazi"],
        nvim_colorscheme=palette["nvim_colorscheme"],
        palette=palette,
    )


def load_themes(dotfiles: Path, current_id: Optional[str] = None) -> List[ThemeInfo]:
    themes_dir = dotfiles / "themes"
    items: List[ThemeInfo] = []
    if themes_dir.is_dir():
        for sh_path in sorted(themes_dir.glob("*.sh")):
            try:
                items.append(parse_theme_file(sh_path))
            except OSError:
                continue

    if not items:
        items.append(
            ThemeInfo(
                id=DEFAULT_THEME_ID,
                name=DEFAULT_PALETTE["name"],
                mode=DEFAULT_PALETTE["mode"],
                accent=DEFAULT_PALETTE["accent"],
                ghostty=DEFAULT_PALETTE["ghostty"],
                bat=DEFAULT_PALETTE["bat"],
                yazi=DEFAULT_PALETTE["yazi"],
                nvim_colorscheme=DEFAULT_PALETTE["nvim_colorscheme"],
                palette=dict(DEFAULT_PALETTE),
            )
        )

    anchor = current_id or DEFAULT_THEME_ID
    items.sort(
        key=lambda t: (
            0 if t.id == anchor else (1 if t.id == DEFAULT_THEME_ID else 2),
            t.name.lower(),
            t.id,
        )
    )
    return items


def read_current_theme(dotfiles: Path) -> str:
    theme_file = _state_dir() / "theme"
    try:
        if theme_file.is_file():
            val = theme_file.read_text(encoding="utf-8").strip()
            if val and (dotfiles / "themes" / f"{val}.sh").is_file():
                return val
    except OSError:
        pass
    return DEFAULT_THEME_ID


def default_wallpaper_for(dotfiles: Path, theme_id: str) -> str:
    if theme_id.startswith("everforest-"):
        return "realistic/everforest-coast.jpg"
    if theme_id == "nord":
        return "realistic/arctic-radar.jpg"
    if (dotfiles / "wallpapers" / "realistic" / f"{theme_id}.jpg").is_file():
        return f"realistic/{theme_id}.jpg"
    if (dotfiles / "wallpapers" / f"{theme_id}.jpg").is_file():
        return f"{theme_id}.jpg"
    return "gradient"


def is_valid_wallpaper_key(dotfiles: Path, key: str) -> bool:
    if not re.match(r"^(?:realistic/)?[a-zA-Z0-9_-]+\.jpg$", key):
        return False
    return (dotfiles / "wallpapers" / key).is_file()


def read_current_wallpaper(dotfiles: Path, theme_id: str) -> str:
    wall_file = _state_dir() / "wallpaper"
    try:
        if wall_file.is_file():
            raw = wall_file.read_text(encoding="utf-8").splitlines()
            if raw:
                parts = raw[0].split("\t", 1)
                if len(parts) == 2:
                    owner, choice = parts[0].strip(), parts[1].strip()
                    if owner == theme_id and (choice == "gradient" or is_valid_wallpaper_key(dotfiles, choice)):
                        return choice
    except OSError:
        pass
    return default_wallpaper_for(dotfiles, theme_id)


def load_wallpapers(dotfiles: Path) -> List[WallpaperInfo]:
    wall_dir = dotfiles / "wallpapers"
    items: List[WallpaperInfo] = []
    if not wall_dir.is_dir():
        return items

    realistic_dir = wall_dir / "realistic"
    if realistic_dir.is_dir():
        for jpg in sorted(realistic_dir.glob("*.jpg")):
            key = f"realistic/{jpg.name}"
            items.append(
                WallpaperInfo(
                    key=key,
                    label=jpg.stem.replace("-", " "),
                    style="realistic",
                    path=jpg,
                )
            )

    for jpg in sorted(wall_dir.glob("*.jpg")):
        key = jpg.name
        items.append(
            WallpaperInfo(
                key=key,
                label=jpg.stem.replace("-", " "),
                style="illustrated",
                path=jpg,
            )
        )

    return items


def filter_themes(themes: Sequence[ThemeInfo], query: str) -> List[ThemeInfo]:
    q = query.strip().lower()
    if not q:
        return list(themes)
    return [
        t
        for t in themes
        if q in f"{t.id} {t.name} {t.mode} {t.accent} {t.nvim_colorscheme} {t.ghostty}".lower()
    ]


def filter_wallpapers(wallpapers: Sequence[WallpaperInfo], query: str) -> List[WallpaperInfo]:
    q = query.strip().lower()
    if not q:
        return list(wallpapers)
    return [
        w
        for w in wallpapers
        if q in f"{w.key} {w.label} {w.style}".lower()
    ]


# ---------------------------------------------------------------------------
# Wallpaper Half-Block Preview Renderer & Cache
# ---------------------------------------------------------------------------


def parse_ppm_to_halfblocks(
    ppm_text: str,
    truecolor: bool = True,
    fallback_bg: str = "#2d353b",
) -> List[str]:
    """Parse ASCII PPM (P3) output into half-block (▀) ANSI lines."""
    # Strip PPM comments and tokenize whitespace
    cleaned_lines = []
    for raw in ppm_text.splitlines():
        hash_idx = raw.find("#")
        if hash_idx != -1:
            raw = raw[:hash_idx]
        if raw.strip():
            cleaned_lines.append(raw)
    tokens = " ".join(cleaned_lines).split()
    if len(tokens) < 4 or tokens[0] != "P3":
        raise ValueError("Invalid PPM P3 header")

    width = int(tokens[1])
    height = int(tokens[2])
    maxval = max(1, int(tokens[3]))
    expected = 4 + width * height * 3
    if width <= 0 or height <= 0 or len(tokens) < expected:
        raise ValueError("Truncated PPM pixel data")

    scale = 255.0 / maxval if maxval != 255 else 1.0
    pixels: List[Tuple[int, int, int]] = []
    idx = 4
    total_px = width * height
    for _ in range(total_px):
        r = int(round(int(tokens[idx]) * scale))
        g = int(round(int(tokens[idx + 1]) * scale))
        b = int(round(int(tokens[idx + 2]) * scale))
        pixels.append((max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b))))
        idx += 3

    bg_r, bg_g, bg_b = parse_hex(fallback_bg)
    lines: List[str] = []
    for y in range(0, height, 2):
        row_parts: List[str] = []
        top_off = y * width
        has_bot = (y + 1) < height
        bot_off = (y + 1) * width
        for x in range(width):
            tr, tg, tb = pixels[top_off + x]
            if has_bot:
                br, bg_c, bb = pixels[bot_off + x]
            else:
                br, bg_c, bb = bg_r, bg_g, bg_b
            if truecolor:
                row_parts.append(f"\x1b[38;2;{tr};{tg};{tb}m\x1b[48;2;{br};{bg_c};{bb}m▀")
            else:
                tf = rgb_to_256(tr, tg, tb)
                bf = rgb_to_256(br, bg_c, bb)
                row_parts.append(f"\x1b[38;5;{tf}m\x1b[48;5;{bf}m▀")
        row_parts.append("\x1b[0m")
        lines.append("".join(row_parts))
    return lines


@dataclasses.dataclass
class WallpaperPreviewEntry:
    status: str  # "ready", "error"
    lines: List[str] = dataclasses.field(default_factory=list)
    error: str = ""


class WallpaperPreviewCache:
    """Thread-safe lazy cache for ImageMagick half-block wallpaper previews."""

    def __init__(self, magick_bin: Optional[str] = None) -> None:
        self._lock = threading.Lock()
        self._cache: Dict[Tuple[str, int, int, bool, str], WallpaperPreviewEntry] = {}
        self._inflight: set[Tuple[str, int, int, bool, str]] = set()
        self._magick = magick_bin if magick_bin is not None else shutil.which("magick")

    @property
    def has_magick(self) -> bool:
        return bool(self._magick)

    def get(
        self,
        key: str,
        w: int,
        h_rows: int,
        truecolor: bool,
        fallback_bg: str,
    ) -> Optional[WallpaperPreviewEntry]:
        ck = (key, w, h_rows, truecolor, fallback_bg)
        with self._lock:
            return self._cache.get(ck)

    def request_async(
        self,
        wall: WallpaperInfo,
        w: int,
        h_rows: int,
        truecolor: bool,
        fallback_bg: str,
    ) -> Optional[WallpaperPreviewEntry]:
        if w < 4 or h_rows < 2:
            return WallpaperPreviewEntry(status="error", error="Window too small for preview")

        ck = (wall.key, w, h_rows, truecolor, fallback_bg)
        with self._lock:
            existing = self._cache.get(ck)
            if existing is not None:
                return existing
            if not self._magick:
                entry = WallpaperPreviewEntry(
                    status="error",
                    error="Install imagemagick (`brew install imagemagick`) for previews",
                )
                self._cache[ck] = entry
                return entry
            if ck in self._inflight:
                return None
            self._inflight.add(ck)

        def worker() -> None:
            px_h = max(2, h_rows * 2)
            try:
                res = subprocess.run(
                    [
                        str(self._magick),
                        str(wall.path),
                        "-thumbnail",
                        f"{w}x{px_h}",
                        "-depth",
                        "8",
                        "-compress",
                        "none",
                        "ppm:-",
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                    timeout=8,
                    check=False,
                )
                if res.returncode != 0 or not res.stdout:
                    entry = WallpaperPreviewEntry(
                        status="error",
                        error="Could not decode wallpaper image",
                    )
                else:
                    lines = parse_ppm_to_halfblocks(
                        res.stdout,
                        truecolor=truecolor,
                        fallback_bg=fallback_bg,
                    )
                    entry = WallpaperPreviewEntry(status="ready", lines=lines)
            except (OSError, subprocess.SubprocessError, ValueError):
                entry = WallpaperPreviewEntry(
                    status="error",
                    error="Preview unavailable",
                )
            with self._lock:
                self._cache[ck] = entry
                self._inflight.discard(ck)

        threading.Thread(target=worker, daemon=True).start()
        return None


# ---------------------------------------------------------------------------
# TUI State
# ---------------------------------------------------------------------------


class ThemeState:
    def __init__(
        self,
        dotfiles: Path,
        themes: List[ThemeInfo],
        wallpapers: List[WallpaperInfo],
        active_theme: str,
        active_wallpaper: str,
        select_once: bool = False,
        demo: bool = False,
    ) -> None:
        self.lock = threading.Lock()
        self.dotfiles = dotfiles
        self.all_themes = themes
        self.all_wallpapers = wallpapers
        self.active_theme = active_theme
        self.active_wallpaper = active_wallpaper
        self.select_once = select_once
        self.demo = demo

        self.tab: str = "themes"  # "themes" | "wallpapers"

        # Per-tab filter & cursor state
        self.filter_active: bool = False
        self.filter_text: str = ""
        self.filtered_themes: List[ThemeInfo] = list(themes)
        self.filtered_wallpapers: List[WallpaperInfo] = list(wallpapers)

        self.theme_cursor: int = next(
            (i for i, t in enumerate(self.filtered_themes) if t.id == active_theme),
            0,
        )
        self.theme_scroll: int = 0
        self.wall_cursor: int = next(
            (i for i, w in enumerate(self.filtered_wallpapers) if w.key == active_wallpaper),
            0,
        )
        self.wall_scroll: int = 0

        # Apply status
        self.applying: bool = False
        self.applying_label: str = ""
        self.status_message: str = ""
        self.status_error: bool = False
        self.applied_any: bool = False

        # Exit control
        self.should_exit: bool = False
        self.exit_code: int = 0

    def current_theme_obj(self) -> ThemeInfo:
        if self.tab == "themes" and self.filtered_themes:
            idx = max(0, min(self.theme_cursor, len(self.filtered_themes) - 1))
            return self.filtered_themes[idx]
        for t in self.all_themes:
            if t.id == self.active_theme:
                return t
        return self.all_themes[0]

    def current_wallpaper_obj(self) -> Optional[WallpaperInfo]:
        if not self.filtered_wallpapers:
            return None
        idx = max(0, min(self.wall_cursor, len(self.filtered_wallpapers) - 1))
        return self.filtered_wallpapers[idx]

    def set_filter(self, text: str) -> None:
        self.filter_text = text
        if self.tab == "themes":
            prev_id = self.filtered_themes[self.theme_cursor].id if self.filtered_themes else None
            self.filtered_themes = filter_themes(self.all_themes, text)
            if prev_id:
                new_idx = next((i for i, t in enumerate(self.filtered_themes) if t.id == prev_id), 0)
            else:
                new_idx = 0
            self.theme_cursor = new_idx
            self.theme_scroll = 0
        else:
            prev_key = self.filtered_wallpapers[self.wall_cursor].key if self.filtered_wallpapers else None
            self.filtered_wallpapers = filter_wallpapers(self.all_wallpapers, text)
            if prev_key:
                new_idx = next((i for i, w in enumerate(self.filtered_wallpapers) if w.key == prev_key), 0)
            else:
                new_idx = 0
            self.wall_cursor = new_idx
            self.wall_scroll = 0

    def switch_tab(self, target: Optional[str] = None) -> None:
        new_tab = target if target in ("themes", "wallpapers") else ("wallpapers" if self.tab == "themes" else "themes")
        if new_tab == self.tab:
            return
        self.tab = new_tab
        self.filter_active = False
        self.filter_text = ""
        self.filtered_themes = list(self.all_themes)
        self.filtered_wallpapers = list(self.all_wallpapers)
        if self.tab == "themes":
            self.theme_cursor = next(
                (i for i, t in enumerate(self.filtered_themes) if t.id == self.active_theme),
                max(0, min(self.theme_cursor, max(0, len(self.filtered_themes) - 1))),
            )
        else:
            self.wall_cursor = next(
                (i for i, w in enumerate(self.filtered_wallpapers) if w.key == self.active_wallpaper),
                max(0, min(self.wall_cursor, max(0, len(self.filtered_wallpapers) - 1))),
            )


# ---------------------------------------------------------------------------
# Zen Theme Renderer
# ---------------------------------------------------------------------------


class ZenThemeRenderer:
    def __init__(
        self,
        truecolor: Optional[bool] = None,
        wallpaper_cache: Optional[WallpaperPreviewCache] = None,
    ) -> None:
        self.truecolor = detect_truecolor() if truecolor is None else truecolor
        self.wallpaper_cache = wallpaper_cache
        self._ce_cache: Dict[str, ColorEngine] = {}

    def color_engine_for(self, theme: ThemeInfo) -> ColorEngine:
        ce = self._ce_cache.get(theme.id)
        if ce is None:
            ce = ColorEngine(theme.palette, truecolor=self.truecolor)
            self._ce_cache[theme.id] = ce
        return ce

    def compute_geometry(self, cols: int, rows: int, has_subtitle: bool) -> Tuple[int, int, int, int, int]:
        """Return (card_w, inner_w, left_w, right_w, body_h)."""
        if cols < 52:
            card_w = max(cols - 2, 30)
        else:
            card_w = min(max(cols - 4, 48), 104)
        inner_w = max(24, card_w - 4)

        left_w = max(18, min(34, int(inner_w * 0.36)))
        if inner_w - left_w - 3 < 20:
            left_w = max(14, inner_w - 23)
        right_w = max(12, inner_w - left_w - 3)

        # Overhead: 2 borders + header(1) + optional subtitle/spacer(1) + tabs(1) + 2 dividers + footer(1)
        extra_top = 1 if (has_subtitle or rows >= 25) else 0
        overhead = 7 + extra_top
        body_h = max(6, min(22, rows - overhead))
        return card_w, inner_w, left_w, right_w, body_h

    def wallpaper_art_box(self, right_w: int, body_h: int) -> Tuple[int, int]:
        """Return (art_w_cols, art_h_rows) inside the wallpaper preview pane."""
        header_rows = 2 if body_h >= 15 else 1
        caption_rows = 2 if body_h >= 18 else (1 if body_h >= 13 else 0)
        art_h = max(3, body_h - header_rows - caption_rows)
        art_w = max(8, right_w)
        return art_w, art_h

    def render(
        self,
        state: ThemeState,
        cols: int,
        rows: int,
        now: float,
        request_async_wallpapers: bool = False,
    ) -> str:
        with state.lock:
            display_theme = state.current_theme_obj()
            ce = self.color_engine_for(display_theme)
            p = ce.p
            has_subtitle = state.select_once
            card_w, inner_w, left_w, right_w, body_h = self.compute_geometry(cols, rows, has_subtitle)

            card_bg = ce.bg(p["bg"])
            lines = self._build_card_lines(
                state,
                ce,
                display_theme,
                inner_w,
                left_w,
                right_w,
                body_h,
                rows,
                now,
                card_bg,
                request_async_wallpapers=request_async_wallpapers,
            )

        border_fg = ce.fg(p["bg3"])
        top_border = f"{card_bg}{border_fg}╭{'─' * (card_w - 2)}╮\x1b[0m"
        bot_border = f"{card_bg}{border_fg}╰{'─' * (card_w - 2)}╯\x1b[0m"

        framed: List[str] = [top_border]
        for ln in lines:
            content = pad_vis(ln, inner_w, reset_seq=f"\x1b[22m\x1b[39m{card_bg}")
            framed.append(f"{card_bg}{border_fg}│{card_bg} {content} {card_bg}{border_fg}│\x1b[0m")
        framed.append(bot_border)

        box_h = len(framed)
        if box_h > rows and rows >= 6:
            keep_top = max(2, rows // 2 - 1)
            keep_bot = max(2, rows - keep_top - 1)
            framed = framed[:keep_top] + framed[-keep_bot:]
            box_h = len(framed)

        pad_top = max(0, (rows - box_h) // 2)
        pad_left = max(0, (cols - card_w) // 2)
        margin = " " * pad_left

        buf: List[str] = ["\x1b[?2026h\x1b[H\x1b[2J"]
        for _ in range(pad_top):
            buf.append("\r\n")
        for i, fln in enumerate(framed):
            buf.append(f"{margin}{fln}")
            if i < len(framed) - 1:
                buf.append("\r\n")
        buf.append("\x1b[?2026l")
        return "".join(buf)

    def _divider(self, ce: ColorEngine, w: int) -> str:
        return ce.paint(ce.p["bg3"], "─" * w)

    def _build_header(
        self,
        state: ThemeState,
        ce: ColorEngine,
        display_theme: ThemeInfo,
        w: int,
        now: float,
    ) -> List[str]:
        p = ce.p
        pulse = 0.5 + 0.5 * math.sin(now * 2.6)
        emblem_hex = mix_hex(p["aqua"], ce.accent_hex, pulse)
        emblem = ce.paint(emblem_hex, "✦", bold=True)
        brand = ce.paint(p["fg"], "t h e m e s", bold=True)
        if state.demo:
            brand += " " + ce.paint(p["yellow"], "demo")

        left = f"{emblem}  {brand}"
        meta_text = f"{display_theme.name} · {display_theme.mode}"
        right = ce.paint(p["grey2"], meta_text)
        if vis_len(left) + 2 + vis_len(right) > w:
            right = ce.paint(p["grey2"], display_theme.mode)
        gap = max(1, w - vis_len(left) - vis_len(right))
        lines = [left + (" " * gap) + right]

        if state.select_once:
            lines.append(ce.paint(p["grey2"], truncate_vis("Choose your style to finish setup", w)))
        return lines

    def _build_tab_bar(
        self,
        state: ThemeState,
        ce: ColorEngine,
        w: int,
        card_bg: str,
    ) -> str:
        p = ce.p
        if state.tab == "themes":
            t_pill = ce.paint_pill(ce.on_accent_hex, ce.accent_hex, " Themes ", bold=True, restore_bg=p["bg"])
            w_pill = ce.paint(p["grey2"], " Wallpapers ")
        else:
            t_pill = ce.paint(p["grey2"], " Themes ")
            w_pill = ce.paint_pill(ce.on_accent_hex, ce.accent_hex, " Wallpapers ", bold=True, restore_bg=p["bg"])

        tabs_left = f"{t_pill}  {w_pill}"

        if state.filter_active or state.filter_text:
            caret = ce.paint(p["aqua"], "▏") if state.filter_active else ""
            right = f"{ce.paint(p['aqua'], '/')} {ce.paint(p['fg'], state.filter_text)}{caret}"
        else:
            if state.tab == "themes":
                cnt = f"{len(state.filtered_themes)} themes"
            else:
                cnt = f"{len(state.filtered_wallpapers)} wallpapers"
            right = ce.paint(p["grey"], cnt)

        if vis_len(tabs_left) + 2 + vis_len(right) > w:
            right = ""
        gap = max(1, w - vis_len(tabs_left) - vis_len(right))
        return tabs_left + (" " * gap) + right + card_bg

    def _build_card_lines(
        self,
        state: ThemeState,
        ce: ColorEngine,
        display_theme: ThemeInfo,
        inner_w: int,
        left_w: int,
        right_w: int,
        body_h: int,
        term_rows: int,
        now: float,
        card_bg: str,
        request_async_wallpapers: bool,
    ) -> List[str]:
        p = ce.p
        lines: List[str] = []
        lines.extend(self._build_header(state, ce, display_theme, inner_w, now))
        if not state.select_once and term_rows >= 25:
            lines.append("")
        lines.append(self._build_tab_bar(state, ce, inner_w, card_bg))
        lines.append(self._divider(ce, inner_w))

        left_lines = self._build_left_list(state, ce, left_w, body_h, card_bg)
        if state.tab == "themes":
            right_lines = self._build_theme_preview(state, ce, display_theme, right_w, body_h, card_bg)
        else:
            right_lines = self._build_wallpaper_preview(
                state,
                ce,
                right_w,
                body_h,
                now,
                card_bg,
                request_async=request_async_wallpapers,
            )

        sep = ce.paint(p["bg3"], " │ ")
        for idx in range(body_h):
            l_part = pad_vis(left_lines[idx] if idx < len(left_lines) else "", left_w, reset_seq=f"\x1b[22m\x1b[39m{card_bg}")
            r_part = pad_vis(right_lines[idx] if idx < len(right_lines) else "", right_w, reset_seq=f"\x1b[22m\x1b[39m{card_bg}")
            lines.append(f"{l_part}{card_bg}{sep}{r_part}")

        lines.append(self._divider(ce, inner_w))
        lines.append(self._build_footer(state, ce, inner_w, now))
        return lines

    def _build_left_list(
        self,
        state: ThemeState,
        ce: ColorEngine,
        left_w: int,
        body_h: int,
        card_bg: str,
    ) -> List[str]:
        p = ce.p
        out: List[str] = []

        if state.tab == "themes":
            items = state.filtered_themes
            if not items:
                out.append(ce.paint(p["grey"], "  No matching themes."))
                return out
            state.theme_cursor = max(0, min(state.theme_cursor, len(items) - 1))
            if state.theme_cursor < state.theme_scroll:
                state.theme_scroll = state.theme_cursor
            elif state.theme_cursor >= state.theme_scroll + body_h:
                state.theme_scroll = state.theme_cursor - body_h + 1
            state.theme_scroll = max(0, min(state.theme_scroll, max(0, len(items) - body_h)))

            row_bg_hi = ce.bg(p["bg1"])
            for idx in range(state.theme_scroll, min(len(items), state.theme_scroll + body_h)):
                t = items[idx]
                is_cur = idx == state.theme_cursor
                is_active = t.id == state.active_theme
                ptr = ce.paint(ce.accent_hex, "▸", bold=True) if is_cur else " "
                dot = ce.paint(p["green"], "●") if is_active else " "
                tag = ce.paint(p["grey"], t.mode) if left_w >= 24 else ""
                name_budget = max(6, left_w - 5 - (vis_len(tag) + 1 if tag else 0))
                name_txt = ce.paint(
                    p["fg"] if (is_cur or is_active) else p["grey2"],
                    truncate_vis(t.name, name_budget, reset_seq=""),
                    bold=is_cur,
                )
                left_side = f"{ptr} {dot} {name_txt}"
                if tag:
                    gap = max(1, left_w - vis_len(left_side) - vis_len(tag))
                    row = left_side + (" " * gap) + tag
                else:
                    row = left_side
                if is_cur:
                    row_reset = "\x1b[22m\x1b[39m" + row_bg_hi
                    row = f"{row_bg_hi}{pad_vis(row, left_w, reset_seq=row_reset)}{card_bg}"
                out.append(row)
            return out

        # Wallpapers tab
        items_w = state.filtered_wallpapers
        if not items_w:
            out.append(ce.paint(p["grey"], "  No matching wallpapers."))
            return out
        state.wall_cursor = max(0, min(state.wall_cursor, len(items_w) - 1))
        if state.wall_cursor < state.wall_scroll:
            state.wall_scroll = state.wall_cursor
        elif state.wall_cursor >= state.wall_scroll + body_h:
            state.wall_scroll = state.wall_cursor - body_h + 1
        state.wall_scroll = max(0, min(state.wall_scroll, max(0, len(items_w) - body_h)))

        row_bg_hi = ce.bg(p["bg1"])
        for idx in range(state.wall_scroll, min(len(items_w), state.wall_scroll + body_h)):
            w = items_w[idx]
            is_cur = idx == state.wall_cursor
            is_active = w.key == state.active_wallpaper
            ptr = ce.paint(ce.accent_hex, "▸", bold=True) if is_cur else " "
            dot = ce.paint(p["green"], "●") if is_active else " "
            tag_txt = "real" if w.style == "realistic" else "art"
            tag = ce.paint(p["aqua"] if w.style == "realistic" else p["purple"], tag_txt) if left_w >= 22 else ""
            name_budget = max(6, left_w - 5 - (vis_len(tag) + 1 if tag else 0))
            lbl = ce.paint(
                p["fg"] if (is_cur or is_active) else p["grey2"],
                truncate_vis(w.label, name_budget, reset_seq=""),
                bold=is_cur,
            )
            left_side = f"{ptr} {dot} {lbl}"
            if tag:
                gap = max(1, left_w - vis_len(left_side) - vis_len(tag))
                row = left_side + (" " * gap) + tag
            else:
                row = left_side
            if is_cur:
                row_reset = "\x1b[22m\x1b[39m" + row_bg_hi
                row = f"{row_bg_hi}{pad_vis(row, left_w, reset_seq=row_reset)}{card_bg}"
            out.append(row)
        return out

    def _build_theme_preview(
        self,
        state: ThemeState,
        ce: ColorEngine,
        t: ThemeInfo,
        right_w: int,
        body_h: int,
        card_bg: str,
    ) -> List[str]:
        p = ce.p
        if not state.filtered_themes:
            return [
                ce.paint(p["grey2"], "No matching themes."),
                ce.paint(p["grey"], "Press Esc to clear the filter."),
            ]

        compact = body_h < 17
        lines: List[str] = []

        # 1. Title + mode/accent pill
        pill = ce.paint_pill(
            ce.on_accent_hex,
            ce.accent_hex,
            f" {t.mode} · {t.accent} ",
            bold=True,
            restore_bg=p["bg"],
        )
        title_budget = max(6, right_w - vis_len(pill) - 2)
        title = ce.paint(p["fg"], truncate_vis(t.name, title_budget, reset_seq=""), bold=True)
        gap = max(1, right_w - vis_len(title) - vis_len(pill))
        lines.append(title + (" " * gap) + pill)
        if not compact:
            lines.append("")

        # 2. 7-color semantic swatches + surface palette swatches
        sem_cols = ("red", "orange", "yellow", "green", "aqua", "blue", "purple")
        surf_cols = ("bg_dim", "bg1", "bg2", "bg3", "grey", "fg")
        block = "██" if right_w < 38 else "███"
        sem_swatches = " ".join(ce.paint(p[c], block) for c in sem_cols)
        surf_swatches = "".join(ce.paint(p[c], "██") for c in surf_cols)
        if vis_len(sem_swatches) + 3 + vis_len(surf_swatches) <= right_w:
            lines.append(f"{sem_swatches}   {surf_swatches}")
        else:
            lines.append(sem_swatches)
            if not compact:
                lines.append(f"{ce.paint(p['grey'], 'surfaces ')} {surf_swatches}")
        if not compact:
            lines.append("")

        # 3. Mock prompt + command + ls output
        seg_user = ce.paint_pill(ce.on_accent_hex, p["red"], " user ", restore_bg=p["bg"])
        seg_dir = ce.paint_pill(ce.on_accent_hex, p["orange"], " ~/dev ", restore_bg=p["bg"])
        seg_git = ce.paint_pill(ce.on_accent_hex, p["yellow"], " main ", restore_bg=p["bg"])
        prompt_tail = ce.paint(p["fg"], " ❯ ") + ce.paint(p["green"], "ls ") + ce.paint(p["blue"], "-la")
        if right_w >= 42:
            lines.append(f"{seg_user}{seg_dir}{seg_git}{prompt_tail}")
        else:
            lines.append(f"{seg_dir}{seg_git}{prompt_tail}")

        if not compact:
            ls_line = (
                f"{ce.paint(p['blue'], 'Developer/', bold=True)}  "
                f"{ce.paint(p['aqua'], 'dotfiles@')}  "
                f"{ce.paint(p['green'], 'install.sh')}  "
                f"{ce.paint(p['fg'], 'README.md')}"
            )
            lines.append(ls_line)
            lines.append("")

        # 4. Mock code snippet
        lines.append(ce.paint(p["grey2"], "# say hello"))
        lines.append(
            f"{ce.paint(p['red'], 'def')} {ce.paint(p['green'], 'greet')}"
            f"{ce.paint(p['fg'], '(name):')}"
        )
        greet_expr = 'f"Hello, {name}!"'
        lines.append(
            f"    {ce.paint(p['red'], 'return')} {ce.paint(p['yellow'], greet_expr)}"
        )
        lines.append(
            f"    {ce.paint(p['fg'], 'count')} {ce.paint(p['orange'], '=')} {ce.paint(p['purple'], '42')}"
        )
        if not compact:
            lines.append("")

        # 5. Mock diff snippet
        del_bg = ce.bg(p["diff_del"])
        add_bg = ce.bg(p["diff_add"])
        del_txt = f"{ce.paint(p['red'], '- theme = old')}"
        add_txt = f"{ce.paint(p['green'], '+ theme = ' + t.id)}"
        del_reset = "\x1b[22m\x1b[39m" + del_bg
        add_reset = "\x1b[22m\x1b[39m" + add_bg
        lines.append(f"{del_bg}{pad_vis(del_txt, right_w, reset_seq=del_reset)}{card_bg}")
        lines.append(f"{add_bg}{pad_vis(add_txt, right_w, reset_seq=add_reset)}{card_bg}")
        if not compact:
            lines.append("")

        # 6. Tool summary
        tools: List[Tuple[str, str]] = [
            ("Ghostty", t.ghostty or "default"),
            ("bat", t.bat or "ansi"),
            ("yazi", t.yazi_short),
            ("Neovim", t.nvim_colorscheme or "default"),
            ("Sync", "macOS · Antigravity · Obsidian · Mailspring"),
        ]
        lbl_w = 9 if right_w >= 34 else 7
        for label, val in tools:
            lbl = ce.paint(p["grey"], f"{label:<{lbl_w}}")
            val_txt = ce.paint(p["fg"], truncate_vis(val, max(6, right_w - lbl_w), reset_seq=""))
            lines.append(f"{lbl}{val_txt}")

        return lines[:body_h]

    def _build_wallpaper_preview(
        self,
        state: ThemeState,
        ce: ColorEngine,
        right_w: int,
        body_h: int,
        now: float,
        card_bg: str,
        request_async: bool = False,
    ) -> List[str]:
        p = ce.p
        w = state.current_wallpaper_obj()
        if w is None:
            return [
                ce.paint(p["grey2"], "No matching wallpapers."),
                ce.paint(p["grey"], "Press Esc to clear the filter."),
            ]

        lines: List[str] = []
        style_col = p["aqua"] if w.style == "realistic" else p["purple"]
        pill = ce.paint_pill(ce.on_accent_hex, style_col, f" {w.style} ", bold=True, restore_bg=p["bg"])
        active_badge = ce.paint(p["green"], " ●") if w.key == state.active_wallpaper else ""
        title_budget = max(6, right_w - vis_len(pill) - vis_len(active_badge) - 2)
        title = ce.paint(p["fg"], truncate_vis(w.label, title_budget, reset_seq=""), bold=True)
        gap = max(1, right_w - vis_len(title) - vis_len(active_badge) - vis_len(pill))
        lines.append(f"{title}{active_badge}{' ' * gap}{pill}")
        if body_h >= 15:
            lines.append("")

        art_w, art_h = self.wallpaper_art_box(right_w, body_h)
        entry: Optional[WallpaperPreviewEntry] = None
        if self.wallpaper_cache is not None:
            if request_async:
                entry = self.wallpaper_cache.request_async(w, art_w, art_h, self.truecolor, p["bg"])
            else:
                entry = self.wallpaper_cache.get(w.key, art_w, art_h, self.truecolor, p["bg"])

        if entry is not None and entry.status == "ready" and entry.lines:
            art_lines = entry.lines[:art_h]
            top_pad = max(0, (art_h - len(art_lines)) // 2)
            for _ in range(top_pad):
                lines.append("")
            for al in art_lines:
                aw = vis_len(al)
                lpad = " " * max(0, (right_w - aw) // 2)
                lines.append(f"{lpad}{al}{card_bg}")
            while len(lines) < len(art_lines) + top_pad + (2 if body_h >= 15 else 1):
                lines.append("")
        elif entry is not None and entry.status == "error":
            mid = max(0, art_h // 2 - 1)
            for _ in range(mid):
                lines.append("")
            lines.append(pad_vis(ce.paint(p["grey2"], truncate_vis(entry.error, right_w, reset_seq="")), right_w, align="center"))
            lines.append(pad_vis(ce.paint(p["grey"], truncate_vis(w.key, right_w, reset_seq="")), right_w, align="center"))
        else:
            spin = SPINNER_FRAMES[int(now * 10) % len(SPINNER_FRAMES)]
            msg = f"{ce.paint(ce.accent_hex, spin)} {ce.paint(p['grey2'], 'Rendering preview…')}"
            mid = max(0, art_h // 2)
            for _ in range(mid):
                lines.append("")
            lines.append(pad_vis(msg, right_w, align="center", reset_seq=f"\x1b[22m\x1b[39m{card_bg}"))

        while len(lines) < body_h - (2 if body_h >= 18 else (1 if body_h >= 13 else 0)):
            lines.append("")

        if body_h >= 18:
            lines.append("")
        if body_h >= 13:
            lines.append(ce.paint(p["grey"], truncate_vis(f"wallpapers/{w.key}", right_w, reset_seq="")))

        return lines[:body_h]

    def _build_footer(
        self,
        state: ThemeState,
        ce: ColorEngine,
        w: int,
        now: float,
    ) -> str:
        p = ce.p
        if state.applying:
            spin = SPINNER_FRAMES[int(now * 10) % len(SPINNER_FRAMES)]
            msg = f" {ce.paint(ce.accent_hex, spin, bold=True)} {ce.paint(p['fg'], f'Applying {state.applying_label}…')}"
            return truncate_vis(msg, w, reset_seq="")

        if state.filter_active:
            hint = (
                f" {ce.paint(p['fg'], 'type')} {ce.paint(p['grey'], 'filter')}   ·   "
                f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'keep')}   ·   "
                f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'clear')}"
            )
            return truncate_vis(hint, w, reset_seq="")

        status_prefix = ""
        if state.status_message:
            col = p["red"] if state.status_error else p["green"]
            status_prefix = ce.paint(col, state.status_message, bold=not state.status_error) + ce.paint(p["grey"], "  ·  ")

        if state.select_once:
            if w >= 68:
                base = (
                    f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'apply & finish')}  ·  "
                    f"{ce.paint(p['fg'], 'tab')} {ce.paint(p['grey'], 'wallpapers')}  ·  "
                    f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'keep current')}"
                )
            else:
                base = (
                    f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'apply')} · "
                    f"{ce.paint(p['fg'], 'tab')} {ce.paint(p['grey'], 'walls')} · "
                    f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'keep')}"
                )
            return truncate_vis(" " + status_prefix + base, w, reset_seq="")

        other_tab = "wallpapers" if state.tab == "themes" else "themes"
        if w >= 78:
            base = (
                f"{ce.paint(p['fg'], '↑/↓')} {ce.paint(p['grey'], 'browse')}  ·  "
                f"{ce.paint(p['fg'], '/')} {ce.paint(p['grey'], 'filter')}  ·  "
                f"{ce.paint(p['fg'], 'tab')} {ce.paint(p['grey'], other_tab)}  ·  "
                f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'apply')}  ·  "
                f"{ce.paint(p['fg'], 'esc')} {ce.paint(p['grey'], 'quit')}"
            )
        else:
            base = (
                f"{ce.paint(p['fg'], '↑/↓')} {ce.paint(p['grey'], 'move')} · "
                f"{ce.paint(p['fg'], '/')} {ce.paint(p['grey'], 'find')} · "
                f"{ce.paint(p['fg'], 'tab')} {ce.paint(p['grey'], other_tab)} · "
                f"{ce.paint(p['fg'], 'enter')} {ce.paint(p['grey'], 'apply')} · "
                f"{ce.paint(p['fg'], 'q')} {ce.paint(p['grey'], 'quit')}"
            )
        return truncate_vis(" " + status_prefix + base, w, reset_seq="")


# ---------------------------------------------------------------------------
# Key Input Decoder
# ---------------------------------------------------------------------------


def read_key(fd: int) -> str:
    b = os.read(fd, 1)
    if not b:
        return ""
    if b == b"\x1b":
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
        if seq.startswith(b"[Z"):
            return "TAB"
        if seq.startswith(b"[5~"):
            return "PGUP"
        if seq.startswith(b"[6~"):
            return "PGDN"
        if seq.startswith(b"[H") or seq.startswith(b"[1~") or seq.startswith(b"OH"):
            return "HOME"
        if seq.startswith(b"[F") or seq.startswith(b"[4~") or seq.startswith(b"OF"):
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
    if b == b"\x17":
        return "CTRL_W"
    if b == b" ":
        return "SPACE"
    # Handle multi-byte UTF-8 input cleanly
    lead = b[0]
    if lead >= 0xC0:
        need = 1 if lead < 0xE0 else (2 if lead < 0xF0 else 3)
        extra = os.read(fd, need)
        b = b + extra
    try:
        return b.decode("utf-8", errors="ignore")
    except UnicodeDecodeError:
        return ""


# ---------------------------------------------------------------------------
# Interactive TUI Controller
# ---------------------------------------------------------------------------


class ThemeTUI:
    def __init__(
        self,
        dotfiles: Path,
        select_once: bool = False,
        auto_demo: bool = False,
    ) -> None:
        self.dotfiles = dotfiles
        self.select_once = select_once
        self.auto_demo = auto_demo

        active_theme = read_current_theme(dotfiles)
        themes = load_themes(dotfiles, current_id=active_theme)
        wallpapers = load_wallpapers(dotfiles)
        active_wallpaper = read_current_wallpaper(dotfiles, active_theme)

        self.state = ThemeState(
            dotfiles=dotfiles,
            themes=themes,
            wallpapers=wallpapers,
            active_theme=active_theme,
            active_wallpaper=active_wallpaper,
            select_once=select_once,
            demo=auto_demo,
        )
        self.wallpaper_cache = WallpaperPreviewCache()
        self.renderer = ZenThemeRenderer(wallpaper_cache=self.wallpaper_cache)

        self.tty_fd: Optional[int] = None
        self._in_fd: Optional[int] = None
        self._owns_tty_fd: bool = False
        self.old_termios: Optional[Any] = None
        self.in_alt_screen: bool = False

    def _enter_screen(self) -> None:
        if self.tty_fd is None:
            return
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

    def _start_apply(self, kind: str, target: str, label: str) -> None:
        with self.state.lock:
            if self.state.applying:
                return
            self.state.applying = True
            self.state.applying_label = label
            self.state.status_message = ""
            self.state.status_error = False

        def worker() -> None:
            cmd = ["zsh", str(self.dotfiles / "bin" / "theme")]
            if kind == "wallpaper":
                cmd.extend(["wallpaper", target])
            else:
                cmd.append(target)

            rc = 1
            err_detail = ""
            try:
                res = subprocess.run(
                    cmd,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    check=False,
                )
                rc = res.returncode
                if rc != 0 and res.stdout:
                    lines = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
                    if lines:
                        err_detail = lines[-1]
            except OSError as exc:
                err_detail = str(exc)

            with self.state.lock:
                self.state.applying = False
                self.state.applying_label = ""
                if rc == 0:
                    self.state.applied_any = True
                    if kind == "theme":
                        self.state.active_theme = target
                        self.state.active_wallpaper = read_current_wallpaper(self.dotfiles, target)
                        self.state.status_message = f"✓ Applied {label}"
                        self.state.status_error = False
                        if self.state.select_once:
                            self.state.should_exit = True
                            self.state.exit_code = 0
                    else:
                        self.state.active_wallpaper = target
                        self.state.status_message = f"✓ Applied {label}"
                        self.state.status_error = False
                else:
                    msg = f"✗ Failed {label}"
                    if err_detail:
                        msg = f"✗ {err_detail}"
                    self.state.status_message = msg
                    self.state.status_error = True

        threading.Thread(target=worker, daemon=True).start()

    def _handle_key(self, key: str) -> bool:
        """Handle a keypress. Returns True if TUI should exit."""
        apply_job: Optional[Tuple[str, str, str]] = None

        with self.state.lock:
            if key == "CTRL_C":
                self.state.should_exit = True
                if self.state.select_once:
                    self.state.exit_code = 0 if self.state.applied_any else 10
                else:
                    self.state.exit_code = 0
                return True

            if self.state.applying:
                return False

            if self.state.filter_active:
                if key == "ESC":
                    self.state.filter_active = False
                    self.state.set_filter("")
                elif key == "ENTER":
                    self.state.filter_active = False
                elif key == "BACKSPACE":
                    self.state.set_filter(self.state.filter_text[:-1])
                elif key in ("TAB", "CTRL_W"):
                    self.state.switch_tab()
                elif key == "SPACE":
                    self.state.set_filter(self.state.filter_text + " ")
                elif len(key) == 1 and key.isprintable():
                    self.state.set_filter(self.state.filter_text + key)
                return False

            if key in ("TAB", "CTRL_W", "LEFT", "RIGHT"):
                self.state.switch_tab()
                return False

            if key == "/":
                self.state.filter_active = True
                return False

            if key == "ESC":
                if self.state.filter_text:
                    self.state.set_filter("")
                    return False
                self.state.should_exit = True
                if self.state.select_once:
                    self.state.exit_code = 0 if self.state.applied_any else 10
                else:
                    self.state.exit_code = 0
                return True

            if key in ("q", "Q"):
                self.state.should_exit = True
                if self.state.select_once:
                    self.state.exit_code = 0 if self.state.applied_any else 10
                else:
                    self.state.exit_code = 0
                return True

            items_len = (
                len(self.state.filtered_themes)
                if self.state.tab == "themes"
                else len(self.state.filtered_wallpapers)
            )

            if items_len > 0:
                if self.state.tab == "themes":
                    cur = self.state.theme_cursor
                    if key in ("UP", "k"):
                        self.state.theme_cursor = (cur - 1) % items_len
                    elif key in ("DOWN", "j"):
                        self.state.theme_cursor = (cur + 1) % items_len
                    elif key == "PGUP":
                        self.state.theme_cursor = max(0, cur - 10)
                    elif key == "PGDN":
                        self.state.theme_cursor = min(items_len - 1, cur + 10)
                    elif key in ("HOME", "g"):
                        self.state.theme_cursor = 0
                    elif key in ("END", "G"):
                        self.state.theme_cursor = items_len - 1
                    elif key == "ENTER":
                        t = self.state.filtered_themes[self.state.theme_cursor]
                        apply_job = ("theme", t.id, t.name)
                else:
                    cur = self.state.wall_cursor
                    if key in ("UP", "k"):
                        self.state.wall_cursor = (cur - 1) % items_len
                    elif key in ("DOWN", "j"):
                        self.state.wall_cursor = (cur + 1) % items_len
                    elif key == "PGUP":
                        self.state.wall_cursor = max(0, cur - 10)
                    elif key == "PGDN":
                        self.state.wall_cursor = min(items_len - 1, cur + 10)
                    elif key in ("HOME", "g"):
                        self.state.wall_cursor = 0
                    elif key in ("END", "G"):
                        self.state.wall_cursor = items_len - 1
                    elif key == "ENTER":
                        w = self.state.filtered_wallpapers[self.state.wall_cursor]
                        apply_job = ("wallpaper", w.key, w.label)

        if apply_job is not None:
            self._start_apply(*apply_job)
        return False

    def _run_auto_demo_steps(self) -> None:
        """Non-destructive scripted tour for PTY smoke testing."""
        time.sleep(0.08)
        with self.state.lock:
            if len(self.state.filtered_themes) > 1:
                self.state.theme_cursor = 1
        time.sleep(0.08)
        with self.state.lock:
            if len(self.state.filtered_themes) > 2:
                self.state.theme_cursor = 2
        time.sleep(0.08)
        with self.state.lock:
            self.state.switch_tab("wallpapers")
        time.sleep(0.08)
        with self.state.lock:
            if len(self.state.filtered_wallpapers) > 1:
                self.state.wall_cursor = 1
        time.sleep(0.10)
        with self.state.lock:
            self.state.should_exit = True
            self.state.exit_code = 0

    def run(self) -> int:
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

        resized = {"flag": False}

        def on_winch(_sig: int, _frame: Any) -> None:
            resized["flag"] = True

        prev_winch = signal.signal(signal.SIGWINCH, on_winch)
        try:
            self._enter_screen()
            if self.auto_demo:
                threading.Thread(target=self._run_auto_demo_steps, daemon=True).start()

            while True:
                now = time.monotonic()
                sz = shutil.get_terminal_size((100, 32))
                frame = self.renderer.render(
                    self.state,
                    sz.columns,
                    sz.lines,
                    now,
                    request_async_wallpapers=True,
                )
                if self.tty_fd is not None:
                    os.write(self.tty_fd, frame.encode("utf-8"))

                with self.state.lock:
                    if self.state.should_exit:
                        break

                if self._in_fd is not None:
                    r, _, _ = select.select([self._in_fd], [], [], 0.05)
                    if r:
                        key = read_key(self._in_fd)
                        if key and self._handle_key(key):
                            break
                else:
                    time.sleep(0.05)

                if resized["flag"]:
                    resized["flag"] = False

            with self.state.lock:
                return self.state.exit_code
        finally:
            signal.signal(signal.SIGWINCH, prev_winch)
            self._leave_screen()
            if self._owns_tty_fd and self.tty_fd is not None:
                try:
                    os.close(self.tty_fd)
                except OSError:
                    pass


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main() -> int:
    parser = argparse.ArgumentParser(description="Zen-mode theme & wallpaper switcher TUI")
    parser.add_argument("--dotfiles", default=str(Path(__file__).resolve().parent.parent))
    parser.add_argument("--select-once", action="store_true", help="Exit after applying a theme (exit 10 on Esc)")
    parser.add_argument("--auto-demo", action="store_true", help="Run a non-destructive scripted demo and exit 0")
    args = parser.parse_args()

    dotfiles = Path(args.dotfiles).resolve()
    tui = ThemeTUI(
        dotfiles=dotfiles,
        select_once=args.select_once,
        auto_demo=args.auto_demo,
    )
    return tui.run()


if __name__ == "__main__":
    sys.exit(main())
