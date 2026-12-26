#!/usr/bin/env python3
"""14-theme switcher for Ghostty, Rex, CLI apps, VS Code, Chrome, Antigravity, Native Apps, Wallpaper & macOS tint/pointer.

Python 3.9+ stdlib only. Reads dotfiles/themes/palettes.json (merged with user-themes.json) and updates:
  1. ghostty     - ghostty/themes/dotfiles-<id>, ghostty/theme.conf + SIGUSR2/OSC 11/111 reload
  2. rex         - com.superlogical.rex palette & chrome defaults + detached relaunch
  3. cli         - 12 dotfiles CLI hooks + Neovim SIGUSR1 reload
  4. vscode      - vscode/settings.theme.json (merged with vscode/settings.json) for instant live reload
  5. chrome      - chrome/theme/manifest.json (MV3 unpacked theme) + optional Preferences/policy sync
  6. antigravity - antigravity/theme.json, config.json, app_storage.json, agy CLI & optional IDE
  7. apps        - $XDG_STATE_HOME/dotfiles/theme.json live palette for desktop-apps suite (Core, VPN, Files, Editor, CommandCenter)
  8. wallpaper   - themes/wallpapers/<id>.jpg applied across all Spaces & Displays via WallpaperAgent
  9. macos       - Finder folder tint, Finder sidebar/system accent & black-outlined pointer fill

Active theme ID is recorded in $XDG_STATE_HOME/dotfiles/theme.
Does not modify macOS Dark/Light appearance.
"""
import binascii
import colorsys
import ctypes
from datetime import datetime, timezone
import errno
import json
import os
import plistlib
import pwd
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple


CANONICAL_DEFAULT = "everforest-dark"
TARGETS = ("ghostty", "rex", "cli", "vscode", "chrome", "antigravity", "apps", "wallpaper", "macos")
GHOSTTY_THEME_PREFIX = "dotfiles-"

LEGACY_ALIASES: Dict[str, str] = {
    "gruvbox-dark-soft": "gruvbox-dark",
    "gruvbox-dark-hard": "gruvbox-dark",
    "gruvbox-light-soft": "gruvbox-light",
    "gruvbox-light-hard": "gruvbox-light",
    "everforest-dark-medium": "everforest-dark",
    "everforest-dark-soft": "everforest-dark",
    "everforest-dark-hard": "everforest-dark",
    "everforest-light-medium": "everforest-light",
    "everforest-light-soft": "everforest-light",
    "everforest-light-hard": "everforest-light",
    "nord": "nord-dark",
    "tokyo-night": "tokyo-night-storm",
    "tokyo-night-moon": "tokyo-night-storm",
    "catppuccin": "catppuccin-macchiato",
    "catppuccin-mocha": "catppuccin-macchiato",
    "catppuccin-frappe": "catppuccin-macchiato",
    "rose-pine": "rose-pine-moon",
    "atlas": "everforest-dark",
}


def env_flag(name: str) -> bool:
    val = os.environ.get(name, "").strip().lower()
    return val not in ("", "0", "false", "no")


def dry_run_reload() -> bool:
    return env_flag("THEMES_DRY_RUN_RELOAD") or env_flag("THEME_DRY_RUN_RELOAD")


def skip_rex_relaunch() -> bool:
    return (
        env_flag("REX_NO_RELAUNCH")
        or env_flag("THEMES_NO_REX_RELAUNCH")
        or env_flag("THEME_NO_MACOS")
        or env_flag("DOTFILES_SKIP_MACOS_APPLY")
    )


def skip_wallpaper() -> bool:
    return (
        env_flag("THEMES_NO_WALLPAPER")
        or env_flag("THEME_NO_WALLPAPER")
        or env_flag("THEME_NO_MACOS")
        or env_flag("DOTFILES_SKIP_MACOS_APPLY")
    )


def skip_macos() -> bool:
    return (
        env_flag("THEMES_NO_MACOS")
        or env_flag("THEME_NO_MACOS")
        or env_flag("DOTFILES_SKIP_MACOS_APPLY")
    )


def dot_dir() -> Path:
    return Path(__file__).resolve().parent.parent


