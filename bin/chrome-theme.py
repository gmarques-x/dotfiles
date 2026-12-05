#!/usr/bin/env python3
"""Apply the selected dotfiles theme to Google Chrome's browser frame.

Generates an unpacked Manifest V3 Chrome theme extension at
`${XDG_DATA_HOME:-~/.local/share}/dotfiles/chrome-theme/` (`manifest.json`),
bumping the extension version and clearing any stale `Cached Theme.pak` when
the palette changes so Chrome picks up updates cleanly on reload/reopen.

Usage:
  chrome-theme.py <theme_id> <name> <mode> <bg> <bg_dim> <bg1> <bg2> <bg3> \
    <fg> <grey> <grey2> <red> <orange> <yellow> <green> <aqua> <blue> <purple> \
    <accent_hex> <on_accent> [<chrome_bg> <chrome_bg1> <chrome_bg2> <chrome_fg> <chrome_muted>]
"""

from __future__ import annotations

import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
INITIAL_VERSION = "1.0.1"
MAX_VERSION_PART = 65535


def normalize_hex(value: str, label: str) -> str:
    val = value.strip()
    if not HEX_RE.match(val):
        raise ValueError(f"Invalid {label} hex color: {value!r}")
    return val.lower()


def hex_to_rgb(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def hex_to_rgb_list(hex_color: str) -> List[int]:
    r, g, b = hex_to_rgb(hex_color)
    return [r, g, b]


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


def write_json_atomic(path: Path, data: Dict[str, Any], default_mode: int = 0o644) -> None:
    write_text_atomic(path, json.dumps(data, indent=2, ensure_ascii=False) + "\n", default_mode)


def chrome_theme_dir(home: Optional[Path] = None, data_home: Optional[Path] = None) -> Path:
    if data_home is not None:
        return Path(data_home) / "dotfiles" / "chrome-theme"
    if home is None:
        xdg_data = os.environ.get("XDG_DATA_HOME", "").strip()
        if xdg_data:
            return Path(xdg_data) / "dotfiles" / "chrome-theme"
    base = home or Path.home()
    return base / ".local" / "share" / "dotfiles" / "chrome-theme"


def is_chrome_present(
    home: Optional[Path] = None,
    app_path: Optional[Path] = None,
    data_home: Optional[Path] = None,
) -> bool:
    if chrome_theme_dir(home=home, data_home=data_home).is_dir():
        return True
    base = home or Path.home()
    if (base / "Library" / "Application Support" / "Google" / "Chrome").is_dir():
        return True
    bundle = app_path if app_path is not None else Path("/Applications/Google Chrome.app")
    return bundle.exists()


def _parse_version(version: Any) -> Optional[Tuple[int, int, int]]:
    if not isinstance(version, str):
        return None
    m = VERSION_RE.match(version.strip())
    if not m:
        return None
    parts = (int(m.group(1)), int(m.group(2)), int(m.group(3)))
    if any(p > MAX_VERSION_PART for p in parts) or parts == (0, 0, 0):
        return None
    return parts


def next_version(existing_version: Any) -> str:
    parsed = _parse_version(existing_version)
    if parsed is None:
        return INITIAL_VERSION
    major, minor, patch = parsed
    if patch < MAX_VERSION_PART:
        return f"{major}.{minor}.{patch + 1}"
    if minor < MAX_VERSION_PART:
        return f"{major}.{minor + 1}.0"
    return f"{(major % MAX_VERSION_PART) + 1}.0.0"


def build_manifest_payload(
    theme_id: str,
    name: str,
    mode: str,
    colors: Dict[str, str],
) -> Dict[str, Any]:
    if mode not in ("dark", "light"):
        raise ValueError(f"Invalid theme mode: {mode!r}")

    has_chrome = bool(colors.get("chrome_bg"))
    if has_chrome:
        frame_bg = colors["chrome_bg"]
        frame_inactive_bg = mix_hex(colors["chrome_bg"], colors["chrome_bg1"], 0.35)
        toolbar_bg = colors["chrome_bg1"]
        omnibox_bg = colors["chrome_bg2"]
        chrome_fg = colors["chrome_fg"]
        tab_muted = colors["chrome_muted"]
        tab_muted_inactive = mix_hex(colors["chrome_muted"], colors["chrome_bg"], 0.25)
        ntp_header_bg = colors["chrome_bg1"]
    else:
        frame_bg = colors["bg_dim"]
        frame_inactive_bg = mix_hex(colors["bg_dim"], colors["bg"], 0.35)
        toolbar_bg = colors["bg"]
        omnibox_bg = colors["bg1"]
        chrome_fg = colors["fg"]
        tab_muted = colors["grey2"]
        tab_muted_inactive = colors["grey"]
        ntp_header_bg = colors["bg1"]

    return {
        "manifest_version": 3,
        "name": f"Dotfiles ({name})",
        "description": (
            f"Generated by dotfiles bin/theme ({theme_id}). "
            "Reload in chrome://extensions or reopen Chrome after switching themes."
        ),
        "theme": {
            "colors": {
                "frame": hex_to_rgb_list(frame_bg),
                "frame_inactive": hex_to_rgb_list(frame_inactive_bg),
                "toolbar": hex_to_rgb_list(toolbar_bg),
                "toolbar_button_icon": hex_to_rgb_list(chrome_fg),
                "tab_text": hex_to_rgb_list(chrome_fg),
                "tab_background_text": hex_to_rgb_list(tab_muted),
                "tab_background_text_inactive": hex_to_rgb_list(tab_muted_inactive),
                "background_tab": hex_to_rgb_list(frame_bg),
                "background_tab_inactive": hex_to_rgb_list(frame_inactive_bg),
                "bookmark_text": hex_to_rgb_list(chrome_fg),
                "button_background": hex_to_rgb_list(omnibox_bg),
                "omnibox_background": hex_to_rgb_list(omnibox_bg),
                "omnibox_text": hex_to_rgb_list(chrome_fg),
                "ntp_background": hex_to_rgb_list(colors["bg"]),
                "ntp_text": hex_to_rgb_list(colors["fg"]),
                "ntp_link": hex_to_rgb_list(colors["accent"]),
                "ntp_header": hex_to_rgb_list(ntp_header_bg),
            }
        },
    }


def _without_version(payload: Dict[str, Any]) -> Dict[str, Any]:
    return {k: v for k, v in payload.items() if k != "version"}


def apply_chrome_theme(
    theme_id: str,
    name: str,
    mode: str,
    raw_colors: Dict[str, str],
    home: Optional[Path] = None,
    app_path: Optional[Path] = None,
    data_home: Optional[Path] = None,
) -> Optional[Path]:
    if mode not in ("dark", "light"):
        raise ValueError(f"Invalid theme mode: {mode!r}")

    colors = {k: normalize_hex(v, k) for k, v in raw_colors.items()}

    if not is_chrome_present(home=home, app_path=app_path, data_home=data_home):
        return None

    theme_dir = chrome_theme_dir(home=home, data_home=data_home)
    theme_dir.mkdir(parents=True, exist_ok=True)
    manifest_path = theme_dir / "manifest.json"

    new_payload = build_manifest_payload(theme_id, name, mode, colors)
    existing_version: Any = None
    if manifest_path.is_file():
        try:
            loaded = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            loaded = None
        if isinstance(loaded, dict):
            existing_version = loaded.get("version")
            if _without_version(loaded) == new_payload and _parse_version(existing_version) is not None:
                return theme_dir

    version = next_version(existing_version)
    manifest = {
        "manifest_version": new_payload["manifest_version"],
        "name": new_payload["name"],
        "version": version,
        "description": new_payload["description"],
        "theme": new_payload["theme"],
    }
    write_json_atomic(manifest_path, manifest, default_mode=0o644)

    cached_pak = theme_dir / "Cached Theme.pak"
    try:
        cached_pak.unlink()
    except FileNotFoundError:
        pass

    return theme_dir


def main(argv: List[str]) -> int:
    if len(argv) not in (21, 26):
        sys.stderr.write(
            "Usage: chrome-theme.py <theme_id> <name> <mode> "
            "<bg> <bg_dim> <bg1> <bg2> <bg3> <fg> <grey> <grey2> "
            "<red> <orange> <yellow> <green> <aqua> <blue> <purple> "
            "<accent_hex> <on_accent> "
            "[<chrome_bg> <chrome_bg1> <chrome_bg2> <chrome_fg> <chrome_muted>]\n"
        )
        return 2

    theme_id, name, mode = argv[1], argv[2], argv[3]
    color_keys = (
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
    raw_colors = dict(zip(color_keys, argv[4:21]))
    if len(argv) == 26:
        chrome_keys = ("chrome_bg", "chrome_bg1", "chrome_bg2", "chrome_fg", "chrome_muted")
        raw_colors.update(dict(zip(chrome_keys, argv[21:26])))

    try:
        theme_dir = apply_chrome_theme(theme_id, name, mode, raw_colors)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        sys.stderr.write(f"Chrome theme: {exc}\n")
        return 1

    if theme_dir is not None:
        sys.stdout.write(f"{theme_dir}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
