#!/usr/bin/env python3
"""Unit tests for bin/mailspring-theme.py."""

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
SCRIPT = REPO / "bin" / "mailspring-theme.py"

spec = importlib.util.spec_from_file_location("mailspring_theme", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["mailspring_theme"] = mod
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


class MailspringThemeTests(unittest.TestCase):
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

    def test_noop_when_mailspring_not_present(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing_app = root / "MissingMailspring.app"
            updated = mod.apply_mailspring_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=missing_app,
            )
            self.assertFalse(updated)
            self.assertFalse((root / "Library" / "Application Support" / "Mailspring").exists())

    def test_dark_and_light_theme_writes_package_preserves_config_and_clears_cache(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cfg_dir = root / "Library" / "Application Support" / "Mailspring"
            cfg_dir.mkdir(parents=True)
            (cfg_dir / "config.json").write_text(
                json.dumps(
                    {
                        "*": {
                            "core": {
                                "theme": "ui-light",
                                "workspace": {"mode": "split"},
                            },
                            "identity": {"id": "abc"},
                        }
                    }
                ),
                encoding="utf-8",
            )
            less_cache = cfg_dir / "compile-cache" / "less"
            less_cache.mkdir(parents=True)
            (less_cache / "stale.json").write_text("{}", encoding="utf-8")

            updated = mod.apply_mailspring_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=root / "Missing.app",
            )
            self.assertTrue(updated)
            self.assertFalse(less_cache.exists())

            cfg = json.loads((cfg_dir / "config.json").read_text(encoding="utf-8"))
            self.assertEqual(cfg["*"]["core"]["theme"], "dotfiles-theme")
            self.assertEqual(cfg["*"]["core"]["workspace"], {"mode": "split"})
            self.assertEqual(cfg["*"]["identity"], {"id": "abc"})

            pkg_dir = cfg_dir / "packages" / "dotfiles-theme"
            pkg_json = json.loads((pkg_dir / "package.json").read_text(encoding="utf-8"))
            self.assertEqual(pkg_json["name"], "dotfiles-theme")
            self.assertEqual(pkg_json["theme"], "ui")
            self.assertIn("Everforest Dark", pkg_json["displayName"])

            ui_less = (pkg_dir / "styles" / "ui-variables.less").read_text(encoding="utf-8")
            self.assertIn("@import 'base/ui-variables';", ui_less)
            self.assertIn("@background-primary: #2d353b;", ui_less)
            self.assertIn("@accent-primary: #a7c080;", ui_less)
            self.assertIn("@list-focused-bg: #414b46;", ui_less)
            self.assertIn("box-shadow: inset 3px 0 0 @accent-primary;", ui_less)
            self.assertIn("filter: invert(100%);", ui_less)

            colors_less = (pkg_dir / "styles" / "theme-colors.less").read_text(encoding="utf-8")
            self.assertIn("@panel-background-color: #2d353b;", colors_less)

            # Switch to light mode: should drop dark icon inversion rules
            mod.apply_mailspring_theme(
                LIGHT_ARGS[0],
                LIGHT_ARGS[1],
                LIGHT_ARGS[2],
                self._raw_dict(LIGHT_ARGS),
                home=root,
                app_path=root / "Missing.app",
            )
            ui_less_light = (pkg_dir / "styles" / "ui-variables.less").read_text(encoding="utf-8")
            self.assertIn("@background-primary: #fdf6e3;", ui_less_light)
            self.assertNotIn("filter: invert(100%);", ui_less_light)

    def test_triggers_when_app_bundle_exists_without_config_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_app = root / "Mailspring.app"
            fake_app.mkdir()

            updated = mod.apply_mailspring_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=fake_app,
            )
            self.assertTrue(updated)
            cfg_dir = root / "Library" / "Application Support" / "Mailspring"
            cfg = json.loads((cfg_dir / "config.json").read_text(encoding="utf-8"))
            self.assertEqual(cfg["*"]["env"], "production")
            self.assertEqual(cfg["*"]["core"]["theme"], "dotfiles-theme")
            self.assertIn("composer-mail-merge", cfg["*"]["core"]["disabledPackages"])
            self.assertTrue((cfg_dir / "keymap.json").is_file())

    def test_rejects_invalid_hex_or_mode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = list(DARK_ARGS)
            bad[3] = "not-a-hex"
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *bad],
                env=dict(os.environ, HOME=tmp),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertNotEqual(res.returncode, 0)

            with self.assertRaises(ValueError):
                mod.apply_mailspring_theme(
                    DARK_ARGS[0],
                    DARK_ARGS[1],
                    "sepia",
                    self._raw_dict(DARK_ARGS),
                    home=root,
                    app_path=root / "Missing.app",
                )

    def test_recovers_from_corrupt_config_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cfg_dir = root / "Library" / "Application Support" / "Mailspring"
            cfg_dir.mkdir(parents=True)
            (cfg_dir / "config.json").write_text("{corrupt", encoding="utf-8")

            updated = mod.apply_mailspring_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=root / "Missing.app",
            )
            self.assertTrue(updated)
            cfg = json.loads((cfg_dir / "config.json").read_text(encoding="utf-8"))
            self.assertEqual(cfg["*"]["core"]["theme"], "dotfiles-theme")

    def test_split_contrast_chrome_less_via_api_and_cli(self) -> None:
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
            cfg_dir = root / "Library" / "Application Support" / "Mailspring"
            cfg_dir.mkdir(parents=True)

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
            updated = mod.apply_mailspring_theme(
                "atlas",
                "Atlas",
                "light",
                raw,
                home=root,
                app_path=root / "Missing.app",
            )
            self.assertTrue(updated)
            less_path = cfg_dir / "packages" / "dotfiles-theme" / "styles" / "ui-variables.less"
            less_api = less_path.read_text(encoding="utf-8")
            self.assertIn("@background-primary: #ede1cb;", less_api)
            self.assertIn("@accent-primary: #e85d1a;", less_api)
            self.assertIn("@toolbar-background-color: #141312;", less_api)
            self.assertIn(".account-sidebar", less_api)

            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *atlas_args, *chrome_args],
                env=dict(os.environ, HOME=tmp),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            less_cli = less_path.read_text(encoding="utf-8")
            self.assertEqual(less_cli, less_api)


if __name__ == "__main__":
    unittest.main()
