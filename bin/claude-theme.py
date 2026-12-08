#!/usr/bin/env python3
"""Apply the selected dotfiles theme to the Claude desktop app.

Claude desktop has no theme file; it takes themes from a Claude mod. This installs the
`dotfiles-palette` mod (shipped in `claude/dotfiles-palette/`) into
`~/.config/dotfiles/claude-mod/dotfiles-palette/` and writes the palette beside it as
`palette.json`. The mod re-reads that file every few seconds, so a theme switch reaches a
running session; the palette-to-Claude-colors mapping lives in the mod (`hooks/palette.ts`).

Load the mod in Claude by adding its folder to `CLAUDE_CODE_PLUGIN_DIRS` (see README note
printed by `--print-dir`).

Usage:
  claude-theme.py <theme_id> <name> <mode> <bg> <bg_dim> <bg1> <bg2> <bg3> \
    <fg> <grey> <grey2> <red> <orange> <yellow> <green> <aqua> <blue> <purple> \
    <accent_hex> <on_accent> [<chrome_*> ...]
  claude-theme.py --print-dir
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
from pathlib import Path
from typing import Dict, List

HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
REPO = Path(__file__).resolve().parent.parent
TEMPLATE = REPO / "claude" / "dotfiles-palette"
KEYS = [
    "id", "name", "mode", "bg", "bg_dim", "bg1", "bg2", "bg3", "fg", "grey", "grey2",
    "red", "orange", "yellow", "green", "aqua", "blue", "purple", "accent", "on_accent",
]
HEX_KEYS = KEYS[3:]


def target_dir() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "dotfiles" / "claude-mod" / "dotfiles-palette"


def build_palette(args: List[str]) -> Dict[str, str]:
    if len(args) < len(KEYS):
        raise ValueError(f"expected {len(KEYS)} arguments, got {len(args)}")
    palette = dict(zip(KEYS, args[: len(KEYS)]))
    if palette["mode"] not in ("dark", "light"):
        raise ValueError(f"Invalid mode: {palette['mode']!r}")
    for key in HEX_KEYS:
        if not HEX_RE.match(palette[key]):
            raise ValueError(f"Invalid {key} hex color: {palette[key]!r}")
        palette[key] = palette[key].lower()
    return palette


def write_if_changed(path: Path, data: bytes) -> bool:
    """Atomic write that leaves an identical file untouched (a rewrite reloads the mod)."""
    if path.is_file() and path.read_bytes() == data:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".tmp-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
    return True


def install_mod(dest: Path) -> None:
    for src in sorted(TEMPLATE.rglob("*")):
        if src.is_file():
            write_if_changed(dest / src.relative_to(TEMPLATE), src.read_bytes())


def main(argv: List[str]) -> int:
    if argv[:1] == ["--print-dir"]:
        print(target_dir())
        return 0
    try:
        palette = build_palette(argv)
    except ValueError as exc:
        print(f"claude-theme: {exc}", file=sys.stderr)
        return 2
    dest = target_dir()
    install_mod(dest)
    write_if_changed(dest / "palette.json", (json.dumps(palette, indent=2) + "\n").encode())
    print(palette["name"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
