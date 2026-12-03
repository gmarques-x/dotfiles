#!/usr/bin/env python3
"""Apply the selected dotfiles theme to every registered Obsidian vault.

Usage:
  obsidian-theme.py <theme_id> <name> <mode> <bg> <bg_dim> <bg1> <bg2> <bg3> \
    <fg> <grey> <grey2> <red> <orange> <yellow> <green> <aqua> <blue> <purple> \
    <accent_hex> <on_accent> [<chrome_bg> <chrome_bg1> <chrome_bg2> <chrome_fg> <chrome_muted>]
"""

from __future__ import annotations

import colorsys
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")


def normalize_hex(value: str, label: str) -> str:
    val = value.strip()
    if not HEX_RE.match(val):
        raise ValueError(f"Invalid {label} hex color: {value!r}")
    return val.lower()


def hex_to_rgb(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def hex_to_rgb_csv(hex_color: str) -> str:
    r, g, b = hex_to_rgb(hex_color)
    return f"{r}, {g}, {b}"


def hex_to_int(hex_color: str) -> int:
    r, g, b = hex_to_rgb(hex_color)
    return (r << 16) + (g << 8) + b


def hex_to_hsl(hex_color: str) -> Tuple[int, int, int]:
    r, g, b = hex_to_rgb(hex_color)
    h, l, s = colorsys.rgb_to_hls(r / 255.0, g / 255.0, b / 255.0)
    return (int(round(h * 360.0)) % 360, int(round(s * 100.0)), int(round(l * 100.0)))


def mix_hex(a: str, b: str, t: float) -> str:
    t = max(0.0, min(1.0, t))
    ar, ag, ab = hex_to_rgb(a)
    br, bg, bb = hex_to_rgb(b)
    r = int(round(ar + (br - ar) * t))
    g = int(round(ag + (bg - ag) * t))
    bl = int(round(ab + (bb - ab) * t))
    return f"#{r:02x}{g:02x}{bl:02x}"


def write_text_atomic(path: Path, text: str, default_mode: int = 0o644) -> None:
    try:
        file_mode = stat.S_IMODE(path.stat().st_mode)
    except OSError:
        file_mode = default_mode

    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.tmp.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp_name, file_mode)
        os.replace(tmp_name, str(path))
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def discover_vaults(home: Optional[Path] = None) -> List[Path]:
    base = home or Path.home()
    candidates: List[Path] = []
    obsidian_json = base / "Library" / "Application Support" / "obsidian" / "obsidian.json"
    if obsidian_json.is_file():
        try:
            data = json.loads(obsidian_json.read_text(encoding="utf-8"))
            vaults = data.get("vaults", {}) if isinstance(data, dict) else {}
            if isinstance(vaults, dict):
                for entry in vaults.values():
                    if isinstance(entry, dict) and isinstance(entry.get("path"), str):
                        candidates.append(Path(entry["path"]))
        except (OSError, json.JSONDecodeError):
            pass

    fallback = base / "Developer" / "second-brain"
    candidates.append(fallback)

    seen: set[Path] = set()
    found: List[Path] = []
    for cand in candidates:
        try:
            resolved = cand.resolve()
        except OSError:
            continue
        if resolved in seen:
            continue
        if (resolved / ".obsidian").is_dir():
            seen.add(resolved)
            found.append(resolved)
    return found


