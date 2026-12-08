#!/usr/bin/env python3
"""Unit tests for bin/claude-theme.py."""

from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SCRIPT = REPO / "bin" / "claude-theme.py"

spec = importlib.util.spec_from_file_location("claude_theme", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["claude_theme"] = mod
spec.loader.exec_module(mod)

ARGS = [
    "nord", "Nord", "dark", "#2e3440", "#242933", "#3b4252", "#434c5e", "#4c566a",
    "#d8dee9", "#616e88", "#7b88a1", "#bf616a", "#d08770", "#ebcb8b", "#a3be8c",
    "#8fbcbb", "#81a1c1", "#b48ead", "#81a1c1", "#2e3440",
]


def run(args, config_home):
    env = dict(os.environ, XDG_CONFIG_HOME=config_home)
    return subprocess.run([sys.executable, "-B", str(SCRIPT)] + args, env=env,
                          capture_output=True, text=True)


class BuildPaletteTests(unittest.TestCase):
    def test_maps_positional_args_and_lowercases_hex(self):
        args = list(ARGS)
        args[3] = "#2E3440"
        palette = mod.build_palette(args)
        self.assertEqual(palette["bg"], "#2e3440")
        self.assertEqual(palette["accent"], "#81a1c1")
        self.assertEqual(palette["mode"], "dark")

    def test_ignores_trailing_chrome_args(self):
        palette = mod.build_palette(ARGS + ["#111111"] * 5)
        self.assertEqual(len(palette), len(mod.KEYS))

    def test_rejects_short_args_bad_hex_and_bad_mode(self):
        with self.assertRaises(ValueError):
            mod.build_palette(ARGS[:10])
        bad = list(ARGS)
        bad[3] = "blue"
        with self.assertRaises(ValueError):
            mod.build_palette(bad)
        bad = list(ARGS)
        bad[2] = "sepia"
        with self.assertRaises(ValueError):
            mod.build_palette(bad)


class InstallTests(unittest.TestCase):
    def test_installs_mod_and_palette(self):
        with tempfile.TemporaryDirectory() as home:
            result = run(ARGS, home)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), "Nord")
            dest = Path(home) / "dotfiles" / "claude-mod" / "dotfiles-palette"
            for rel in (".claude-plugin/plugin.json", "hooks/hooks.json", "hooks/register.ts",
                        "hooks/palette.ts", "hooks/make-colors.js"):
                self.assertTrue((dest / rel).is_file(), rel)
            palette = json.loads((dest / "palette.json").read_text())
            self.assertEqual(palette["fg"], "#d8dee9")

    def test_identical_rerun_leaves_files_untouched(self):
        with tempfile.TemporaryDirectory() as home:
            run(ARGS, home)
            dest = Path(home) / "dotfiles" / "claude-mod" / "dotfiles-palette"
            before = {p: p.stat().st_mtime_ns for p in dest.rglob("*") if p.is_file()}
            run(ARGS, home)
            after = {p: p.stat().st_mtime_ns for p in dest.rglob("*") if p.is_file()}
            self.assertEqual(before, after)

    def test_theme_switch_rewrites_only_the_palette(self):
        with tempfile.TemporaryDirectory() as home:
            run(ARGS, home)
            dest = Path(home) / "dotfiles" / "claude-mod" / "dotfiles-palette"
            register = (dest / "hooks" / "register.ts").stat().st_mtime_ns
            other = list(ARGS)
            other[0], other[1], other[3] = "x", "X", "#000000"
            run(other, home)
            self.assertEqual(register, (dest / "hooks" / "register.ts").stat().st_mtime_ns)
            self.assertEqual(json.loads((dest / "palette.json").read_text())["bg"], "#000000")

    def test_bad_input_exits_nonzero_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as home:
            result = run(ARGS[:5], home)
            self.assertEqual(result.returncode, 2)
            self.assertFalse((Path(home) / "dotfiles").exists())

    def test_print_dir(self):
        with tempfile.TemporaryDirectory() as home:
            result = run(["--print-dir"], home)
            self.assertEqual(result.stdout.strip(), str(Path(home) / "dotfiles" / "claude-mod" / "dotfiles-palette"))


if __name__ == "__main__":
    unittest.main()
