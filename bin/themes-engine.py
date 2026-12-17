#!/usr/bin/env python3
"""14-theme switcher for Ghostty, Rex, and dotfiles CLI applications.

Python 3.9+ stdlib only. Reads dotfiles/themes/palettes.json and updates:
  1. ghostty - ghostty/themes/dotfiles-<id>, ghostty/theme.conf + SIGUSR2/OSC 11/111 reload
  2. rex     - com.superlogical.rex palette & chrome defaults + detached relaunch
  3. cli     - 12 dotfiles CLI hooks + Neovim SIGUSR1 reload

Active theme ID is recorded in $XDG_STATE_HOME/dotfiles/theme.
Does not modify macOS appearance, accent/pointer settings, or wallpaper.
"""
import binascii
import ctypes
import errno
import json
import os
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple


CANONICAL_DEFAULT = "everforest-dark"
TARGETS = ("ghostty", "rex", "cli")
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


def dot_dir() -> Path:
    return Path(__file__).resolve().parent.parent


def xdg_state_home() -> Path:
    return Path(os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state"))


def state_theme_file() -> Path:
    return xdg_state_home() / "dotfiles" / "theme"


def bin_cmd(env_name: str, default: str) -> str:
    val = os.environ.get(env_name, "").strip()
    return val or default


def atomic_write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(content)
            handle.flush()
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


def load_manifest(dot: Path) -> Tuple[List[Dict[str, Any]], Dict[str, Dict[str, Any]]]:
    manifest_path = dot / "themes" / "palettes.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    themes = data.get("themes", [])
    by_id: Dict[str, Dict[str, Any]] = {}
    for entry in themes:
        by_id[entry["id"]] = entry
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


def is_rex_running() -> bool:
    for env_key in ("THEMES_REX_RUNNING", "THEME_REX_RUNNING"):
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
        if comm.endswith("/Rex.app/Contents/MacOS/Rex") or os.path.basename(comm) == "Rex":
            return True
    return False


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


# ── Orchestrator & CLI ───────────────────────────────────────────────────────


def run_cascade(
    dot: Path,
    theme: Dict[str, Any],
    reporter: Reporter,
    only: Optional[str] = None,
    themes: Optional[List[Dict[str, Any]]] = None,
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
        "  themes <id>                   Apply theme across Ghostty, Rex & CLI apps\n"
        "  themes --json-events <id>     Apply theme emitting JSON status lines\n"
        "  themes --only <target> [<id>] Apply a single target (ghostty|rex|cli)\n"
        "  themes list                   List all 14 themes\n"
        "  themes current                Print active theme id\n"
        "  themes apply                  Re-apply active theme (fallback: everforest-dark)\n"
    )


def main(argv: List[str]) -> int:
    dot = dot_dir()
    if len(argv) >= 2 and argv[0] == "--_rex-detached-apply":
        return run_detached_rex_apply(dot, argv[1])

    themes, by_id = load_manifest(dot)

    json_events = False
    only: Optional[str] = None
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
        elif arg in ("-h", "--help", "help"):
            print(usage(), end="")
            return 0
        else:
            positional.append(arg)
        i += 1

    cmd = positional[0] if positional else ("apply" if only else "")

    if cmd in ("list", "ls"):
        cur = current_theme_id(by_id)
        for t in themes:
            marker = "  ●" if t["id"] == cur else ""
            print(f"{t['id']:<22} {t['name']}{marker}")
        return 0

    if cmd == "current":
        print(current_theme_id(by_id))
        return 0

    if cmd == "" and not only:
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
    return run_cascade(dot, by_id[tid], reporter, only=only, themes=themes)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