def build_snippet_css(
    theme_id: str,
    name: str,
    mode: str,
    colors: Dict[str, str],
) -> str:
    selector = ".theme-dark" if mode == "dark" else ".theme-light"
    accent_h, accent_s, accent_l = hex_to_hsl(colors["accent"])
    accent_hover = mix_hex(colors["accent"], colors["fg"], 0.18)
    hover_bg = mix_hex(colors["bg1"], colors["bg2"], 0.5)
    tag_bg = mix_hex(colors["bg"], colors["accent"], 0.16)
    has_chrome = bool(colors.get("chrome_bg"))
    chrome_bg = colors.get("chrome_bg", colors["bg_dim"])
    chrome_bg1 = colors.get("chrome_bg1", colors["bg1"])
    chrome_bg2 = colors.get("chrome_bg2", colors["bg3"])
    chrome_fg = colors.get("chrome_fg", colors["fg"])
    chrome_muted = colors.get("chrome_muted", colors["grey2"])

    extra_vars = ""
    chrome_rules = ""
    if has_chrome:
        extra_vars = f"""
  --status-bar-background: {chrome_bg};
  --tab-container-background: {chrome_bg};"""
        chrome_rules = f"""
{selector} .titlebar,
{selector} .workspace-ribbon,
{selector} .workspace-sidedock,
{selector} .mod-left-split,
{selector} .mod-right-split,
{selector} .workspace-tab-header-container,
{selector} .status-bar {{
  background-color: {chrome_bg};
  color: {chrome_fg};
  border-color: {chrome_bg2};
}}

{selector} .workspace-sidedock .nav-file-title,
{selector} .workspace-sidedock .nav-folder-title,
{selector} .workspace-tab-header-inner-title,
{selector} .workspace-ribbon .clickable-icon,
{selector} .status-bar-item {{
  color: {chrome_muted};
}}

{selector} .workspace-sidedock .nav-file-title:hover,
{selector} .workspace-sidedock .nav-folder-title:hover,
{selector} .workspace-tab-header:hover .workspace-tab-header-inner-title,
{selector} .workspace-ribbon .clickable-icon:hover {{
  background-color: {chrome_bg1};
  color: {chrome_fg};
}}

{selector} .workspace-sidedock .nav-file-title.is-active,
{selector} .workspace-tab-header.is-active .workspace-tab-header-inner-title {{
  color: {chrome_fg};
}}

{selector} .workspace-sidedock .nav-file-title.is-active {{
  background-color: {colors["accent"]};
  color: {colors["on_accent"]};
}}

{selector} .workspace-tab-header.is-active {{
  background-color: {chrome_bg1};
  border-bottom: 2px solid {colors["accent"]};
}}

{selector} .menu,
{selector} .suggestion-container {{
  background-color: {chrome_bg};
  color: {chrome_fg};
  border: 1px solid {chrome_bg2};
}}

{selector} .menu-item,
{selector} .suggestion-item {{
  color: {chrome_fg};
}}

{selector} .menu-item.selected,
{selector} .menu-item:hover,
{selector} .suggestion-item.is-selected {{
  background-color: {colors["accent"]};
  color: {colors["on_accent"]};
}}
"""

    return f"""/* Generated by dotfiles `theme` ({name}, {theme_id}). Do not edit; run `theme` to switch. */

body {{
  --font-monospace-theme: "JetBrains Mono", var(--font-monospace-default);
}}

{selector} {{
  /* Accent */
  --accent-h: {accent_h};
  --accent-s: {accent_s}%;
  --accent-l: {accent_l}%;
  --interactive-accent: {colors["accent"]};
  --interactive-accent-hsl: var(--accent-h), var(--accent-s), var(--accent-l);
  --interactive-accent-hover: {accent_hover};

  /* Surfaces */
  --background-primary: {colors["bg"]};
  --background-primary-alt: {colors["bg1"]};
  --background-secondary: {chrome_bg};
  --background-secondary-alt: {chrome_bg1};
  --background-modifier-hover: {hover_bg};
  --background-modifier-active-hover: {colors["bg2"]};
  --background-modifier-border: {colors["bg3"]};
  --background-modifier-border-hover: {colors["grey"]};
  --background-modifier-border-focus: {colors["accent"]};
  --background-modifier-form-field: {colors["bg_dim"]};
  --titlebar-background: {chrome_bg};
  --titlebar-background-focused: {chrome_bg};
  --ribbon-background: {chrome_bg};
  --ribbon-background-collapsed: {chrome_bg};{extra_vars}
  --code-background: {colors["bg_dim"]};
  --interactive-normal: {colors["bg1"]};
  --interactive-hover: {colors["bg2"]};

  /* Typography */
  --text-normal: {colors["fg"]};
  --text-muted: {colors["grey2"]};
  --text-faint: {colors["grey"]};
  --text-accent: {colors["accent"]};
  --text-accent-hover: {accent_hover};
  --text-on-accent: {colors["on_accent"]};
  --text-error: {colors["red"]};
  --text-warning: {colors["yellow"]};
  --text-success: {colors["green"]};

  /* Named palette + RGB channels */
  --color-red: {colors["red"]};
  --color-red-rgb: {hex_to_rgb_csv(colors["red"])};
  --color-orange: {colors["orange"]};
  --color-orange-rgb: {hex_to_rgb_csv(colors["orange"])};
  --color-yellow: {colors["yellow"]};
  --color-yellow-rgb: {hex_to_rgb_csv(colors["yellow"])};
  --color-green: {colors["green"]};
  --color-green-rgb: {hex_to_rgb_csv(colors["green"])};
  --color-cyan: {colors["aqua"]};
  --color-cyan-rgb: {hex_to_rgb_csv(colors["aqua"])};
  --color-blue: {colors["blue"]};
  --color-blue-rgb: {hex_to_rgb_csv(colors["blue"])};
  --color-purple: {colors["purple"]};
  --color-purple-rgb: {hex_to_rgb_csv(colors["purple"])};
  --color-pink: {colors["purple"]};
  --color-pink-rgb: {hex_to_rgb_csv(colors["purple"])};

  /* Headings, links, quotes, tags */
  --h1-color: {colors["red"]};
  --h2-color: {colors["orange"]};
  --h3-color: {colors["yellow"]};
  --h4-color: {colors["green"]};
  --h5-color: {colors["aqua"]};
  --h6-color: {colors["blue"]};
  --link-color: {colors["blue"]};
  --link-color-hover: {colors["aqua"]};
  --link-external-color: {colors["aqua"]};
  --link-external-color-hover: {colors["blue"]};
  --blockquote-border-color: {colors["accent"]};
  --tag-color: {colors["accent"]};
  --tag-background: {tag_bg};

  /* Code syntax */
  --code-normal: {colors["fg"]};
  --code-comment: {colors["grey"]};
  --code-function: {colors["green"]};
  --code-important: {colors["orange"]};
  --code-keyword: {colors["red"]};
  --code-operator: {colors["orange"]};
  --code-property: {colors["aqua"]};
  --code-punctuation: {colors["grey2"]};
  --code-string: {colors["yellow"]};
  --code-tag: {colors["blue"]};
  --code-value: {colors["purple"]};
}}
{chrome_rules}"""


