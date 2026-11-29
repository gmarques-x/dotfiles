#!/usr/bin/env python3
"""Apply the selected dotfiles theme to Google Antigravity Desktop, CLI, and IDE.

Usage:
  antigravity-theme.py <theme_id> <mode> <bg> <fg> <accent_hex> <on_accent> [vscode_theme]
"""

from __future__ import annotations

import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, Optional

HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
COLOR_THEME_RE = re.compile(r'"workbench\.colorTheme"\s*:\s*"(?:[^"\\]|\\.)*"')


def normalize_hex(value: str, label: str) -> str:
    val = value.strip()
    if not HEX_RE.match(val):
        raise ValueError(f"Invalid {label} hex color: {value!r}")
    return val.upper()


def preset_for_theme(theme_id: str) -> Optional[str]:
    if theme_id == "nord":
        return "Nord"
    if theme_id.startswith("everforest-dark"):
        return "Everforest Dark"
    if theme_id.startswith("everforest-light"):
        return "Everforest Light"
    if theme_id.startswith("gruvbox-"):
        return "Gruvbox Material"
    return None


def write_text_atomic(path: Path, text: str, default_mode: int = 0o600) -> None:
    try:
        file_mode = stat.S_IMODE(path.stat().st_mode)
    except OSError:
        file_mode = default_mode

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


def write_json_atomic(path: Path, data: Dict[str, Any], default_mode: int = 0o600) -> None:
    write_text_atomic(path, json.dumps(data, indent=2, ensure_ascii=False) + "\n", default_mode)


def update_ide_settings(path: Path, vscode_theme: str) -> bool:
    text = path.read_text(encoding="utf-8")
    line = '"workbench.colorTheme": ' + json.dumps(vscode_theme, ensure_ascii=False)
    if COLOR_THEME_RE.search(text):
        new_text = COLOR_THEME_RE.sub(lambda _: line, text, count=1)
    elif text.strip().startswith("{"):
        idx = text.index("{") + 1
        if text[idx:].strip().startswith("}"):
            new_text = "{\n    " + line + "\n}\n"
        else:
            new_text = text[:idx] + "\n    " + line + "," + text[idx:]
    else:
        new_text = "{\n    " + line + "\n}\n"

    if new_text == text:
        return False
    write_text_atomic(path, new_text, default_mode=0o644)
    return True


def apply_antigravity_theme(
    theme_id: str,
    mode: str,
    bg: str,
    fg: str,
    accent: str,
    on_accent: str,
    vscode_theme: str = "",
    home: Optional[Path] = None,
) -> bool:
    if mode not in ("dark", "light"):
        raise ValueError(f"Invalid theme mode: {mode!r}")

    bg_u = normalize_hex(bg, "bg")
    fg_u = normalize_hex(fg, "fg")
    accent_u = normalize_hex(accent, "accent")
    on_accent_u = normalize_hex(on_accent, "on_accent")
    preset = preset_for_theme(theme_id)

    base = home or Path.home()
    config_path = base / ".gemini" / "config" / "config.json"
    storage_path = base / "Library" / "Application Support" / "Antigravity" / "app_storage.json"
    cli_settings_path = base / ".gemini" / "antigravity-cli" / "settings.json"
    ide_settings_path = base / "Library" / "Application Support" / "Antigravity IDE" / "User" / "settings.json"

    updated = False

    if config_path.is_file():
        data = json.loads(config_path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ValueError(f"Expected JSON object in {config_path}")
        user_settings = data.setdefault("userSettings", {})
        if not isinstance(user_settings, dict):
            raise ValueError(f"Expected object for userSettings in {config_path}")

        user_settings["themeMode"] = "THEME_MODE_DARK" if mode == "dark" else "THEME_MODE_LIGHT"
        seeds: Dict[str, str] = {
            "background": bg_u,
            "foregroundOverride": fg_u,
            "primary": accent_u,
            "primaryForegroundOverride": on_accent_u,
        }
        if preset:
            seeds["preset"] = preset
        seeds_key = "customThemeSeedsDark" if mode == "dark" else "customThemeSeedsLight"
        user_settings[seeds_key] = seeds
        write_json_atomic(config_path, data, default_mode=0o600)
        updated = True

    if storage_path.is_file():
        storage = json.loads(storage_path.read_text(encoding="utf-8"))
        if not isinstance(storage, dict):
            raise ValueError(f"Expected JSON object in {storage_path}")
        storage["hubSurfaceBackgroundColor"] = bg_u
        preset_key = "theme-preset-dark" if mode == "dark" else "theme-preset-light"
        if preset:
            storage[preset_key] = preset
        else:
            storage.pop(preset_key, None)
        write_json_atomic(storage_path, storage, default_mode=0o644)
        updated = True

    if cli_settings_path.is_file():
        cli_data = json.loads(cli_settings_path.read_text(encoding="utf-8"))
        if not isinstance(cli_data, dict):
            raise ValueError(f"Expected JSON object in {cli_settings_path}")
        if "colorScheme" in cli_data and cli_data.get("colorScheme") != "terminal":
            cli_data["colorScheme"] = "terminal"
            write_json_atomic(cli_settings_path, cli_data, default_mode=0o600)
            updated = True

    if ide_settings_path.is_file() and vscode_theme.strip():
        if update_ide_settings(ide_settings_path, vscode_theme.strip()):
            updated = True

    return updated


def main() -> int:
    if len(sys.argv) not in (7, 8):
        print(
            "Usage: antigravity-theme.py <theme_id> <mode> <bg> <fg> <accent_hex> <on_accent> [vscode_theme]",
            file=sys.stderr,
        )
        return 2
    theme_id, mode, bg, fg, accent_hex, on_accent = sys.argv[1:7]
    vscode_theme = sys.argv[7] if len(sys.argv) == 8 else ""
    try:
        if apply_antigravity_theme(theme_id, mode, bg, fg, accent_hex, on_accent, vscode_theme):
            print("updated")
        return 0
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"Antigravity theme: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
