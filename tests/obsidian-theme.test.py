#!/usr/bin/env python3
"""Unit tests for bin/obsidian-theme.py."""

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
SCRIPT = REPO / "bin" / "obsidian-theme.py"

spec = importlib.util.spec_from_file_location("obsidian_theme", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["obsidian_theme"] = mod
spec.loader.exec_module(mod)

DARK_ARGS = [
    "everforest-dark",
    "Everforest Dark",
    "dark",
    "#2d353b",
    "#232a2e",
    "#343f44",
    "#3d484d",
    "#475258",
    "#d3c6aa",
    "#7a8478",
    "#859289",
    "#e67e80",
    "#e69875",
    "#dbbc7f",
    "#a7c080",
    "#83c092",
    "#7fbbb3",
    "#d699b6",
    "#a7c080",
    "#232a2e",
]

LIGHT_ARGS = [
    "everforest-light",
    "Everforest Light",
    "light",
    "#fdf6e3",
    "#efebd4",
    "#f4f0d9",
    "#e6e2cc",
    "#bdc3af",
    "#5c6a72",
    "#a6b0a0",
    "#939f91",
    "#f85552",
    "#f57d26",
    "#dfa000",
    "#8da101",
    "#35a77c",
    "#3a94c5",
    "#df69ba",
    "#8da101",
    "#fdf6e3",
]


class ObsidianThemeTests(unittest.TestCase):
    def _raw_dict(self, args: list[str]) -> dict[str, str]:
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
        return dict(zip(keys, args[3:]))

    def test_noop_when_no_vaults_exist(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, HOME=tmp)
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *DARK_ARGS],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), "")

    def test_dark_and_light_theme_updates_vault_and_preserves_keys(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            vault = root / "Developer" / "second-brain"
            obs = vault / ".obsidian"
            obs.mkdir(parents=True)
            (obs / "appearance.json").write_text(
                json.dumps({"showRibbon": False, "enabledCssSnippets": ["custom-font"]}),
                encoding="utf-8",
            )
            (obs / "graph.json").write_text(
                json.dumps({"colorGroups": [{"query": "tag:#custom", "color": {"a": 1, "rgb": 123456}}]}),
                encoding="utf-8",
            )

            count = mod.apply_obsidian_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
            )
            self.assertEqual(count, 1)

            app = json.loads((obs / "appearance.json").read_text(encoding="utf-8"))
            self.assertEqual(app["showRibbon"], False)
            self.assertEqual(app["theme"], "obsidian")
            self.assertEqual(app["accentColor"], "#a7c080")
            self.assertEqual(app["enabledCssSnippets"], ["custom-font", "dotfiles-theme"])

            css = (obs / "snippets" / "dotfiles-theme.css").read_text(encoding="utf-8")
            self.assertIn(".theme-dark {", css)
            self.assertIn("--background-primary: #2d353b;", css)
            self.assertIn("--color-green-rgb: 167, 192, 128;", css)
            self.assertIn("--accent-h:", css)

            graph = json.loads((obs / "graph.json").read_text(encoding="utf-8"))
            by_q = {g["query"]: g["color"]["rgb"] for g in graph["colorGroups"]}
            self.assertEqual(by_q["tag:#adr"], mod.hex_to_int("#e67e80"))
            self.assertEqual(by_q["path:01-Projects"], mod.hex_to_int("#7fbbb3"))
            self.assertEqual(by_q["tag:#custom"], 123456)

            # Switch to light theme (should not duplicate snippet entry)
            mod.apply_obsidian_theme(
                LIGHT_ARGS[0],
                LIGHT_ARGS[1],
                LIGHT_ARGS[2],
                self._raw_dict(LIGHT_ARGS),
                home=root,
            )
            app2 = json.loads((obs / "appearance.json").read_text(encoding="utf-8"))
            self.assertEqual(app2["theme"], "moonstone")
            self.assertEqual(app2["accentColor"], "#8da101")
            self.assertEqual(app2["enabledCssSnippets"], ["custom-font", "dotfiles-theme"])
            css2 = (obs / "snippets" / "dotfiles-theme.css").read_text(encoding="utf-8")
            self.assertIn(".theme-light {", css2)
            self.assertIn("--background-primary: #fdf6e3;", css2)
            graph2 = json.loads((obs / "graph.json").read_text(encoding="utf-8"))
            by_q2 = {g["query"]: g["color"]["rgb"] for g in graph2["colorGroups"]}
            self.assertEqual(by_q2["tag:#adr"], mod.hex_to_int("#f85552"))
            self.assertEqual(by_q2["tag:#custom"], 123456)

    def test_multi_vault_discovery_via_obsidian_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            v1 = root / "VaultA"
            v2 = root / "VaultB"
            (v1 / ".obsidian").mkdir(parents=True)
            (v2 / ".obsidian").mkdir(parents=True)

            obs_cfg = root / "Library" / "Application Support" / "obsidian" / "obsidian.json"
            obs_cfg.parent.mkdir(parents=True)
            obs_cfg.write_text(
                json.dumps(
                    {
                        "vaults": {
                            "1": {"path": str(v1), "ts": 1},
                            "2": {"path": str(v2), "ts": 2},
                        }
                    }
                ),
                encoding="utf-8",
            )

            env = dict(os.environ, HOME=tmp)
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *DARK_ARGS],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), "2")
            self.assertTrue((v1 / ".obsidian" / "snippets" / "dotfiles-theme.css").is_file())
            self.assertTrue((v2 / ".obsidian" / "snippets" / "dotfiles-theme.css").is_file())

    def test_split_contrast_chrome_css_via_api_and_cli(self) -> None:
        atlas_args = [
            "atlas",
            "Atlas",
            "light",
            "#ede1cb",
            "#e4d5ba",
            "#dfcfaf",
            "#d2bfa0",
            "#baa585",
            "#1a1816",
            "#756756",
            "#594d40",
            "#b53824",
            "#e85d1a",
            "#8f600a",
            "#3f6344",
            "#246360",
            "#26556e",
            "#734263",
            "#e85d1a",
            "#ede1cb",
        ]
        chrome_args = ["#141312", "#1f1d1b", "#2d2a27", "#ede1cb", "#a39582"]

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            obs = root / "Developer" / "second-brain" / ".obsidian"
            obs.mkdir(parents=True)

            raw = self._raw_dict(atlas_args)
            raw.update(
                {
                    "chrome_bg": "#141312",
                    "chrome_bg1": "#1f1d1b",
                    "chrome_bg2": "#2d2a27",
                    "chrome_fg": "#ede1cb",
                    "chrome_muted": "#a39582",
                }
            )
            count = mod.apply_obsidian_theme("atlas", "Atlas", "light", raw, home=root)
            self.assertEqual(count, 1)
            css_api = (obs / "snippets" / "dotfiles-theme.css").read_text(encoding="utf-8")
            self.assertIn("--background-primary: #ede1cb;", css_api)
            self.assertIn("--interactive-accent: #e85d1a;", css_api)
            self.assertIn("--background-secondary: #141312;", css_api)
            self.assertIn(".workspace-sidedock", css_api)
            self.assertIn(".menu", css_api)

            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *atlas_args, *chrome_args],
                env=dict(os.environ, HOME=tmp),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            css_cli = (obs / "snippets" / "dotfiles-theme.css").read_text(encoding="utf-8")
            self.assertEqual(css_cli, css_api)


if __name__ == "__main__":
    unittest.main()