DEFAULT_GRAPH_SETTINGS: Dict[str, Any] = {
    "collapse-filter": False,
    "search": "",
    "showTags": False,
    "showAttachments": False,
    "hideUnresolved": False,
    "showOrphans": True,
    "collapse-color-groups": False,
    "colorGroups": [],
    "collapse-display": False,
    "showArrow": True,
    "textFadeMultiplier": 0,
    "nodeSizeMultiplier": 1.15,
    "lineSizeMultiplier": 1,
    "collapse-forces": False,
    "centerStrength": 0.52,
    "repelStrength": 10,
    "linkStrength": 1,
    "linkDistance": 250,
    "scale": 1,
}


def update_graph_colors(obsidian_dir: Path, colors: Dict[str, str]) -> None:
    graph_path = obsidian_dir / "graph.json"
    graph = dict(DEFAULT_GRAPH_SETTINGS)
    if graph_path.is_file():
        loaded = json.loads(graph_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            graph.update(loaded)

    para_groups: List[Tuple[str, str]] = [
        ("tag:#adr", colors["red"]),
        ("path:01-Projects", colors["blue"]),
        ("path:02-Areas", colors["green"]),
        ("path:03-Resources", colors["aqua"]),
        ("path:04-Sessions", colors["purple"]),
        ("path:00-Inbox", colors["yellow"]),
    ]
    para_queries = {q for q, _ in para_groups}

    existing_groups = graph.get("colorGroups")
    custom_groups: List[Dict[str, Any]] = []
    if isinstance(existing_groups, list):
        for entry in existing_groups:
            if isinstance(entry, dict) and entry.get("query") not in para_queries:
                custom_groups.append(entry)

    new_groups: List[Dict[str, Any]] = [
        {"query": q, "color": {"a": 1, "rgb": hex_to_int(col)}}
        for q, col in para_groups
    ]
    new_groups.extend(custom_groups)
    graph["colorGroups"] = new_groups

    write_text_atomic(graph_path, json.dumps(graph, indent=2, ensure_ascii=False) + "\n", default_mode=0o644)


def update_vault(
    vault: Path,
    theme_id: str,
    name: str,
    mode: str,
    colors: Dict[str, str],
) -> None:
    obsidian_dir = vault / ".obsidian"
    snippet_path = obsidian_dir / "snippets" / "dotfiles-theme.css"
    css = build_snippet_css(theme_id, name, mode, colors)
    write_text_atomic(snippet_path, css, default_mode=0o644)

    appearance_path = obsidian_dir / "appearance.json"
    data: Dict[str, Any] = {}
    if appearance_path.is_file():
        loaded = json.loads(appearance_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            data = loaded

    data["theme"] = "obsidian" if mode == "dark" else "moonstone"
    data["accentColor"] = colors["accent"]
    snippets = data.get("enabledCssSnippets")
    if not isinstance(snippets, list):
        snippets = []
    if "dotfiles-theme" not in snippets:
        snippets.append("dotfiles-theme")
    data["enabledCssSnippets"] = snippets

    write_text_atomic(appearance_path, json.dumps(data, indent=2, ensure_ascii=False) + "\n", default_mode=0o644)
    update_graph_colors(obsidian_dir, colors)


def apply_obsidian_theme(
    theme_id: str,
    name: str,
    mode: str,
    raw_colors: Dict[str, str],
    home: Optional[Path] = None,
) -> int:
    if mode not in ("dark", "light"):
        raise ValueError(f"Invalid theme mode: {mode!r}")

    colors = {k: normalize_hex(v, k) for k, v in raw_colors.items()}
    vaults = discover_vaults(home=home)
    for vault in vaults:
        update_vault(vault, theme_id, name, mode, colors)
    return len(vaults)


def main() -> int:
    if len(sys.argv) not in (21, 26):
        print(
            "Usage: obsidian-theme.py <theme_id> <name> <mode> <bg> <bg_dim> <bg1> <bg2> <bg3> "
            "<fg> <grey> <grey2> <red> <orange> <yellow> <green> <aqua> <blue> <purple> <accent_hex> <on_accent> "
            "[<chrome_bg> <chrome_bg1> <chrome_bg2> <chrome_fg> <chrome_muted>]",
            file=sys.stderr,
        )
        return 2

    theme_id, name, mode = sys.argv[1:4]
    keys = (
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
        "accent",
        "on_accent",
    )
    raw_colors = dict(zip(keys, sys.argv[4:21]))
    if len(sys.argv) == 26:
        chrome_keys = ("chrome_bg", "chrome_bg1", "chrome_bg2", "chrome_fg", "chrome_muted")
        raw_colors.update(dict(zip(chrome_keys, sys.argv[21:26])))
    try:
        count = apply_obsidian_theme(theme_id, name, mode, raw_colors)
        if count > 0:
            print(count)
        return 0
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"Obsidian theme: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