def xdg_state_home() -> Path:
    return Path(os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state"))


def xdg_data_home() -> Path:
    return Path(os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share"))


def user_themes_dir() -> Path:
    override = os.environ.get("THEMES_USER_DIR", "").strip()
    if override:
        return Path(override)
    return xdg_data_home() / "dotfiles" / "themes"


def user_themes_store_file() -> Path:
    return user_themes_dir() / "user-themes.json"


def state_theme_file() -> Path:
    return xdg_state_home() / "dotfiles" / "theme"


def state_theme_json_file() -> Path:
    return xdg_state_home() / "dotfiles" / "theme.json"


def bin_cmd(env_name: str, default: str) -> str:
    val = os.environ.get(env_name, "").strip()
    return val or default


def atomic_write_text(path: Path, content: str, preserve_mode: Optional[int] = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    file_mode: Optional[int] = None
    if preserve_mode is not None:
        try:
            file_mode = stat.S_IMODE(path.stat().st_mode)
        except OSError:
            file_mode = preserve_mode
    fd, tmp_name = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(content)
            handle.flush()
        if file_mode is not None:
            os.chmod(tmp_name, file_mode)
        os.replace(tmp_name, path)
    finally:
        if os.path.exists(tmp_name):
            try:
                os.unlink(tmp_name)
            except OSError:
                pass


def parse_hex(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.lstrip("#").strip()
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def rgb_semicolon(hex_color: str) -> str:
    r, g, b = parse_hex(hex_color)
    return f"{r};{g};{b}"


def hex_to_rgb_list(hex_color: str) -> List[int]:
    r, g, b = parse_hex(hex_color)
    return [r, g, b]


def argb_to_skcolor(alpha: int, r: int, g: int, b: int) -> int:
    unsigned = ((alpha & 0xFF) << 24) | ((r & 0xFF) << 16) | ((g & 0xFF) << 8) | (b & 0xFF)
    if unsigned & 0x80000000:
        return unsigned - 0x100000000
    return unsigned


def atomic_write_bytes(path: Path, payload: bytes, preserve_mode: Optional[int] = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    file_mode: Optional[int] = None
    if preserve_mode is not None:
        try:
            file_mode = stat.S_IMODE(path.stat().st_mode)
        except OSError:
            file_mode = preserve_mode
    fd, tmp_name = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
        if file_mode is not None:
            os.chmod(tmp_name, file_mode)
        os.replace(tmp_name, path)
    finally:
        if os.path.exists(tmp_name):
            try:
                os.unlink(tmp_name)
            except OSError:
                pass


def load_json_dict(path: Path) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
    if not path.exists():
        return {}, None
    try:
        raw = path.read_text(encoding="utf-8").strip()
    except OSError as exc:
        return None, str(exc)
    if not raw:
        return {}, None
    try:
        data = json.loads(raw)
    except ValueError as exc:
        return None, f"invalid JSON in {path.name}: {exc}"
    if not isinstance(data, dict):
        return None, f"top-level JSON in {path.name} is not an object"
    return data, None


def mix_hex(color_a: str, color_b: str, percent: int) -> str:
    ar, ag, ab = parse_hex(color_a)
    br, bg, bb = parse_hex(color_b)
    r = ar + (br - ar) * percent // 100
    g = ag + (bg - ag) * percent // 100
    b = ab + (bb - ab) * percent // 100
    return f"#{r:02x}{g:02x}{b:02x}"


def accent_hex(theme: Dict[str, Any]) -> str:
    key = theme.get("accent", "blue")
    if key == "pink":
        return str(theme["red"])
    if key == "graphite":
        return str(theme["grey"])
    return str(theme.get(key, theme["blue"]))


REQUIRED_THEME_HEX_KEYS = (
    "bg_dim",
    "bg",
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
)


def is_hex_color(value: Any) -> bool:
    if not isinstance(value, str):
        return False
    h = value.lstrip("#").strip()
    if len(h) != 6:
        return False
    try:
        int(h, 16)
        return True
    except ValueError:
        return False


def is_valid_theme_entry(entry: Any) -> bool:
    if not isinstance(entry, dict):
        return False
    tid = entry.get("id")
    name = entry.get("name")
    mode = entry.get("mode")
    if not isinstance(tid, str) or not tid.strip():
        return False
    if not isinstance(name, str) or not name.strip():
        return False
    if mode not in ("dark", "light"):
        return False
    for key in REQUIRED_THEME_HEX_KEYS:
        if not is_hex_color(entry.get(key)):
            return False
    ansi = entry.get("ansi")
    if not isinstance(ansi, list) or len(ansi) != 16 or not all(is_hex_color(c) for c in ansi):
        return False
    return True


def load_user_themes_store() -> Dict[str, Any]:
    data, err = load_json_dict(user_themes_store_file())
    if err is not None or not isinstance(data, dict):
        return {}
    return data


def load_manifest(dot: Path) -> Tuple[List[Dict[str, Any]], Dict[str, Dict[str, Any]]]:
    manifest_path = dot / "themes" / "palettes.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    themes: List[Dict[str, Any]] = []
    by_id: Dict[str, Dict[str, Any]] = {}
    for entry in data.get("themes", []):
        if not is_valid_theme_entry(entry):
            continue
        item = dict(entry)
        item["custom"] = False
        themes.append(item)
        by_id[item["id"]] = item

    user_store = load_user_themes_store()
    custom_list = user_store.get("custom_themes")
    if isinstance(custom_list, list):
        for raw_entry in custom_list:
            if not is_valid_theme_entry(raw_entry):
                continue
            cid = str(raw_entry["id"]).strip().lower()
            if cid in by_id:
                # Never allow a custom theme to shadow a built-in or earlier theme ID
                continue
            item = dict(raw_entry)
            item["id"] = cid
            item["custom"] = True
            item.setdefault("family", cid)
            item.setdefault("accent", "blue")
            item.setdefault("selection_bg", item["bg2"])
            item.setdefault("bat", "ansi")
            item.setdefault("yazi", "")
            item.setdefault("nvim_colorscheme", "habamax" if item["mode"] == "dark" else "lunaperche")
            item.setdefault("nvim_pre", "")
            item.setdefault("vim_colorscheme", "habamax" if item["mode"] == "dark" else "lunaperche")
            item.setdefault("vim_pre", "")
            item.setdefault("vim_plugin", "")
            themes.append(item)
            by_id[cid] = item

    return themes, by_id


def resolve_theme_id(raw: str, by_id: Dict[str, Dict[str, Any]]) -> Optional[str]:
    cleaned = raw.strip().lower()
    if not cleaned:
        return None
    if cleaned in by_id:
        return cleaned
    mapped = LEGACY_ALIASES.get(cleaned)
    if mapped and mapped in by_id:
        return mapped
    return None


def read_text_preset(path: Path, by_id: Dict[str, Dict[str, Any]]) -> Optional[str]:
    if not path.is_file():
        return None
    try:
        raw = path.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return resolve_theme_id(raw, by_id)


def current_theme_id(by_id: Dict[str, Dict[str, Any]]) -> str:
    candidate = read_text_preset(state_theme_file(), by_id)
    if candidate is not None:
        return candidate
    return CANONICAL_DEFAULT


class Reporter:
    def __init__(self, json_events: bool) -> None:
        self.json_events = json_events

    def emit(self, target: str, status: str, detail: str) -> None:
        if self.json_events:
            ev = {"target": target, "status": status, "detail": detail}
            print(json.dumps(ev, separators=(",", ":")), flush=True)
            return
        if status == "running":
            return
        symbol = {"done": "✓", "warn": "!", "error": "✗"}.get(status, "·")
        stream = sys.stderr if status in ("warn", "error") else sys.stdout
        print(f"  {symbol} [{target}] {detail}", file=stream, flush=True)


def run_cmd(
    args: List[str],
    timeout: float = 30.0,
    env: Optional[Dict[str, str]] = None,
) -> subprocess.CompletedProcess:
    return subprocess.run(
        args,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
        env=env,
        check=False,
    )


def find_pids_by_name(exe_name: str) -> List[int]:
    proc = run_cmd(["ps", "-A", "-o", "pid=,comm="], timeout=5.0)
    if proc.returncode != 0:
        return []
    pids: List[int] = []
    for line in proc.stdout.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) != 2:
            continue
        pid_s, comm = parts
        base = os.path.basename(comm.strip())
        if base == exe_name:
            try:
                pids.append(int(pid_s))
            except ValueError:
                pass
    return pids


def is_app_running(env_keys: Tuple[str, ...], app_suffix: str, exe_name: str) -> bool:
    for env_key in env_keys:
        override = os.environ.get(env_key, "").strip().lower()
        if override in ("1", "true", "yes"):
            return True
        if override in ("0", "false", "no"):
            return False
    proc = run_cmd(["ps", "-A", "-o", "comm="], timeout=5.0)
    if proc.returncode != 0:
        return False
    for line in proc.stdout.splitlines():
        comm = line.strip()
        if comm.endswith(app_suffix) or os.path.basename(comm) == exe_name:
            return True
    return False


def is_rex_running() -> bool:
    return is_app_running(
        ("THEMES_REX_RUNNING", "THEME_REX_RUNNING"),
        "/Rex.app/Contents/MacOS/Rex",
        "Rex",
    )


def is_chrome_running() -> bool:
    return is_app_running(
        ("THEMES_CHROME_RUNNING",),
        "/Google Chrome.app/Contents/MacOS/Google Chrome",
        "Google Chrome",
    )


def is_antigravity_running() -> bool:
    return is_app_running(
        ("THEMES_ANTIGRAVITY_RUNNING",),
        "/Antigravity.app/Contents/MacOS/Antigravity",
        "Antigravity",
    )


# ── Target 1: ghostty ────────────────────────────────────────────────────────


def repaint_ghostty_ttys(pids: List[int], bg_hex: str) -> None:
    if not pids:
        return
    proc = run_cmd(["ps", "-A", "-o", "ppid=,tty="], timeout=5.0)
    if proc.returncode != 0:
        return
    pid_set = {str(p) for p in pids}
    ttys: List[str] = []
    for line in proc.stdout.splitlines():
        parts = line.strip().split()
        if len(parts) != 2:
            continue
        ppid, tty = parts
        if ppid in pid_set and tty != "??":
            dev = f"/dev/{tty}"
            if os.path.exists(dev) and os.access(dev, os.W_OK):
                ttys.append(dev)
    if not ttys:
        return
    osc_set = f"\x1b]11;{bg_hex}\x1b\\".encode("ascii")
    for dev in ttys:
        try:
            with open(dev, "wb", buffering=0) as handle:
                handle.write(osc_set)
        except OSError:
            pass

    reset_script = (
        "import os, sys, time\n"
        "time.sleep(1.0)\n"
        "seq = b'\\x1b]111\\x1b\\\\'\n"
        "for dev in sys.argv[1:]:\n"
        "    try:\n"
        "        with open(dev, 'wb', buffering=0) as h:\n"
        "            h.write(seq)\n"
        "    except OSError:\n"
        "        pass\n"
    )
    try:
        subprocess.Popen(
            [sys.executable, "-B", "-c", reset_script, *ttys],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            close_fds=True,
        )
    except OSError:
        pass


def write_ghostty_theme_file(dot: Path, entry: Dict[str, Any]) -> str:
    tid = entry["id"]
    name = entry["name"]
    theme_name = f"{GHOSTTY_THEME_PREFIX}{tid}"
    ansi = entry["ansi"]
    sel_bg = entry.get("selection_bg", entry["bg2"])
    cursor_text = entry["bg_dim"] if entry["mode"] == "dark" else entry["bg"]

    lines = [
        f"# Generated by `themes` ({name})",
        f"background = {entry['bg']}",
        f"foreground = {entry['fg']}",
        f"cursor-color = {entry['fg']}",
        f"cursor-text = {cursor_text}",
        f"selection-background = {sel_bg}",
        f"selection-foreground = {entry['fg']}",
    ]
    for idx, color in enumerate(ansi):
        lines.append(f"palette = {idx}={color}")
    atomic_write_text(dot / "ghostty" / "themes" / theme_name, "\n".join(lines) + "\n")
    return theme_name


def apply_ghostty(
    dot: Path,
    theme: Dict[str, Any],
    themes: Optional[List[Dict[str, Any]]] = None,
) -> Tuple[str, str]:
    all_themes = themes if themes is not None else load_manifest(dot)[0]
    seen_ids = set()
    for entry in all_themes:
        write_ghostty_theme_file(dot, entry)
        seen_ids.add(entry["id"])
    if theme["id"] not in seen_ids:
        write_ghostty_theme_file(dot, theme)

    tid = theme["id"]
    name = theme["name"]
    theme_name = f"{GHOSTTY_THEME_PREFIX}{tid}"

    conf_lines = [
        f"# Generated by `themes` ({name})",
        f"theme = {theme_name}",
    ]
    atomic_write_text(dot / "ghostty" / "theme.conf", "\n".join(conf_lines) + "\n")

    if not dry_run_reload():
        pids = find_pids_by_name("ghostty")
        for pid in pids:
            try:
                os.kill(pid, signal.SIGUSR2)
            except OSError:
                pass
        repaint_ghostty_ttys(pids, theme["bg"])

    return "done", f"Wrote {len(all_themes)} ghostty/themes/{GHOSTTY_THEME_PREFIX}* files & theme.conf ({theme_name})"


# ── Target 2: rex ────────────────────────────────────────────────────────────

REX_CREATED_AT = 818985261.0
REX_UUID_NAMESPACE = uuid.UUID("7a6f82f4-18a8-4b74-9c1e-6c4e2d9b8f18")


def rex_theme_id(tid: str) -> str:
    return f"custom-{str(uuid.uuid5(REX_UUID_NAMESPACE, f'ar-suite:{tid}')).upper()}"


def hex_to_rex_srgb(hex_color: str) -> Dict[str, Any]:
    r, g, b = parse_hex(hex_color)
    return {
        "colorSpace": "srgb",
        "red": r / 255.0,
        "green": g / 255.0,
        "blue": b / 255.0,
        "alpha": 1,
    }


def xterm_palette_base() -> Dict[str, Dict[str, Any]]:
    levels = (0, 95, 135, 175, 215, 255)
    base: Dict[str, Dict[str, Any]] = {}
    for idx in range(16, 256):
        if idx < 232:
            n = idx - 16
            r = levels[n // 36]
            g = levels[(n // 6) % 6]
            b = levels[n % 6]
        else:
            v = 8 + 10 * (idx - 232)
            r = g = b = v
        base[str(idx)] = {
            "colorSpace": "srgb",
            "red": r / 255.0,
            "green": g / 255.0,
            "blue": b / 255.0,
            "alpha": 1,
        }
    return base


def build_rex_theme(
    entry: Dict[str, Any],
    palette_base: Optional[Dict[str, Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    tid = entry["id"]
    mode = entry["mode"]
    theme_id = rex_theme_id(tid)
    ghostty_file_name = f"{GHOSTTY_THEME_PREFIX}{tid}"
    cursor_text = entry["bg_dim"] if mode == "dark" else entry["bg"]
    pb = palette_base if palette_base is not None else xterm_palette_base()
    return {
        "id": theme_id,
        "name": entry["name"],
        "appearance": mode,
        "palette": {
            "background": hex_to_rex_srgb(entry["bg"]),
            "foreground": hex_to_rex_srgb(entry["fg"]),
            "cursor": hex_to_rex_srgb(entry["fg"]),
            "cursorText": hex_to_rex_srgb(cursor_text),
            "selectionBackground": hex_to_rex_srgb(entry.get("selection_bg", entry["bg2"])),
            "selectionForeground": hex_to_rex_srgb(entry["fg"]),
            "ansi": [hex_to_rex_srgb(c) for c in entry["ansi"]],
            "paletteGenerate": False,
            "paletteHarmonious": False,
            "paletteBase": pb,
            "paletteOverrides": {},
        },
        "source": {"ghosttyFile": {"fileName": ghostty_file_name}},
        "createdAt": REX_CREATED_AT,
    }


def is_preserved_user_rex_theme(
    entry: Any,
    managed_ids: Optional[Set[str]] = None,
) -> bool:
    if not isinstance(entry, dict):
        return False
    entry_id = entry.get("id")
    if not isinstance(entry_id, str) or not entry_id or entry_id.startswith(("ar-", GHOSTTY_THEME_PREFIX)):
        return False
    if managed_ids and entry_id in managed_ids:
        return False
    source = entry.get("source")
    if isinstance(source, dict):
        ghostty_file = source.get("ghosttyFile")
        if isinstance(ghostty_file, dict):
            file_name = ghostty_file.get("fileName")
            if isinstance(file_name, str) and file_name.startswith(("ar-", GHOSTTY_THEME_PREFIX)):
                return False
    palette = entry.get("palette")
    if not isinstance(palette, dict):
        return False
    bg = palette.get("background")
    return isinstance(bg, dict)


def rex_pair_theme_ids(
    theme: Dict[str, Any],
    themes: List[Dict[str, Any]],
) -> Tuple[Optional[str], Optional[str]]:
    family = theme.get("family")
    dark_id: Optional[str] = None
    light_id: Optional[str] = None
    if family:
        for entry in themes:
            if entry.get("family") == family:
                if entry.get("mode") == "dark" and dark_id is None:
                    dark_id = rex_theme_id(entry["id"])
                elif entry.get("mode") == "light" and light_id is None:
                    light_id = rex_theme_id(entry["id"])
    active_rex_id = rex_theme_id(theme["id"])
    if theme["mode"] == "dark":
        dark_id = active_rex_id
    else:
        light_id = active_rex_id
    return dark_id, light_id


def sync_cfpreferences(domain: str) -> bool:
    try:
        cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        cf_str_create = cf.CFStringCreateWithCString
        cf_str_create.argtypes = (ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32)
        cf_str_create.restype = ctypes.c_void_p
        cf_sync = cf.CFPreferencesAppSynchronize
        cf_sync.argtypes = (ctypes.c_void_p,)
        cf_sync.restype = ctypes.c_ubyte
        cf_release = cf.CFRelease
        cf_release.argtypes = (ctypes.c_void_p,)
        cf_release.restype = None

        k_cf_string_encoding_utf8 = 0x08000100
        cf_domain = cf_str_create(None, domain.encode("utf-8"), k_cf_string_encoding_utf8)
        if not cf_domain:
            return False
        try:
            return bool(cf_sync(cf_domain))
        finally:
            cf_release(cf_domain)
    except Exception:
        return False


def pgrep_rex_pids(pgrep_bin: str) -> Tuple[bool, List[int]]:
    try:
        proc = subprocess.run(
            [pgrep_bin, "-x", "Rex"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=5.0,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return False, []
    if proc.returncode != 0:
        return False, []
    pids: List[int] = []
    self_pid = os.getpid()
    for token in proc.stdout.split():
        try:
            pid = int(token)
        except ValueError:
            continue
        if pid > 1 and pid != self_pid:
            pids.append(pid)
    return True, pids


def send_sigterm(pid: int) -> None:
    if pid <= 1 or pid == os.getpid():
        return
    kill_bin = os.environ.get("KILL_BIN", "").strip()
    if kill_bin:
        try:
            subprocess.run(
                [kill_bin, "-TERM", str(pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5.0,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            pass
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        pass


def read_rex_custom_themes(defaults_bin: str, domain: str) -> List[Dict[str, Any]]:
    export_proc = subprocess.run(
        [defaults_bin, "export", domain, "-"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10.0,
        check=False,
    )
    if export_proc.returncode == 0 and export_proc.stdout:
        try:
            plist = plistlib.loads(export_proc.stdout)
            raw = plist.get("Workspace.customThemes")
            if isinstance(raw, (bytes, bytearray)):
                parsed = json.loads(raw.decode("utf-8"))
                if isinstance(parsed, list):
                    return [t for t in parsed if isinstance(t, dict)]
        except Exception:
            return []
    return []


def write_rex_custom_themes_data(
    defaults_bin: str,
    domain: str,
    payload: bytes,
) -> Optional[str]:
    theme_hex = binascii.hexlify(payload).decode("ascii")
    try:
        res = run_cmd([defaults_bin, "write", domain, "Workspace.customThemes", "-data", theme_hex], timeout=10.0)
        if res.returncode != 0:
            return (res.stderr or res.stdout).strip() or f"defaults exited {res.returncode}"
        return None
    except OSError as exc:
        if exc.errno != errno.E2BIG:
            return str(exc)

    plist: Dict[str, Any] = {}
    export_proc = subprocess.run(
        [defaults_bin, "export", domain, "-"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10.0,
        check=False,
    )
    if export_proc.returncode == 0 and export_proc.stdout:
        try:
            loaded = plistlib.loads(export_proc.stdout)
            if isinstance(loaded, dict):
                plist = loaded
        except Exception:
            plist = {}
    plist["Workspace.customThemes"] = payload
    blob = plistlib.dumps(plist, fmt=plistlib.FMT_BINARY)
    imp = subprocess.run(
        [defaults_bin, "import", domain, "-"],
        input=blob,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10.0,
        check=False,
    )
    if imp.returncode != 0:
        err = (imp.stderr or imp.stdout).decode("utf-8", errors="replace").strip()
        return err or f"defaults import exited {imp.returncode}"
    return None


def write_rex_defaults(
    theme: Dict[str, Any],
    themes: List[Dict[str, Any]],
    defaults_bin: str,
    domain: str,
) -> Optional[str]:
    pb = xterm_palette_base()
    managed = [build_rex_theme(entry, pb) for entry in themes]
    active_rex_id = rex_theme_id(theme["id"])
    if not any(t["id"] == active_rex_id for t in managed):
        managed.insert(0, build_rex_theme(theme, pb))

    managed_ids = {t["id"] for t in managed}
    existing_themes = read_rex_custom_themes(defaults_bin, domain)
    preserved_user = [t for t in existing_themes if is_preserved_user_rex_theme(t, managed_ids)]

    updated = managed + preserved_user
    payload = json.dumps(updated, separators=(",", ":")).encode("utf-8")

    err = write_rex_custom_themes_data(defaults_bin, domain, payload)
    if err is not None:
        return err

    mode = theme["mode"]
    dark_id, light_id = rex_pair_theme_ids(theme, themes)
    writes: List[List[str]] = [
        ["write", domain, "Workspace.appearance", "-string", mode],
    ]
    if dark_id is not None:
        writes.append(["write", domain, "Workspace.darkThemeID", "-string", dark_id])
        writes.append(["write", domain, "Workspace.darkUsesExtendedThemePalette", "-bool", "true"])
    if light_id is not None:
        writes.append(["write", domain, "Workspace.lightThemeID", "-string", light_id])
        writes.append(["write", domain, "Workspace.lightUsesExtendedThemePalette", "-bool", "true"])

    writes.extend(
        [
            ["write", domain, "Workspace.terminalUseThemePalette", "-bool", "true"],
            ["write", domain, "Workspace.interfaceStyle", "-string", "useTheme"],
            ["write", domain, "Workspace.windowTransparencyPercent", "-float", "0"],
            ["write", domain, "Workspace.windowBlurPercent", "-float", "0"],
            ["write", domain, "Workspace.terminalUsesDisplayP3", "-bool", "true"],
            ["write", domain, "Workspace.terminalFontName", "-string", "JetBrains Mono"],
            ["write", domain, "Workspace.terminalFontPointSize", "-float", "12"],
            ["write", domain, "Workspace.terminalFontSmoothing", "-bool", "true"],
            ["write", domain, "Workspace.terminalPaddingX", "-float", "24"],
            ["write", domain, "Workspace.terminalPaddingY", "-float", "20"],
            ["write", domain, "Workspace.terminalPaddingColor", "-string", "background"],
            ["write", domain, "Workspace.terminalCursorStyle", "-string", "block"],
            ["write", domain, "Workspace.terminalCursorStyleForced", "-bool", "true"],
            ["write", domain, "Workspace.terminalCursorBlinkIntervalMilliseconds", "-int", "0"],
            ["write", domain, "Workspace.terminalCursorBlinkUsesCustomInterval", "-bool", "false"],
            ["write", domain, "Workspace.terminalCopyOnSelect", "-bool", "true"],
            ["write", domain, "Workspace.terminalOptionKeyBehavior", "-string", "leftActsAsAlt"],
        ]
    )

    for wargs in writes:
        res = run_cmd([defaults_bin, *wargs], timeout=10.0)
        if res.returncode != 0:
            return (res.stderr or res.stdout).strip() or f"defaults exited {res.returncode}"
    return None


def run_detached_rex_apply(dot: Path, tid: str) -> int:
    themes, by_id = load_manifest(dot)
    resolved = resolve_theme_id(tid, by_id)
    if resolved is None:
        return 1
    theme = by_id[resolved]

    defaults_bin = bin_cmd("DEFAULTS_BIN", "defaults")
    osascript_bin = bin_cmd("OSASCRIPT_BIN", "osascript")
    open_bin = bin_cmd("OPEN_BIN", "open")
    pgrep_bin = bin_cmd("PGREP_BIN", "pgrep")
    domain = os.environ.get("REX_DEFAULTS_DOMAIN", "com.superlogical.rex").strip() or "com.superlogical.rex"

    allow_relaunch = not skip_rex_relaunch()

    delay_s = (
        os.environ.get("THEMES_REX_RELAUNCH_DELAY", "").strip()
        or os.environ.get("THEME_REX_RELAUNCH_DELAY", "0.25").strip()
    )
    try:
        delay = max(0.0, float(delay_s))
    except ValueError:
        delay = 0.25

    if allow_relaunch:
        if delay > 0:
            time.sleep(delay)

        osa_rc = 1
        try:
            osa = subprocess.run(
                [osascript_bin, "-e", 'tell application "Rex" to quit'],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5.0,
                check=False,
            )
            osa_rc = osa.returncode
        except (OSError, subprocess.SubprocessError):
            osa_rc = 1

        resolved_pgrep = shutil.which(pgrep_bin) or pgrep_bin
        skip_pgrep_wait = (
            delay == 0.0
            and osascript_bin != "osascript"
            and resolved_pgrep == "/usr/bin/pgrep"
        )
        if not skip_pgrep_wait:
            poll_sleep = 0.02 if delay == 0.0 else 0.05
            running = False
            pids: List[int] = []
            if osa_rc == 0:
                deadline = time.monotonic() + 0.4
                while True:
                    running, pids = pgrep_rex_pids(pgrep_bin)
                    if not running or time.monotonic() >= deadline:
                        break
                    time.sleep(poll_sleep)
            else:
                running, pids = pgrep_rex_pids(pgrep_bin)

            if running and pids:
                for pid in pids:
                    send_sigterm(pid)
                deadline = time.monotonic() + 4.0
                while True:
                    running, _ = pgrep_rex_pids(pgrep_bin)
                    if not running or time.monotonic() >= deadline:
                        break
                    time.sleep(poll_sleep)
            elif running:
                deadline = time.monotonic() + 4.0
                while time.monotonic() < deadline:
                    time.sleep(poll_sleep)
                    running, _ = pgrep_rex_pids(pgrep_bin)
                    if not running:
                        break

    write_rex_defaults(theme, themes, defaults_bin, domain)
    if defaults_bin in ("defaults", "/usr/bin/defaults") and not skip_rex_relaunch():
        sync_cfpreferences(domain)

    if allow_relaunch:
        time.sleep(0.15)
        subprocess.run(
            [open_bin, "-a", "Rex"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
    return 0


def spawn_detached_rex_apply(tid: str) -> None:
    subprocess.Popen(
        [sys.executable, "-B", str(Path(__file__).resolve()), "--_rex-detached-apply", tid],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        close_fds=True,
        env=os.environ.copy(),
    )


def apply_rex(
    theme: Dict[str, Any],
    themes: Optional[List[Dict[str, Any]]] = None,
) -> Tuple[str, str]:
    defaults_bin = bin_cmd("DEFAULTS_BIN", "defaults")
    domain = os.environ.get("REX_DEFAULTS_DOMAIN", "com.superlogical.rex").strip() or "com.superlogical.rex"
    tid = theme["id"]
    mode = theme["mode"]
    all_themes = themes if themes is not None else load_manifest(dot_dir())[0]
    rex_id = rex_theme_id(tid)

    # When Rex.app is running, quit Rex first inside a detached helper, wait for it
    # to exit, write all defaults, then relaunch Rex — preventing Rex from flushing
    # stale UserDefaults on quit and keeping callers running inside Rex alive.
    if not skip_rex_relaunch() and is_rex_running():
        try:
            spawn_detached_rex_apply(tid)
        except OSError as exc:
            return "warn", f"Could not schedule Rex quit/update/relaunch: {exc}"
        return "done", f"Scheduled Rex quit, {domain} update ({tid}, {rex_id}, {mode}) & relaunch"

    err = write_rex_defaults(theme, all_themes, defaults_bin, domain)
    if err is not None:
        return "warn", f"Could not write Rex defaults: {err}"
    if defaults_bin in ("defaults", "/usr/bin/defaults") and not skip_rex_relaunch():
        sync_cfpreferences(domain)

    return "done", f"Updated {domain} ({tid}, {rex_id}, {mode})"


# ── Target 3: cli (12 dotfiles CLI hooks) ────────────────────────────────────


def replace_theme_block(src: Path, dst: Path, block: str) -> None:
    lines = src.read_text(encoding="utf-8").splitlines()
    out: List[str] = []
    skipping = False
    for line in lines:
        if "<<< theme" in line:
            skipping = False
        if not skipping:
            out.append(line)
        if ">>> theme" in line:
            out.extend(block.splitlines())
            skipping = True
    atomic_write_text(dst, "\n".join(out) + "\n")


def apply_cli_hooks(dot: Path, theme: Dict[str, Any]) -> Tuple[str, str]:
    tid = theme["id"]
    name = theme["name"]
    mode = theme["mode"]
    accent_key = theme["accent"]
    acc_hex = accent_hex(theme)
    bg = theme["bg"]
    bg_dim = theme["bg_dim"]
    bg1 = theme["bg1"]
    bg2 = theme["bg2"]
    bg3 = theme["bg3"]
    fg = theme["fg"]
    grey = theme["grey"]
    grey2 = theme["grey2"]
    red = theme["red"]
    orange = theme["orange"]
    yellow = theme["yellow"]
    green = theme["green"]
    aqua = theme["aqua"]
    blue = theme["blue"]
    purple = theme["purple"]
    bat = theme.get("bat", "ansi") or "ansi"
    yazi = theme.get("yazi", "") or ""
    nvim_cs = theme.get("nvim_colorscheme", "habamax") or "habamax"
    nvim_pre = theme.get("nvim_pre", "") or ""
    vim_cs = theme.get("vim_colorscheme", "habamax") or "habamax"
    vim_pre = theme.get("vim_pre", "") or ""

    diff_del = theme.get("diff_del") or mix_hex(bg, red, 18)
    diff_del2 = theme.get("diff_del2") or mix_hex(bg, red, 35)
    diff_add = theme.get("diff_add") or mix_hex(bg, green, 15)
    diff_add2 = theme.get("diff_add2") or mix_hex(bg, green, 30)
    on_accent = bg_dim if mode == "dark" else bg

    # 1. zsh/theme.zsh
    ls_parts = [
        f"di=1;38;2;{rgb_semicolon(blue)}",
        f"ln=38;2;{rgb_semicolon(aqua)}",
        f"ex=38;2;{rgb_semicolon(green)}",
        f"or=38;2;{rgb_semicolon(red)}",
        f"so=38;2;{rgb_semicolon(purple)}",
        f"pi=38;2;{rgb_semicolon(yellow)}",
        f"bd=38;2;{rgb_semicolon(orange)}",
        f"cd=38;2;{rgb_semicolon(orange)}",
    ]
    ls_colors = ":".join(ls_parts)
    zsh_content = (
        f"# Generated by `themes` ({name}). Do not edit; change themes/palettes.json instead.\n"
        f"# Open shells re-read this file at their next prompt.\n"
        f"export THEME={tid} THEME_MODE={mode}\n"
        f"export BAT_THEME='{bat}'\n"
        f'export GLOW_STYLE="$XDG_CONFIG_HOME/glow/theme.json"\n'
        f"export LS_COLORS='{ls_colors}'\n"
        f'export FZF_DEFAULT_OPTS="$FZF_BASE_OPTS\n'
        f"  --color=bg:-1,bg+:{bg1},fg:{fg},fg+:{fg},hl:{green},hl+:{green}\n"
        f"  --color=info:{yellow},prompt:{aqua},pointer:{red},marker:{yellow}\n"
        f'  --color=spinner:{aqua},header:{blue},border:{bg3},gutter:-1"\n'
        f"zstyle ':completion:*' list-colors ${{(@s.:.)LS_COLORS}}\n"
        f"\n"
        f"ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg={grey2}'\n"
        f"typeset -gA ZSH_HIGHLIGHT_STYLES\n"
        f"ZSH_HIGHLIGHT_STYLES+=(\n"
        f"  command 'fg={green}' builtin 'fg={green}' alias 'fg={green}' function 'fg={green}'\n"
        f"  precommand 'fg={aqua}' reserved-word 'fg={orange}'\n"
        f"  unknown-token 'fg={red}' path 'underline'\n"
        f"  single-quoted-argument 'fg={yellow}' double-quoted-argument 'fg={yellow}'\n"
        f"  dollar-quoted-argument 'fg={yellow}' commandseparator 'fg={purple}'\n"
        f"  single-hyphen-option 'fg={blue}' double-hyphen-option 'fg={blue}'\n"
        f"  comment 'fg={grey2}' globbing 'fg={purple}'\n"
        f")\n"
    )
    atomic_write_text(dot / "zsh" / "theme.zsh", zsh_content)

    # 2 & 3. starship/theme.toml & starship/theme-plain.toml
    starship_block = (
        f"[palettes.theme]  # {name}\n"
        f'red = "{red}"\n'
        f'peach = "{orange}"\n'
        f'yellow = "{yellow}"\n'
        f'green = "{green}"\n'
        f'sapphire = "{aqua}"\n'
        f'lavender = "{blue}"\n'
        f'crust = "{on_accent}"'
    )
    replace_theme_block(dot / "starship" / "starship.toml", dot / "starship" / "theme.toml", starship_block)
    replace_theme_block(dot / "starship" / "starship-plain.toml", dot / "starship" / "theme-plain.toml", starship_block)

    # 4. eza/theme.yml
    eza_content = f"""# Generated by `themes` ({name})
colourful: true
filekinds:
  normal: {{foreground: "{fg}"}}
  directory: {{foreground: "{blue}", is_bold: true}}
  symlink: {{foreground: "{aqua}"}}
  pipe: {{foreground: "{purple}"}}
  block_device: {{foreground: "{yellow}"}}
  char_device: {{foreground: "{yellow}"}}
  socket: {{foreground: "{purple}"}}
  special: {{foreground: "{orange}"}}
  executable: {{foreground: "{green}", is_bold: true}}
  mount_point: {{foreground: "{blue}", is_underline: true}}
perms:
  user_read: {{foreground: "{yellow}"}}
  user_write: {{foreground: "{red}"}}
  user_execute_file: {{foreground: "{green}"}}
  user_execute_other: {{foreground: "{green}"}}
  group_read: {{foreground: "{yellow}"}}
  group_write: {{foreground: "{red}"}}
  group_execute: {{foreground: "{green}"}}
  other_read: {{foreground: "{yellow}"}}
  other_write: {{foreground: "{red}"}}
  other_execute: {{foreground: "{green}"}}
  special_user_file: {{foreground: "{purple}"}}
  special_other: {{foreground: "{purple}"}}
  attribute: {{foreground: "{grey2}"}}
size:
  major: {{foreground: "{fg}"}}
  minor: {{foreground: "{grey2}"}}
  number_byte: {{foreground: "{fg}"}}
  number_kilo: {{foreground: "{fg}"}}
  number_mega: {{foreground: "{fg}"}}
  number_giga: {{foreground: "{fg}"}}
  number_huge: {{foreground: "{fg}"}}
  unit_byte: {{foreground: "{grey2}"}}
  unit_kilo: {{foreground: "{grey2}"}}
  unit_mega: {{foreground: "{grey2}"}}
  unit_giga: {{foreground: "{grey2}"}}
  unit_huge: {{foreground: "{grey2}"}}
users:
  user_you: {{foreground: "{fg}"}}
  user_root: {{foreground: "{red}"}}
  user_other: {{foreground: "{grey2}"}}
  group_yours: {{foreground: "{fg}"}}
  group_other: {{foreground: "{grey2}"}}
  group_root: {{foreground: "{red}"}}
links:
  normal: {{foreground: "{aqua}"}}
  multi_link_file: {{foreground: "{orange}"}}
git:
  new: {{foreground: "{green}"}}
  modified: {{foreground: "{yellow}"}}
  deleted: {{foreground: "{red}"}}
  renamed: {{foreground: "{aqua}"}}
  typechange: {{foreground: "{purple}"}}
  ignored: {{foreground: "{grey2}"}}
  conflicted: {{foreground: "{red}"}}
git_repo:
  branch_main: {{foreground: "{green}"}}
  branch_other: {{foreground: "{yellow}"}}
  git_clean: {{foreground: "{green}"}}
  git_dirty: {{foreground: "{yellow}"}}
file_type:
  image: {{foreground: "{purple}"}}
  video: {{foreground: "{purple}"}}
  music: {{foreground: "{aqua}"}}
  lossless: {{foreground: "{aqua}"}}
  crypto: {{foreground: "{red}"}}
  document: {{foreground: "{fg}"}}
  compressed: {{foreground: "{red}"}}
  temp: {{foreground: "{grey2}"}}
  compiled: {{foreground: "{grey2}"}}
  build: {{foreground: "{yellow}", is_underline: true}}
  source: {{foreground: "{fg}"}}
  punctuation: {{foreground: "{grey2}"}}
  date: {{foreground: "{grey2}"}}
  inode: {{foreground: "{grey2}"}}
  blocks: {{foreground: "{grey2}"}}
  header: {{foreground: "{fg}", is_underline: true}}
  octal: {{foreground: "{grey2}"}}
  flags: {{foreground: "{grey2}"}}
  control_char: {{foreground: "{red}"}}
  broken_symlink: {{foreground: "{red}"}}
  broken_path_overlay: {{foreground: "{red}", is_underline: true}}
"""
    atomic_write_text(dot / "eza" / "theme.yml", eza_content)

    # 5. git/theme
    git_content = (
        f"# Generated by `themes` ({name}). Delta colours.\n"
        f"[delta]\n"
        f"\t{mode} = true\n"
        f"\tsyntax-theme = {bat}\n"
        f'\tminus-style = syntax "{diff_del}"\n'
        f'\tminus-emph-style = syntax "{diff_del2}"\n'
        f'\tplus-style = syntax "{diff_add}"\n'
        f'\tplus-emph-style = syntax "{diff_add2}"\n'
        f'\tline-numbers-minus-style = "{red}"\n'
        f'\tline-numbers-plus-style = "{green}"\n'
        f'\tline-numbers-zero-style = "{grey}"\n'
        f'\tfile-style = "{blue}" bold\n'
    )
    atomic_write_text(dot / "git" / "theme", git_content)

    # 6. lazygit/theme.yml
    lazygit_content = (
        f"# Generated by `themes` ({name})\n"
        f"gui:\n"
        f"  theme:\n"
        f'    activeBorderColor: ["{green}", bold]\n'
        f'    inactiveBorderColor: ["{bg3}"]\n'
        f'    searchingActiveBorderColor: ["{yellow}", bold]\n'
        f'    optionsTextColor: ["{blue}"]\n'
        f'    selectedLineBgColor: ["{bg1}"]\n'
        f'    inactiveViewSelectedLineBgColor: ["{bg}"]\n'
        f'    cherryPickedCommitFgColor: ["{aqua}"]\n'
        f'    cherryPickedCommitBgColor: ["{bg2}"]\n'
        f'    markedBaseCommitFgColor: ["{yellow}"]\n'
        f'    unstagedChangesColor: ["{red}"]\n'
        f'    defaultFgColor: ["{fg}"]\n'
    )
    atomic_write_text(dot / "lazygit" / "theme.yml", lazygit_content)

    # 7. nvim/lua/theme.lua (+ SIGUSR1 live reload)
    nvim_content = (
        f"-- Generated by `themes` ({name})\n"
        f"return {{\n"
        f'  background = "{mode}",\n'
        f'  colorscheme = "{nvim_cs}",\n'
        f"  setup = function() {nvim_pre} end,\n"
        f"}}\n"
    )
    atomic_write_text(dot / "nvim" / "lua" / "theme.lua", nvim_content)
    if not dry_run_reload():
        for pid in find_pids_by_name("nvim"):
            try:
                os.kill(pid, signal.SIGUSR1)
            except OSError:
                pass

    # 8. vim/theme.vim
    vim_lines = [
        f'" Generated by `themes` ({name})',
        f"set background={mode}",
    ]
    if vim_pre:
        vim_lines.append(vim_pre)
    vim_lines.append(f"silent! colorscheme {vim_cs}")
    atomic_write_text(dot / "vim" / "theme.vim", "\n".join(vim_lines) + "\n")

    # 9. atuin/themes/current.toml
    atuin_content = (
        f"# Generated by `themes` ({name})\n"
        f"[theme]\n"
        f'name = "current"\n'
        f"\n"
        f"[colors]\n"
        f'AlertInfo = "{green}"\n'
        f'AlertWarn = "{yellow}"\n'
        f'AlertError = "{red}"\n'
        f'Annotation = "{blue}"\n'
        f'Base = "{fg}"\n'
        f'Guidance = "{grey2}"\n'
        f'Important = "{orange}"\n'
        f'Title = "{green}"\n'
    )
    atomic_write_text(dot / "atuin" / "themes" / "current.toml", atuin_content)

    # 10. yazi/theme.toml + yazi/plugins/palette.yazi/main.lua
    palette_lua = (
        f"-- Generated by `themes` ({name}): colours for Yazi's header (init.lua)\n"
        f'return {{ red = "{red}", peach = "{orange}", yellow = "{yellow}", crust = "{on_accent}" }}\n'
    )
    atomic_write_text(dot / "yazi" / "plugins" / "palette.yazi" / "main.lua", palette_lua)
    flavor = ""
    if yazi:
        tail = yazi.rsplit(":", 1)[-1].rsplit("/", 1)[-1]
        if tail.endswith(".yazi"):
            tail = tail[:-5]
        if (dot / "yazi" / "flavors" / f"{tail}.yazi").is_dir():
            flavor = tail
    if flavor:
        yazi_toml = (
            f"# Generated by `themes` ({name})\n"
            f"[flavor]\n"
            f'dark = "{flavor}"\n'
            f'light = "{flavor}"\n'
        )
    else:
        yazi_toml = f"# Generated by `themes` ({name}): no flavor, so yazi uses the terminal's colours\n"
    atomic_write_text(dot / "yazi" / "theme.toml", yazi_toml)

    # 11. glow/theme.json
    glow_obj = {
        "_comment": f"Generated by `themes` ({name}). Do not edit; change themes/palettes.json instead.",
        "document": {"block_prefix": "\n", "block_suffix": "\n", "color": fg, "margin": 2},
        "block_quote": {"indent": 1, "indent_token": "│ ", "color": grey2, "italic": True},
        "paragraph": {},
        "list": {"level_indent": 2},
        "heading": {"block_suffix": "\n", "color": green, "bold": True},
        "h1": {"prefix": " ", "suffix": " ", "color": on_accent, "background_color": green, "bold": True},
        "h2": {"prefix": "## ", "color": orange},
        "h3": {"prefix": "### ", "color": yellow},
        "h4": {"prefix": "#### ", "color": green},
        "h5": {"prefix": "##### ", "color": aqua},
        "h6": {"prefix": "###### ", "color": purple, "bold": False},
        "text": {},
        "strikethrough": {"crossed_out": True},
        "emph": {"italic": True},
        "strong": {"bold": True},
        "hr": {"color": bg3, "format": "\n--------\n"},
        "item": {"block_prefix": "• "},
        "enumeration": {"block_prefix": ". ", "color": blue},
        "task": {"ticked": "[✓] ", "unticked": "[ ] "},
        "link": {"color": blue, "underline": True},
        "link_text": {"color": aqua, "bold": True},
        "image": {"color": purple, "underline": True},
        "image_text": {"color": grey2, "format": "Image: {{.text}} →"},
        "code": {"prefix": " ", "suffix": " ", "color": orange, "background_color": bg1},
        "code_block": {
            "color": fg,
            "margin": 2,
            "chroma": {
                "text": {"color": fg},
                "error": {"color": red},
                "comment": {"color": grey2, "italic": True},
                "comment_preproc": {"color": aqua},
                "keyword": {"color": red},
                "keyword_reserved": {"color": red},
                "keyword_namespace": {"color": purple},
                "keyword_type": {"color": yellow},
                "operator": {"color": orange},
                "punctuation": {"color": grey2},
                "name": {"color": fg},
                "name_builtin": {"color": green},
                "name_tag": {"color": orange},
                "name_attribute": {"color": yellow},
                "name_class": {"color": yellow},
                "name_constant": {"color": purple},
                "name_decorator": {"color": purple},
                "name_exception": {"color": red},
                "name_function": {"color": green},
                "name_other": {"color": blue},
                "literal": {"color": purple},
                "literal_number": {"color": purple},
                "literal_date": {"color": purple},
                "literal_string": {"color": aqua},
                "literal_string_escape": {"color": green},
                "generic_deleted": {"color": red},
                "generic_emph": {"italic": True},
                "generic_inserted": {"color": green},
                "generic_strong": {"bold": True},
                "generic_subheading": {"color": blue},
                "background": {"background_color": bg_dim},
            },
        },
        "table": {"color": fg},
        "definition_list": {},
        "definition_term": {"color": yellow},
        "definition_description": {"block_prefix": "\n→ "},
        "html_block": {},
        "html_span": {},
    }
    atomic_write_text(dot / "glow" / "theme.json", json.dumps(glow_obj, indent=2, ensure_ascii=False) + "\n")

    # 12. fastfetch/theme.jsonc
    meta = f"{name} · {mode}"
    if len(meta) > 37:
        meta = meta[:36] + "…"
    gap = max(1, 56 - 18 - len(meta))
    pad = " " * gap
    meta_escaped = meta.replace("\\", "\\\\").replace('"', '\\"')

    accent_gap = max(1, 24 - 3 - len(accent_key) - 7)
    accent_pad = " " * accent_gap
    page2_footer = (
        f"\\u001b[38;2;{rgb_semicolon(acc_hex)}m●  "
        f"\\u001b[38;2;{rgb_semicolon(grey2)}m{accent_key}{accent_pad}"
        f"\\u001b[38;2;{rgb_semicolon(grey)}mzen tui\\u001b[0m"
    )

    swatches = " ".join(f"\\u001b[38;2;{rgb_semicolon(c)}m███" for c in (red, orange, yellow, green, aqua, blue, purple))
    swatches += "\\u001b[0m"

    ff_block = (
        '  "logo": { "type": "none" },\n'
        '  "display": {\n'
        '    "separator": "",\n'
        '    "size": { "ndigits": 1 },\n'
        '    "percent": {\n'
        '      "type": 3,\n'
        '      "ndigits": 0,\n'
        f'      "color": {{ "green": "{green}", "yellow": "{yellow}", "red": "{red}" }}\n'
        "    },\n"
        '    "bar": {\n'
        '      "char": { "elapsed": "█", "total": "─" },\n'
        '      "border": { "left": "", "right": "" },\n'
        f'      "color": {{ "elapsed": "auto", "total": "{bg2}", "border": "{bg3}" }},\n'
        '      "width": 12\n'
        "    },\n"
        '    "color": {\n'
        f'      "keys": "{grey2}",\n'
        f'      "output": "{fg}",\n'
        f'      "title": "{fg}",\n'
        f'      "separator": "{bg3}"\n'
        "    },\n"
        '    "constants": [\n'
        '      "────────────────────────────────────────────────────────────",\n'
        f'      "  \\u001b[38;2;{rgb_semicolon(bg3)}m│\\u001b[60C│                            │\\u001b[90D\\u001b[0m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(bg3)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(acc_hex)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(aqua)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(blue)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(grey2)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(fg)}m",\n'
        f'      "\\u001b[38;2;{rgb_semicolon(grey)}m",\n'
        f'      "{meta_escaped}",\n'
        f'      "{pad}",\n'
        f'      "{swatches}",\n'
        f'      "  \\u001b[38;2;{rgb_semicolon(bg3)}m│\\u001b[60C│  \\u001b[38;2;{rgb_semicolon(aqua)}m",\n'
        f'      "  \\u001b[38;2;{rgb_semicolon(bg3)}m│\\u001b[90D\\u001b[0m",\n'
        f'      "{page2_footer}"\n'
        "    ]\n"
        "  },"
    )
    replace_theme_block(dot / "fastfetch" / "config.jsonc", dot / "fastfetch" / "theme.jsonc", ff_block)

    # Optional bat cache rebuild for custom themes (non-fatal, skipped during dry-run/CI)
    if bat != "ansi" and not dry_run_reload() and not skip_rex_relaunch():
        bat_bin = shutil.which("bat")
        if bat_bin:
            listed = run_cmd([bat_bin, "--list-themes"], timeout=5.0)
            if listed.returncode == 0 and bat not in listed.stdout.splitlines():
                run_cmd([bat_bin, "cache", "--build"], timeout=15.0)

    return "done", f"Updated 12 CLI tool theme files ({tid})"


# ── Target 4: vscode ─────────────────────────────────────────────────────────

VSCODE_MANAGED_SCOPES = ("[Dark Modern]", "[Light Modern]")


def build_vscode_theme_overlay(theme: Dict[str, Any]) -> Tuple[str, Dict[str, Any], Dict[str, Any]]:
    mode = theme["mode"]
    base_theme = "Dark Modern" if mode == "dark" else "Light Modern"
    scope = f"[{base_theme}]"

    acc = accent_hex(theme)
    bg = theme["bg"]
    bg_dim = theme["bg_dim"]
    bg1 = theme["bg1"]
    bg2 = theme["bg2"]
    bg3 = theme["bg3"]
    fg = theme["fg"]
    grey = theme["grey"]
    grey2 = theme["grey2"]
    red = theme["red"]
    orange = theme["orange"]
    yellow = theme["yellow"]
    green = theme["green"]
    aqua = theme["aqua"]
    blue = theme["blue"]
    purple = theme["purple"]
    sel_bg = theme.get("selection_bg", bg2)
    ansi = theme["ansi"]
    on_accent = bg_dim if mode == "dark" else bg
    diff_del = theme.get("diff_del") or mix_hex(bg, red, 18)
    diff_add = theme.get("diff_add") or mix_hex(bg, green, 15)
    acc_hover = mix_hex(acc, fg, 15) if mode == "dark" else mix_hex(acc, bg_dim, 15)

    colors: Dict[str, str] = {
        "focusBorder": acc,
        "foreground": fg,
        "descriptionForeground": grey2,
        "icon.foreground": fg,
        "widget.border": bg2,
        "titleBar.activeBackground": bg_dim,
        "titleBar.activeForeground": fg,
        "titleBar.inactiveBackground": bg_dim,
        "titleBar.inactiveForeground": grey,
        "titleBar.border": bg2,
        "menu.background": bg1,
        "menu.foreground": fg,
        "menu.selectionBackground": acc,
        "menu.selectionForeground": on_accent,
        "menu.separatorBackground": bg2,
        "menu.border": bg2,
        "activityBar.background": bg_dim,
        "activityBar.foreground": acc,
        "activityBar.inactiveForeground": grey,
        "activityBar.activeBorder": acc,
        "activityBar.border": bg2,
        "activityBarBadge.background": acc,
        "activityBarBadge.foreground": on_accent,
        "sideBar.background": bg_dim,
        "sideBar.foreground": fg,
        "sideBar.border": bg2,
        "sideBarTitle.foreground": fg,
        "sideBarSectionHeader.background": bg1,
        "sideBarSectionHeader.foreground": fg,
        "sideBarSectionHeader.border": bg2,
        "list.activeSelectionBackground": bg2,
        "list.activeSelectionForeground": fg,
        "list.inactiveSelectionBackground": bg1,
        "list.inactiveSelectionForeground": fg,
        "list.hoverBackground": bg1,
        "list.highlightForeground": acc,
        "editorGroup.border": bg2,
        "editorGroupHeader.tabsBackground": bg_dim,
        "editorGroupHeader.tabsBorder": bg2,
        "tab.inactiveBackground": bg_dim,
        "tab.inactiveForeground": grey,
        "tab.activeBackground": bg,
        "tab.activeForeground": fg,
        "tab.activeBorderTop": acc,
        "tab.border": bg2,
        "tab.hoverBackground": bg1,
        "statusBar.background": bg_dim,
        "statusBar.foreground": fg,
        "statusBar.border": bg2,
        "statusBar.noFolderBackground": bg_dim,
        "statusBar.debuggingBackground": orange,
        "statusBar.debuggingForeground": on_accent,
        "statusBarItem.remoteBackground": acc,
        "statusBarItem.remoteForeground": on_accent,
        "statusBarItem.hoverBackground": bg1,
        "panel.background": bg_dim,
        "panel.border": bg2,
        "panelTitle.activeBorder": acc,
        "panelTitle.activeForeground": fg,
        "panelTitle.inactiveForeground": grey,
        "quickInput.background": bg1,
        "quickInput.foreground": fg,
        "quickInputList.focusBackground": bg2,
        "quickInputList.focusForeground": fg,
        "input.background": bg1,
        "input.foreground": fg,
        "input.border": bg3,
        "input.placeholderForeground": grey,
        "dropdown.background": bg1,
        "dropdown.foreground": fg,
        "dropdown.border": bg3,
        "button.background": acc,
        "button.foreground": on_accent,
        "button.hoverBackground": acc_hover,
        "badge.background": acc,
        "badge.foreground": on_accent,
        "notifications.background": bg1,
        "notifications.foreground": fg,
        "notifications.border": bg2,
        "editor.background": bg,
        "editor.foreground": fg,
        "editorGutter.background": bg,
        "editorGutter.addedBackground": green,
        "editorGutter.modifiedBackground": blue,
        "editorGutter.deletedBackground": red,
        "editorLineNumber.foreground": grey,
        "editorLineNumber.activeForeground": acc,
        "editor.lineHighlightBackground": bg1,
        "editor.selectionBackground": sel_bg,
        "editor.findMatchBackground": f"{yellow}55",
        "editor.findMatchHighlightBackground": f"{yellow}33",
        "editorCursor.foreground": acc,
        "editorWidget.background": bg1,
        "editorWidget.border": bg3,
        "diffEditor.insertedTextBackground": f"{diff_add}88",
        "diffEditor.removedTextBackground": f"{diff_del}88",
        "breadcrumb.background": bg,
        "breadcrumb.foreground": grey2,
        "breadcrumb.focusForeground": fg,
        "breadcrumb.activeSelectionForeground": acc,
        "gitDecoration.addedResourceForeground": green,
        "gitDecoration.modifiedResourceForeground": yellow,
        "gitDecoration.deletedResourceForeground": red,
        "gitDecoration.untrackedResourceForeground": aqua,
        "gitDecoration.ignoredResourceForeground": grey,
        "textLink.foreground": blue,
        "textLink.activeForeground": aqua,
        "terminal.background": bg,
        "terminal.foreground": fg,
        "terminalCursor.foreground": fg,
        "terminal.selectionBackground": sel_bg,
        "terminal.ansiBlack": ansi[0],
        "terminal.ansiRed": ansi[1],
        "terminal.ansiGreen": ansi[2],
        "terminal.ansiYellow": ansi[3],
        "terminal.ansiBlue": ansi[4],
        "terminal.ansiMagenta": ansi[5],
        "terminal.ansiCyan": ansi[6],
        "terminal.ansiWhite": ansi[7],
        "terminal.ansiBrightBlack": ansi[8],
        "terminal.ansiBrightRed": ansi[9],
        "terminal.ansiBrightGreen": ansi[10],
        "terminal.ansiBrightYellow": ansi[11],
        "terminal.ansiBrightBlue": ansi[12],
        "terminal.ansiBrightMagenta": ansi[13],
        "terminal.ansiBrightCyan": ansi[14],
        "terminal.ansiBrightWhite": ansi[15],
    }

    tokens: Dict[str, Any] = {
        "comments": grey,
        "strings": green,
        "functions": blue,
        "keywords": red,
        "types": yellow,
        "numbers": purple,
        "variables": fg,
        "textMateRules": [
            {"scope": ["keyword.operator", "storage.modifier"], "settings": {"foreground": orange}},
            {"scope": ["constant.language", "constant.numeric"], "settings": {"foreground": purple}},
            {"scope": ["entity.name.tag", "punctuation.definition.tag"], "settings": {"foreground": red}},
            {"scope": ["entity.other.attribute-name"], "settings": {"foreground": yellow}},
            {"scope": ["support.type.property-name", "variable.other.property"], "settings": {"foreground": aqua}},
            {"scope": ["punctuation"], "settings": {"foreground": grey2}},
            {"scope": ["markup.heading"], "settings": {"foreground": acc, "fontStyle": "bold"}},
        ],
    }

    return base_theme, {scope: colors}, {scope: tokens}


def merge_vscode_settings(
    base_data: Dict[str, Any],
    existing_data: Dict[str, Any],
    theme: Dict[str, Any],
) -> Dict[str, Any]:
    merged: Dict[str, Any] = dict(base_data)
    for key, val in existing_data.items():
        if key not in ("workbench.colorTheme", "workbench.colorCustomizations", "editor.tokenColorCustomizations"):
            merged[key] = val

    base_theme, color_overlay, token_overlay = build_vscode_theme_overlay(theme)

    existing_colors = existing_data.get("workbench.colorCustomizations")
    merged_colors: Dict[str, Any] = {}
    if isinstance(existing_colors, dict):
        for k, v in existing_colors.items():
            if k not in VSCODE_MANAGED_SCOPES:
                merged_colors[k] = v
    merged_colors.update(color_overlay)

    existing_tokens = existing_data.get("editor.tokenColorCustomizations")
    merged_tokens: Dict[str, Any] = {}
    if isinstance(existing_tokens, dict):
        for k, v in existing_tokens.items():
            if k not in VSCODE_MANAGED_SCOPES:
                merged_tokens[k] = v
    merged_tokens.update(token_overlay)

    merged["workbench.colorTheme"] = base_theme
    merged["workbench.colorCustomizations"] = merged_colors
    merged["editor.tokenColorCustomizations"] = merged_tokens
    return merged


def apply_vscode(dot: Path, theme: Dict[str, Any]) -> Tuple[str, str]:
    tid = theme["id"]
    base_path = dot / "vscode" / "settings.json"
    themed_path = dot / "vscode" / "settings.theme.json"

    base_data, base_err = load_json_dict(base_path)
    if base_err is not None or base_data is None:
        return "warn", f"Skipped VS Code base settings: {base_err}"

    existing_data, existing_err = load_json_dict(themed_path)
    if existing_err is not None or existing_data is None:
        existing_data = {}

    user_override = os.environ.get("VSCODE_USER_SETTINGS_PATH", "").strip()
    user_settings = (
        Path(user_override)
        if user_override
        else Path.home() / "Library" / "Application Support" / "Code" / "User" / "settings.json"
    )

    # Preserve settings if the live user file is a standalone file (not symlinked yet)
    if user_settings.exists() and not user_settings.is_symlink():
        live_data, live_err = load_json_dict(user_settings)
        if live_err is None and live_data is not None:
            merged_existing = dict(existing_data)
            merged_existing.update(live_data)
            existing_data = merged_existing

    merged = merge_vscode_settings(base_data, existing_data, theme)
    serialized = json.dumps(merged, indent=2, ensure_ascii=False) + "\n"
    atomic_write_text(themed_path, serialized)

    linked_note = ""
    if user_settings.is_symlink():
        try:
            target = Path(os.path.realpath(str(user_settings)))
        except OSError:
            target = None
        if target == base_path.resolve():
            # Migrate legacy symlink from tracked vscode/settings.json to generated settings.theme.json
            user_settings.unlink()
            os.symlink(str(themed_path), str(user_settings))
            linked_note = " & migrated User/settings.json symlink"
        elif target == themed_path.resolve():
            linked_note = " (live via User/settings.json symlink)"
    elif user_settings.exists():
        atomic_write_text(user_settings, serialized)
        linked_note = " & updated User/settings.json"
    elif user_settings.parent.is_dir():
        os.symlink(str(themed_path), str(user_settings))
        linked_note = " & linked User/settings.json"

    return "done", f"Wrote vscode/settings.theme.json ({tid}, {merged['workbench.colorTheme']}){linked_note}"


# ── Target 5: chrome ─────────────────────────────────────────────────────────


def next_chrome_manifest_version(manifest_path: Path) -> str:
    minor = 0
    patch = 0
    if manifest_path.is_file():
        existing, err = load_json_dict(manifest_path)
        if err is None and isinstance(existing, dict):
            raw_ver = existing.get("version")
            if isinstance(raw_ver, str):
                parts = raw_ver.split(".")
                if len(parts) == 3 and all(p.isdigit() for p in parts):
                    minor = int(parts[1])
                    patch = int(parts[2])
    patch += 1
    if patch > 65000:
        minor += 1
        patch = 1
    return f"1.{minor}.{patch}"


def build_chrome_manifest(
    theme: Dict[str, Any],
    version: str = "1.0.1",
) -> Dict[str, Any]:
    tid = theme["id"]
    name = theme["name"]
    acc = accent_hex(theme)
    bg = theme["bg"]
    bg_dim = theme["bg_dim"]
    bg1 = theme["bg1"]
    bg2 = theme["bg2"]
    fg = theme["fg"]
    grey = theme["grey"]
    grey2 = theme["grey2"]

    frame_inactive = mix_hex(bg_dim, bg, 35)
    return {
        "manifest_version": 3,
        "name": f"Dotfiles — {name}",
        "version": version,
        "description": f"Generated by dotfiles themes ({tid})",
        "theme": {
            "colors": {
                "frame": hex_to_rgb_list(bg_dim),
                "frame_inactive": hex_to_rgb_list(frame_inactive),
                "frame_incognito": hex_to_rgb_list(bg_dim),
                "frame_incognito_inactive": hex_to_rgb_list(frame_inactive),
                "toolbar": hex_to_rgb_list(bg),
                "toolbar_text": hex_to_rgb_list(fg),
                "toolbar_button_icon": hex_to_rgb_list(fg),
                "tab_text": hex_to_rgb_list(fg),
                "tab_background_text": hex_to_rgb_list(grey2),
                "tab_background_text_inactive": hex_to_rgb_list(grey),
                "tab_background_text_incognito": hex_to_rgb_list(grey2),
                "background_tab": hex_to_rgb_list(bg_dim),
                "background_tab_inactive": hex_to_rgb_list(frame_inactive),
                "bookmark_text": hex_to_rgb_list(fg),
                "omnibox_background": hex_to_rgb_list(bg1),
                "omnibox_text": hex_to_rgb_list(fg),
                "ntp_background": hex_to_rgb_list(bg),
                "ntp_text": hex_to_rgb_list(fg),
                "ntp_link": hex_to_rgb_list(acc),
                "ntp_header": hex_to_rgb_list(bg1),
                "button_background": hex_to_rgb_list(bg2),
            },
            "properties": {
                "ntp_background_alignment": "bottom",
            },
        },
    }


def apply_chrome(
    dot: Path,
    theme: Dict[str, Any],
    themes: Optional[List[Dict[str, Any]]] = None,
) -> Tuple[str, str]:
    tid = theme["id"]
    mode = theme["mode"]
    theme_dir = dot / "chrome" / "theme"
    manifest_path = theme_dir / "manifest.json"
    version = next_chrome_manifest_version(manifest_path)
    manifest = build_chrome_manifest(theme, version=version)
    atomic_write_text(manifest_path, json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")

    extras: List[str] = []
    cached_pak = theme_dir / "Cached Theme.pak"
    if cached_pak.exists():
        try:
            cached_pak.unlink()
            extras.append("cleared Cached Theme.pak; restart Chrome to apply")
        except OSError:
            pass

    # Optional managed policy plist update (only when already user-writable or explicitly overridden)
    policy_override = os.environ.get("CHROME_POLICY_PLIST", "").strip()
    policy_candidates = (
        [Path(policy_override)]
        if policy_override
        else [
            Path("/Library/Managed Preferences/com.google.Chrome.plist"),
            Path("/Library/Preferences/com.google.Chrome.plist"),
        ]
    )
    for plist_path in policy_candidates:
        can_write = (
            (plist_path.exists() and os.access(str(plist_path), os.W_OK))
            or (bool(policy_override) and plist_path.parent.is_dir() and os.access(str(plist_path.parent), os.W_OK))
        )
        if not can_write:
            continue
        plist_data: Dict[str, Any] = {}
        if plist_path.exists():
            try:
                loaded = plistlib.loads(plist_path.read_bytes())
                if isinstance(loaded, dict):
                    plist_data = loaded
            except Exception:
                plist_data = {}
        plist_data["BrowserThemeColor"] = theme["bg"]
        try:
            atomic_write_bytes(plist_path, plistlib.dumps(plist_data, fmt=plistlib.FMT_BINARY))
            extras.append("updated BrowserThemeColor policy")
            if not dry_run_reload() and not skip_rex_relaunch() and is_chrome_running():
                open_bin = bin_cmd("OPEN_BIN", "open")
                run_cmd(
                    [open_bin, "-a", "Google Chrome", "--args", "--refresh-platform-policy", "--no-startup-window"],
                    timeout=5.0,
                )
        except OSError:
            pass
        break

    # Best-effort Chrome Default/Preferences native theme sync when Chrome is closed and accessible
    user_data_override = os.environ.get("CHROME_USER_DATA_DIR", "").strip()
    chrome_dir = (
        Path(user_data_override)
        if user_data_override
        else Path.home() / "Library" / "Application Support" / "Google" / "Chrome"
    )
    prefs_path = chrome_dir / "Default" / "Preferences"
    if not is_chrome_running():
        try:
            if prefs_path.is_file() and os.access(str(prefs_path), os.R_OK | os.W_OK):
                prefs, prefs_err = load_json_dict(prefs_path)
                if prefs_err is None and prefs is not None:
                    browser_obj = prefs.get("browser")
                    if not isinstance(browser_obj, dict):
                        browser_obj = {}
                        prefs["browser"] = browser_obj
                    theme_obj = browser_obj.get("theme")
                    if not isinstance(theme_obj, dict):
                        theme_obj = {}
                        browser_obj["theme"] = theme_obj
                    r, g, b = parse_hex(accent_hex(theme))
                    theme_obj["color_scheme2"] = 2 if mode == "dark" else 1
                    theme_obj["user_color2"] = argb_to_skcolor(255, r, g, b)
                    theme_obj["color_variant2"] = 1
                    atomic_write_text(prefs_path, json.dumps(prefs, separators=(",", ":"), ensure_ascii=False))
                    extras.append("synced Default/Preferences")
        except OSError:
            pass

    suffix = f" ({'; '.join(extras)})" if extras else " (load ~/.config/chrome/theme once in chrome://extensions)"
    return "done", f"Wrote chrome/theme/manifest.json ({tid}, v{version}){suffix}"


# ── Target 6: antigravity ────────────────────────────────────────────────────


def antigravity_preset_for_theme(theme_id: str) -> Optional[str]:
    if theme_id in ("nord", "nord-dark"):
        return "Nord"
    if theme_id.startswith("everforest-dark"):
        return "Everforest Dark"
    if theme_id.startswith("everforest-light"):
        return "Everforest Light"
    if theme_id.startswith("gruvbox-"):
        return "Gruvbox Material"
    return None


def apply_antigravity(dot: Path, theme: Dict[str, Any]) -> Tuple[str, str]:
    tid = theme["id"]
    mode = theme["mode"]
    acc = accent_hex(theme)
    bg_u = theme["bg"].upper()
    fg_u = theme["fg"].upper()
    acc_u = acc.upper()
    on_accent_u = (theme["bg_dim"] if mode == "dark" else theme["bg"]).upper()
    preset = antigravity_preset_for_theme(tid)

    payload = {
        "id": tid,
        "name": theme["name"],
        "mode": mode,
        "accent": theme.get("accent", "blue"),
        "accent_hex": acc,
        "hubSurfaceBackgroundColor": bg_u,
        "preset": preset,
        "cliColorScheme": "terminal",
        "colors": {
            "bg_dim": theme["bg_dim"],
            "bg": theme["bg"],
            "bg1": theme["bg1"],
            "bg2": theme["bg2"],
            "bg3": theme["bg3"],
            "fg": theme["fg"],
            "grey": theme["grey"],
            "grey2": theme["grey2"],
            "red": theme["red"],
            "orange": theme["orange"],
            "yellow": theme["yellow"],
            "green": theme["green"],
            "aqua": theme["aqua"],
            "blue": theme["blue"],
            "purple": theme["purple"],
        },
    }
    atomic_write_text(dot / "antigravity" / "theme.json", json.dumps(payload, indent=2, ensure_ascii=False) + "\n")

    updated: List[str] = ["antigravity/theme.json"]
    notes: List[str] = []

    # 1. Antigravity Desktop config (~/.gemini/config/config.json)
    cfg_override = os.environ.get("ANTIGRAVITY_CONFIG_PATH", "").strip()
    cfg_path = (
        Path(cfg_override)
        if cfg_override
        else Path.home() / ".gemini" / "config" / "config.json"
    )
    if cfg_path.is_file() or bool(cfg_override):
        cfg_data, cfg_err = load_json_dict(cfg_path)
        if cfg_err is not None or cfg_data is None:
            notes.append(f"skipped config.json ({cfg_err})")
        else:
            user_settings = cfg_data.get("userSettings")
            if user_settings is None:
                user_settings = {}
                cfg_data["userSettings"] = user_settings
            if not isinstance(user_settings, dict):
                notes.append("skipped config.json (userSettings is not an object)")
            else:
                user_settings["themeMode"] = "THEME_MODE_DARK" if mode == "dark" else "THEME_MODE_LIGHT"
                seeds: Dict[str, str] = {
                    "background": bg_u,
                    "foregroundOverride": fg_u,
                    "primary": acc_u,
                    "primaryForegroundOverride": on_accent_u,
                }
                if preset:
                    seeds["preset"] = preset
                seeds_key = "customThemeSeedsDark" if mode == "dark" else "customThemeSeedsLight"
                user_settings[seeds_key] = seeds
                atomic_write_text(
                    cfg_path,
                    json.dumps(cfg_data, indent=2, ensure_ascii=False) + "\n",
                    preserve_mode=0o600,
                )
                updated.append(f"config.json ({user_settings['themeMode']})")

    # 2. Antigravity Desktop storage (~/Library/Application Support/Antigravity/app_storage.json)
    app_override = os.environ.get("ANTIGRAVITY_APP_STORAGE_PATH", "").strip()
    app_storage = (
        Path(app_override)
        if app_override
        else Path.home() / "Library" / "Application Support" / "Antigravity" / "app_storage.json"
    )
    if app_storage.is_file():
        app_data, app_err = load_json_dict(app_storage)
        if app_err is not None or app_data is None:
            notes.append(f"skipped app_storage.json ({app_err})")
        else:
            app_data["hubSurfaceBackgroundColor"] = bg_u
            preset_key = "theme-preset-dark" if mode == "dark" else "theme-preset-light"
            if preset:
                app_data[preset_key] = preset
            else:
                app_data.pop(preset_key, None)
            atomic_write_text(
                app_storage,
                json.dumps(app_data, indent=2, ensure_ascii=False) + "\n",
                preserve_mode=0o644,
            )
            updated.append(f"app_storage.json ({bg_u})")
            if is_antigravity_running():
                notes.append("reopen Antigravity if open to apply")

    # 3. Antigravity CLI (~/.gemini/antigravity-cli/settings.json)
    cli_override = os.environ.get("AGY_CLI_SETTINGS_PATH", "").strip()
    cli_settings = (
        Path(cli_override)
        if cli_override
        else Path.home() / ".gemini" / "antigravity-cli" / "settings.json"
    )
    if cli_settings.exists() or cli_settings.parent.is_dir() or bool(cli_override):
        cli_data, cli_err = load_json_dict(cli_settings)
        if cli_err is not None or cli_data is None:
            notes.append(f"skipped agy CLI settings ({cli_err})")
        else:
            if cli_data.get("colorScheme") != "terminal":
                cli_data["colorScheme"] = "terminal"
                atomic_write_text(
                    cli_settings,
                    json.dumps(cli_data, indent=2, ensure_ascii=False) + "\n",
                    preserve_mode=0o600,
                )
            updated.append("agy CLI (colorScheme=terminal)")

    # 4. Antigravity IDE (optional VS Code-based User/settings.json)
    ide_override = os.environ.get("ANTIGRAVITY_IDE_SETTINGS_PATH", "").strip()
    ide_settings = (
        Path(ide_override)
        if ide_override
        else Path.home() / "Library" / "Application Support" / "Antigravity IDE" / "User" / "settings.json"
    )
    if ide_settings.exists() or ide_settings.parent.is_dir() or bool(ide_override):
        ide_data, ide_err = load_json_dict(ide_settings)
        if ide_err is not None or ide_data is None:
            notes.append(f"skipped Antigravity IDE settings ({ide_err})")
        else:
            merged_ide = merge_vscode_settings({}, ide_data, theme)
            atomic_write_text(
                ide_settings,
                json.dumps(merged_ide, indent=2, ensure_ascii=False) + "\n",
                preserve_mode=0o644,
            )
            updated.append("Antigravity IDE settings")

    detail = f"Updated {', '.join(updated)} ({tid})"
    if notes:
        detail += f" [{'; '.join(notes)}]"
    return "done", detail


# ── Target 7: apps (native Dotfiles apps live theme.json) ────────────────────


def apply_native_apps(theme: Dict[str, Any]) -> Tuple[str, str]:
    tid = theme["id"]
    payload = {
        "id": tid,
        "name": theme["name"],
        "mode": theme["mode"],
        "accent": theme.get("accent", "blue"),
        "accent_hex": accent_hex(theme),
        "bg_dim": theme["bg_dim"],
        "bg": theme["bg"],
        "bg1": theme["bg1"],
        "bg2": theme["bg2"],
        "bg3": theme["bg3"],
        "fg": theme["fg"],
        "grey": theme["grey"],
        "grey2": theme["grey2"],
        "red": theme["red"],
        "orange": theme["orange"],
        "yellow": theme["yellow"],
        "green": theme["green"],
        "aqua": theme["aqua"],
        "blue": theme["blue"],
        "purple": theme["purple"],
        "selection_bg": theme.get("selection_bg", theme["bg2"]),
    }
    target_path = state_theme_json_file()
    atomic_write_text(target_path, json.dumps(payload, indent=2, ensure_ascii=False) + "\n")
    return "done", f"Wrote {target_path.name} for native Dotfiles apps ({tid}, {theme['mode']})"


# ── Target 8: wallpaper (macOS WallpaperAgent across all Spaces & Displays) ─


def resolve_relative_wallpaper(raw: str, primary_root: Path, secondary_root: Path) -> Optional[Path]:
    cleaned = raw.strip()
    if not cleaned:
        return None
    p = Path(cleaned)
    if p.is_absolute():
        return p if p.is_file() else None
    for root in (primary_root, secondary_root):
        candidate = root / p
        if candidate.is_file():
            return candidate
    return None


def wallpaper_path_for_theme(
    dot: Path,
    theme: Dict[str, Any],
    override_path: Optional[str] = None,
) -> Optional[Path]:
    if override_path:
        explicit = Path(override_path).expanduser()
        if explicit.is_file():
            return explicit

    themes_dir = dot / "themes"
    u_dir = user_themes_dir()
    tid = theme["id"]

    # 1. Per-theme user shelf selection in $XDG_DATA_HOME/dotfiles/themes/user-themes.json
    user_store = load_user_themes_store()
    shelves = user_store.get("shelves")
    if isinstance(shelves, dict):
        shelf = shelves.get(tid)
        if isinstance(shelf, dict):
            selected = shelf.get("selected")
            if isinstance(selected, str) and selected.strip() and selected.strip().lower() != "default":
                found = resolve_relative_wallpaper(selected, u_dir, themes_dir)
                if found is not None:
                    return found

    # 2. Theme manifest wallpaper field (custom themes resolve user dir first, built-ins resolve repo dir first)
    raw = str(theme.get("wallpaper") or "").strip()
    if raw:
        if theme.get("custom"):
            found = resolve_relative_wallpaper(raw, u_dir, themes_dir)
        else:
            found = resolve_relative_wallpaper(raw, themes_dir, u_dir)
        if found is not None:
            return found

    # 3. Convention fallback in repo or user wallpapers directory
    for root in (themes_dir, u_dir):
        for ext in (".jpg", ".jpeg", ".png", ".heic", ".webp"):
            candidate = root / "wallpapers" / f"{tid}{ext}"
            if candidate.is_file():
                return candidate
    return None


def set_wallpaper_desktop_entry(entry: Dict[str, Any], desktop: Dict[str, Any]) -> None:
    # A linked wallpaper serves as both desktop and screen saver. Keep its
    # screen saver when assigning a separate static desktop image.
    if "Linked" in entry:
        entry["Idle"] = entry.pop("Linked")
    entry["Desktop"] = desktop
    entry["Type"] = "individual" if "Idle" in entry else "desktop"


def apply_wallpaper(
    dot: Path,
    theme: Dict[str, Any],
    override_path: Optional[str] = None,
) -> Tuple[str, str]:
    tid = theme["id"]
    image = wallpaper_path_for_theme(dot, theme, override_path=override_path)
    if image is None:
        return "warn", f"Wallpaper image missing for {tid}"

    if skip_wallpaper():
        return "done", f"Skipped wallpaper apply ({image.name})"

    store_override = os.environ.get("WALLPAPER_STORE_PATH", "").strip()
    store = (
        Path(store_override)
        if store_override
        else Path.home()
        / "Library"
        / "Application Support"
        / "com.apple.wallpaper"
        / "Store"
        / "Index.plist"
    )
    if not store.is_file():
        return "warn", f"macOS wallpaper store not found ({store}); skipped {image.name}"

    try:
        index = plistlib.loads(store.read_bytes())
    except (OSError, plistlib.InvalidFileException, ValueError) as exc:
        return "warn", f"Could not read macOS wallpaper store: {exc}"

    if not isinstance(index, dict) or not {"AllSpacesAndDisplays", "Spaces", "Displays"} <= set(index.keys()):
        return "warn", "Unrecognized macOS wallpaper store format"

    resolved_image = image.resolve()
    config = {"type": "imageFile", "url": {"relative": resolved_image.as_uri()}}
    choice = {
        "Provider": "com.apple.wallpaper.choice.image",
        "Files": [],
        "Configuration": plistlib.dumps(config, fmt=plistlib.FMT_BINARY),
    }
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    # WallpaperAgent stores Fill Screen placement under the ID "Crop".
    options = {"values": {"placement": {"picker": {"_0": {"id": "Crop"}}}}}
    desktop = {
        "Content": {
            "Choices": [choice],
            "Shuffle": "$null",
            "EncodedOptionValues": plistlib.dumps(options, fmt=plistlib.FMT_BINARY),
        },
        "LastSet": now,
        "LastUse": now,
    }

    if not isinstance(index.get("AllSpacesAndDisplays"), dict):
        index["AllSpacesAndDisplays"] = {}
    set_wallpaper_desktop_entry(index["AllSpacesAndDisplays"], desktop)

    entries: List[Any] = [index.get("SystemDefault")]
    displays = index.get("Displays")
    if isinstance(displays, dict):
        entries.extend(displays.values())
    spaces = index.get("Spaces")
    if isinstance(spaces, dict):
        for space in spaces.values():
            if not isinstance(space, dict):
                continue
            entries.append(space.get("Default"))
            space_displays = space.get("Displays")
            if isinstance(space_displays, dict):
                entries.extend(space_displays.values())
    for entry in entries:
        if isinstance(entry, dict) and ("Desktop" in entry or "Linked" in entry):
            set_wallpaper_desktop_entry(entry, desktop)

    try:
        payload = plistlib.dumps(index, fmt=plistlib.FMT_BINARY, sort_keys=False)
        atomic_write_bytes(store, payload, preserve_mode=0o600)
    except (OSError, plistlib.InvalidFileException, ValueError) as exc:
        return "warn", f"Could not write macOS wallpaper store: {exc}"

    if dry_run_reload():
        return "done", f"Updated wallpaper store for {image.name} (dry-run reload)"

    killall_bin = bin_cmd("KILLALL_BIN", "killall")
    user = pwd.getpwuid(os.getuid()).pw_name
    reloaded = run_cmd([killall_bin, "-u", user, "WallpaperAgent"], timeout=10.0)
    if reloaded.returncode != 0:
        err = (reloaded.stderr or reloaded.stdout).strip()
        if "No matching processes" in err:
            return "done", f"Updated wallpaper store for {image.name} (WallpaperAgent not running)"
        return "warn", f"Updated wallpaper store for {image.name}, but WallpaperAgent reload failed: {err or reloaded.returncode}"

    return "done", f"Applied wallpaper {image.name} across all Spaces & Displays"


# ── Target 9: macos (Finder folder tint & mouse pointer fill/outline) ────────


def post_distributed_notification(name: str) -> None:
    try:
        cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        cf_center = cf.CFNotificationCenterGetDistributedCenter
        cf_center.argtypes = ()
        cf_center.restype = ctypes.c_void_p

        cf_str = cf.CFStringCreateWithCString
        cf_str.argtypes = (ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32)
        cf_str.restype = ctypes.c_void_p

        cf_post = cf.CFNotificationCenterPostNotification
        cf_post.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ubyte)
        cf_post.restype = None

        cf_release = cf.CFRelease
        cf_release.argtypes = (ctypes.c_void_p,)
        cf_release.restype = None

        center = cf_center()
        if not center:
            return
        k_utf8 = 0x08000100
        cf_name = cf_str(None, name.encode("utf-8"), k_utf8)
        if not cf_name:
            return
        try:
            cf_post(center, cf_name, None, None, 1)
        finally:
            cf_release(cf_name)
    except Exception:
        pass


MACOS_ACCENT_NAMES: Dict[int, str] = {
    -1: "Graphite",
    0: "Red",
    1: "Orange",
    2: "Yellow",
    3: "Green",
    4: "Blue",
    5: "Purple",
    6: "Pink",
}


def nearest_macos_accent(hex_color: str) -> Tuple[int, str]:
    """Map an arbitrary hex accent color to macOS's nearest NSUserAccentColor key (-1..6)."""
    r, g, b = parse_hex(hex_color)
    h, s, _v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
    if s < 0.14:
        return -1, MACOS_ACCENT_NAMES[-1]
    deg = (h * 360.0) % 360.0
    if deg < 15.0 or deg >= 350.0:
        code = 0  # Red
    elif deg < 42.0:
        code = 1  # Orange
    elif deg < 65.0:
        code = 2  # Yellow
    elif deg < 165.0:
        code = 3  # Green
    elif deg < 250.0:
        code = 4  # Blue
    elif deg < 295.0:
        code = 5  # Purple
    else:
        code = 6  # Pink
    return code, MACOS_ACCENT_NAMES[code]


def _apply_macos_folder_tint_native(r: float, g: float, b: float) -> bool:
    """Apply exact custom RGB Finder folder tint via SkyLight SLSIconAppearanceConfiguration.save()."""
    if sys.platform != "darwin":
        return False
    try:
        objc = ctypes.CDLL("/usr/lib/libobjc.A.dylib")
        ctypes.CDLL("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")
        ctypes.CDLL("/System/Library/Frameworks/AppKit.framework/AppKit")
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")

        objc.objc_getClass.argtypes = [ctypes.c_char_p]
        objc.objc_getClass.restype = ctypes.c_void_p
        objc.sel_registerName.argtypes = [ctypes.c_char_p]
        objc.sel_registerName.restype = ctypes.c_void_p

        cls = objc.objc_getClass(b"SLSIconAppearanceConfiguration")
        if not cls:
            return False

        msg_send_addr = ctypes.cast(objc.objc_msgSend, ctypes.c_void_p).value
        msg_id = ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)(msg_send_addr)
        msg_set_u32 = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint32)(msg_send_addr)
        msg_set_ptr = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)(msg_send_addr)
        msg_void = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p)(msg_send_addr)

        cfg = msg_id(cls, objc.sel_registerName(b"fetchCurrentIconAppearanceConfiguration"))
        if not cfg:
            return False

        cg.CGColorCreateSRGB.argtypes = [ctypes.c_double, ctypes.c_double, ctypes.c_double, ctypes.c_double]
        cg.CGColorCreateSRGB.restype = ctypes.c_void_p
        cg.CGColorRelease.argtypes = [ctypes.c_void_p]
        cg.CGColorRelease.restype = None

        col = cg.CGColorCreateSRGB(r, g, b, 1.0)
        if not col:
            return False
        try:
            # SLSIconAppearanceTintColorName 10 == "Other / Choose Color..."
            msg_set_u32(cfg, objc.sel_registerName(b"setIconTintColorName:"), 10)
            msg_set_ptr(cfg, objc.sel_registerName(b"setOtherIconTintColor:"), col)
            msg_void(cfg, objc.sel_registerName(b"save"))
        finally:
            cg.CGColorRelease(col)
        return True
    except Exception:
        return False


def _apply_macos_system_accent_native(accent_code: int) -> bool:
    """Apply macOS System Accent Color (colors Finder sidebar icons & controls live) via AppKit."""
    if sys.platform != "darwin":
        return False
    try:
        ak = ctypes.CDLL("/System/Library/Frameworks/AppKit.framework/AppKit")
        set_accent = ak.NSColorSetUserAccentColor
        set_accent.argtypes = [ctypes.c_int64, ctypes.c_bool]
        set_accent.restype = None
        set_accent(accent_code, True)
        return True
    except Exception:
        return False


def _apply_macos_pointer_native(r: float, g: float, b: float) -> bool:
    """Apply live mouse pointer fill + black outline via HIServices/UniversalAccess (matches System Settings)."""
    if sys.platform != "darwin":
        return False
    try:
        hi = ctypes.CDLL(
            "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"
        )
        ua = ctypes.CDLL("/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess")
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")

        cg.CGColorCreateSRGB.argtypes = [ctypes.c_double, ctypes.c_double, ctypes.c_double, ctypes.c_double]
        cg.CGColorCreateSRGB.restype = ctypes.c_void_p
        cg.CGColorRelease.argtypes = [ctypes.c_void_p]
        cg.CGColorRelease.restype = None

        set_overridden = hi._AXInterfaceSetCursorIsOverridden
        set_overridden.argtypes = [ctypes.c_bool]
        set_overridden.restype = None

        set_fill = hi._AXInterfaceSetCursorColorFill
        set_fill.argtypes = [ctypes.c_void_p]
        set_fill.restype = None

        set_outline = hi._AXInterfaceSetCursorColorOutline
        set_outline.argtypes = [ctypes.c_void_p]
        set_outline.restype = None

        unreg = ua.AXFCursorUnregisterAll
        unreg.argtypes = []
        unreg.restype = None

        reg = ua.AXFCursorRegisterAll
        reg.argtypes = []
        reg.restype = None

        fill = cg.CGColorCreateSRGB(r, g, b, 1.0)
        outline = cg.CGColorCreateSRGB(0.0, 0.0, 0.0, 1.0)
        if not fill or not outline:
            if fill:
                cg.CGColorRelease(fill)
            if outline:
                cg.CGColorRelease(outline)
            return False
        try:
            set_overridden(True)
            set_fill(fill)
            set_outline(outline)
            unreg()
            reg()
        finally:
            cg.CGColorRelease(fill)
            cg.CGColorRelease(outline)
        post_distributed_notification("AXInterfaceCursorStatusDidChangeNotification")
        return True
    except Exception:
        return False


def apply_macos(theme: Dict[str, Any]) -> Tuple[str, str]:
    acc_key = theme.get("accent", "blue")
    acc_hex = accent_hex(theme)
    if skip_macos():
        return "done", f"Skipped Finder tint, sidebar accent & pointer color ({acc_key} {acc_hex})"

    defaults_bin = bin_cmd("DEFAULTS_BIN", "defaults")
    killall_bin = bin_cmd("KILLALL_BIN", "killall")
    is_live_macos = (
        sys.platform == "darwin"
        and not dry_run_reload()
        and defaults_bin in ("defaults", "/usr/bin/defaults")
    )

    r_i, g_i, b_i = parse_hex(acc_hex)
    r_f = r_i / 255.0
    g_f = g_i / 255.0
    b_f = b_i / 255.0
    rf = f"{r_f:.6f}"
    gf = f"{g_f:.6f}"
    bf = f"{b_f:.6f}"
    tint = f"{rf} {gf} {bf} 1.000000"
    sys_accent_code, sys_accent_name = nearest_macos_accent(acc_hex)

    warnings: List[str] = []

    # 1. Finder folder tint (exact custom RGB via SLSIconAppearanceConfiguration, with defaults fallback)
    if is_live_macos and _apply_macos_folder_tint_native(r_f, g_f, b_f):
        pass
    else:
        folder_writes = [
            [defaults_bin, "write", "NSGlobalDomain", "AppleIconAppearanceCustomTintColor", "-string", tint],
            [defaults_bin, "write", "NSGlobalDomain", "AppleIconAppearanceTintColor", "-string", "Other"],
        ]
        folder_ok = True
        for cmd in folder_writes:
            res = run_cmd(cmd, timeout=10.0)
            if res.returncode != 0:
                folder_ok = False
                err = (res.stderr or res.stdout).strip()
                warnings.append(f"Finder folder tint failed: {err or res.returncode}")
                break
        if folder_ok and is_live_macos:
            sync_cfpreferences("NSGlobalDomain")
            post_distributed_notification("AppleColorPreferencesChangedNotification")

    # 2. Finder sidebar icons & macOS system accent color (nearest system accent via AppKit)
    if is_live_macos and _apply_macos_system_accent_native(sys_accent_code):
        pass
    else:
        res = run_cmd(
            [defaults_bin, "write", "NSGlobalDomain", "AppleAccentColor", "-int", str(sys_accent_code)],
            timeout=10.0,
        )
        if res.returncode != 0:
            err = (res.stderr or res.stdout).strip()
            warnings.append(f"macOS system accent failed: {err or res.returncode}")
        elif is_live_macos:
            sync_cfpreferences("NSGlobalDomain")
            post_distributed_notification("AppleColorPreferencesChangedNotification")

    # 3. Mouse pointer fill (theme accent RGB) + crisp black outline
    if is_live_macos:
        ua_plist = Path.home() / "Library" / "Preferences" / "com.apple.universalaccess.plist"
        # com.apple.universalaccess is protected by macOS Full Disk Access (MACL/TCC).
        # Verify write permission before calling HIServices so silent cfprefsd rejections are surfaced.
        can_write_ua = os.access(str(ua_plist), os.W_OK) if ua_plist.exists() else True
        if can_write_ua:
            probe = run_cmd(
                [defaults_bin, "write", "com.apple.universalaccess", "cursorIsCustomized", "-bool", "true"],
                timeout=10.0,
            )
            can_write_ua = probe.returncode == 0

        if can_write_ua:
            if not _apply_macos_pointer_native(r_f, g_f, b_f):
                warnings.append("Mouse pointer update failed via Accessibility framework")
        else:
            warnings.append(
                "Grant Full Disk Access to Core (or terminal) in System Settings → Privacy & Security to update pointer color"
            )
    else:
        pointer_writes = [
            [defaults_bin, "write", "com.apple.universalaccess", "cursorIsCustomized", "-bool", "true"],
            [
                defaults_bin,
                "write",
                "com.apple.universalaccess",
                "cursorOutline",
                "-dict",
                "red", "-float", "0.000000",
                "green", "-float", "0.000000",
                "blue", "-float", "0.000000",
                "alpha", "-float", "1.000000",
            ],
            [
                defaults_bin,
                "write",
                "com.apple.universalaccess",
                "cursorFill",
                "-dict",
                "red", "-float", rf,
                "green", "-float", gf,
                "blue", "-float", bf,
                "alpha", "-float", "1.000000",
            ],
        ]
        pointer_ok = True
        for cmd in pointer_writes:
            res = run_cmd(cmd, timeout=10.0)
            if res.returncode != 0:
                pointer_ok = False
                break
        if pointer_ok:
            if not dry_run_reload():
                user = pwd.getpwuid(os.getuid()).pw_name
                run_cmd([killall_bin, "-u", user, "universalaccessd"], timeout=5.0)
        else:
            warnings.append(
                "Grant Full Disk Access to Core (or terminal) in System Settings → Privacy & Security to update pointer color"
            )

    if warnings:
        return "warn", "; ".join(warnings)
    return "done", f"Applied Finder folders ({acc_hex}), sidebar ({sys_accent_name}) & black-outlined pointer"


# ── Orchestrator & CLI ───────────────────────────────────────────────────────


def run_cascade(
    dot: Path,
    theme: Dict[str, Any],
    reporter: Reporter,
    only: Optional[str] = None,
    themes: Optional[List[Dict[str, Any]]] = None,
    wallpaper_override: Optional[str] = None,
) -> int:
    if only is None:
        atomic_write_text(state_theme_file(), f"{theme['id']}\n")

    selected = [only] if only else list(TARGETS)
    had_error = False

    for target in selected:
        reporter.emit(target, "running", f"Applying {theme['id']}...")
        try:
            if target == "ghostty":
                status, detail = apply_ghostty(dot, theme, themes=themes)
            elif target == "rex":
                status, detail = apply_rex(theme, themes=themes)
            elif target == "cli":
                status, detail = apply_cli_hooks(dot, theme)
            elif target == "vscode":
                status, detail = apply_vscode(dot, theme)
            elif target == "chrome":
                status, detail = apply_chrome(dot, theme, themes=themes)
            elif target == "antigravity":
                status, detail = apply_antigravity(dot, theme)
            elif target == "apps":
                status, detail = apply_native_apps(theme)
            elif target == "wallpaper":
                status, detail = apply_wallpaper(dot, theme, override_path=wallpaper_override)
            elif target == "macos":
                status, detail = apply_macos(theme)
            else:
                status, detail = "error", f"Unknown target: {target}"
        except Exception as exc:
            status, detail = "error", str(exc)
        if status == "error":
            had_error = True
        reporter.emit(target, status, detail)

    return 1 if had_error else 0


def usage() -> str:
    return (
        "Usage:\n"
        "  themes <id>                       Apply theme across Ghostty, Rex, CLI, VS Code, Chrome, Antigravity, Native Apps, Wallpaper & macOS\n"
        "  themes --json-events <id>         Apply theme emitting JSON status lines\n"
        "  themes --only <target> [<id>]     Apply a single target (ghostty|rex|cli|vscode|chrome|antigravity|apps|wallpaper|macos)\n"
        "  themes --wallpaper <path> [<id>]  Override wallpaper image path when applying\n"
        "  themes list                       List built-in and custom themes\n"
        "  themes current                    Print active theme id\n"
        "  themes apply                      Re-apply active theme (fallback: everforest-dark)\n"
    )


def main(argv: List[str]) -> int:
    dot = dot_dir()
    if len(argv) >= 2 and argv[0] == "--_rex-detached-apply":
        return run_detached_rex_apply(dot, argv[1])

    themes, by_id = load_manifest(dot)

    json_events = False
    only: Optional[str] = None
    wallpaper_override: Optional[str] = None
    positional: List[str] = []

    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--json-events":
            json_events = True
        elif arg == "--only":
            i += 1
            if i >= len(argv):
                print("Missing value for --only", file=sys.stderr)
                return 2
            only = argv[i].strip()
            if only not in TARGETS:
                print(f"Unknown target '{only}'. Valid: {', '.join(TARGETS)}", file=sys.stderr)
                return 2
        elif arg == "--wallpaper":
            i += 1
            if i >= len(argv):
                print("Missing value for --wallpaper", file=sys.stderr)
                return 2
            wallpaper_override = argv[i].strip()
        elif arg in ("-h", "--help", "help"):
            print(usage(), end="")
            return 0
        else:
            positional.append(arg)
        i += 1

    cmd = positional[0] if positional else ("apply" if (only or wallpaper_override) else "")

    if cmd in ("list", "ls"):
        cur = current_theme_id(by_id)
        for t in themes:
            marker = "  ●" if t["id"] == cur else ""
            suffix = "  (custom)" if t.get("custom") else ""
            print(f"{t['id']:<22} {t['name']}{suffix}{marker}")
        return 0

    if cmd == "current":
        print(current_theme_id(by_id))
        return 0

    if cmd == "" and not only and not wallpaper_override:
        print(usage(), end="")
        return 0

    if cmd == "apply":
        tid = current_theme_id(by_id)
    else:
        tid = resolve_theme_id(cmd, by_id)
        if tid is None:
            print(f"Unknown theme '{cmd}'. Run 'themes list' to see available themes.", file=sys.stderr)
            return 1

    reporter = Reporter(json_events=json_events)
    if not json_events:
        print(f"Applying theme: {by_id[tid]['name']} ({tid})", flush=True)
    return run_cascade(
        dot,
        by_id[tid],
        reporter,
        only=only,
        themes=themes,
        wallpaper_override=wallpaper_override,
    )


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
