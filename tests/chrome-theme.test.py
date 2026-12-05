#!/usr/bin/env python3
"""Unit tests for bin/chrome-theme.py."""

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
SCRIPT = REPO / "bin" / "chrome-theme.py"

spec = importlib.util.spec_from_file_location("chrome_theme", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["chrome_theme"] = mod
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


class ChromeThemeTests(unittest.TestCase):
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

    def _clean_env(self, home: str, data_home: str | None = None) -> dict[str, str]:
        env = dict(os.environ, HOME=home)
        if data_home is None:
            env.pop("XDG_DATA_HOME", None)
        else:
            env["XDG_DATA_HOME"] = data_home
        return env

    def test_noop_when_chrome_not_present(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing_app = root / "MissingChrome.app"
            out_dir = mod.apply_chrome_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=missing_app,
            )
            self.assertIsNone(out_dir)
            self.assertFalse((root / ".local" / "share" / "dotfiles" / "chrome-theme").exists())

    def test_dark_and_light_theme_generates_mv3_manifest_bumps_version_and_clears_cache(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fake_app = root / "Google Chrome.app"
            fake_app.mkdir()

            theme_dir = mod.apply_chrome_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=fake_app,
            )
            expected_dir = root / ".local" / "share" / "dotfiles" / "chrome-theme"
            self.assertEqual(theme_dir, expected_dir)

            manifest_path = expected_dir / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["manifest_version"], 3)
            self.assertEqual(manifest["name"], "Dotfiles (Everforest Dark)")
            self.assertEqual(manifest["version"], "1.0.1")

            colors = manifest["theme"]["colors"]
            self.assertEqual(colors["frame"], [35, 42, 46])
            self.assertEqual(colors["toolbar"], [45, 53, 59])
            self.assertEqual(colors["omnibox_background"], [52, 63, 68])
            self.assertEqual(colors["tab_text"], [211, 198, 170])
            self.assertEqual(colors["ntp_background"], [45, 53, 59])
            self.assertEqual(colors["ntp_link"], [167, 192, 128])
            self.assertNotIn("frame_incognito", colors)
            self.assertNotIn("frame_incognito_inactive", colors)

            # Re-applying the identical theme should be idempotent and not bump version
            theme_dir_again = mod.apply_chrome_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=fake_app,
            )
            self.assertEqual(theme_dir_again, expected_dir)
            manifest_again = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest_again["version"], "1.0.1")

            # Switching theme deletes Cached Theme.pak and bumps version
            cached_pak = expected_dir / "Cached Theme.pak"
            cached_pak.write_bytes(b"stale-cache")

            mod.apply_chrome_theme(
                LIGHT_ARGS[0],
                LIGHT_ARGS[1],
                LIGHT_ARGS[2],
                self._raw_dict(LIGHT_ARGS),
                home=root,
                app_path=fake_app,
            )
            self.assertFalse(cached_pak.exists())
            manifest_light = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest_light["version"], "1.0.2")
            self.assertEqual(manifest_light["name"], "Dotfiles (Everforest Light)")
            self.assertEqual(manifest_light["theme"]["colors"]["frame"], [239, 235, 212])
            self.assertEqual(manifest_light["theme"]["colors"]["toolbar"], [253, 246, 227])

    def test_split_contrast_atlas_chrome_colors_via_api_and_cli(self) -> None:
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
            (root / "Library" / "Application Support" / "Google" / "Chrome").mkdir(parents=True)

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
            theme_dir = mod.apply_chrome_theme(
                "atlas",
                "Atlas",
                "light",
                raw,
                home=root,
                app_path=root / "MissingChrome.app",
            )
            self.assertIsNotNone(theme_dir)
            manifest_path = root / ".local" / "share" / "dotfiles" / "chrome-theme" / "manifest.json"
            manifest_api = json.loads(manifest_path.read_text(encoding="utf-8"))
            colors = manifest_api["theme"]["colors"]
            self.assertEqual(colors["frame"], [20, 19, 18])
            self.assertEqual(colors["toolbar"], [31, 29, 27])
            self.assertEqual(colors["omnibox_background"], [45, 42, 39])
            self.assertEqual(colors["tab_text"], [237, 225, 203])
            self.assertEqual(colors["tab_background_text"], [163, 149, 130])
            self.assertEqual(colors["ntp_background"], [237, 225, 203])
            self.assertEqual(colors["ntp_link"], [232, 93, 26])

            # Remove manifest to verify CLI produces identical payload and prints path
            manifest_path.unlink()
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *atlas_args, *chrome_args],
                env=self._clean_env(tmp),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), str(manifest_path.parent))
            manifest_cli = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest_cli, manifest_api)

    def test_triggers_when_profile_dir_exists_without_app_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Library" / "Application Support" / "Google" / "Chrome").mkdir(parents=True)

            theme_dir = mod.apply_chrome_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=root / "MissingChrome.app",
            )
            self.assertIsNotNone(theme_dir)
            assert theme_dir is not None
            self.assertTrue((theme_dir / "manifest.json").is_file())

    def test_recovers_from_corrupt_manifest_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            theme_dir = root / ".local" / "share" / "dotfiles" / "chrome-theme"
            theme_dir.mkdir(parents=True)
            (theme_dir / "manifest.json").write_text("{corrupt", encoding="utf-8")

            out_dir = mod.apply_chrome_theme(
                DARK_ARGS[0],
                DARK_ARGS[1],
                DARK_ARGS[2],
                self._raw_dict(DARK_ARGS),
                home=root,
                app_path=root / "MissingChrome.app",
            )
            self.assertEqual(out_dir, theme_dir)
            manifest = json.loads((theme_dir / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["version"], "1.0.1")
            self.assertEqual(manifest["manifest_version"], 3)

    def test_rejects_invalid_hex_or_mode(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = list(DARK_ARGS)
            bad[3] = "not-a-hex"
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *bad],
                env=self._clean_env(tmp),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertNotEqual(res.returncode, 0)

            with self.assertRaises(ValueError):
                mod.apply_chrome_theme(
                    DARK_ARGS[0],
                    DARK_ARGS[1],
                    "sepia",
                    self._raw_dict(DARK_ARGS),
                    home=root,
                    app_path=root / "MissingChrome.app",
                )

    def test_version_rollover_stays_within_chrome_bounds(self) -> None:
        self.assertEqual(mod.next_version("1.0.65535"), "1.1.0")
        self.assertEqual(mod.next_version("1.65535.65535"), "2.0.0")
        self.assertEqual(mod.next_version("65535.65535.65535"), "1.0.0")
        self.assertEqual(mod.next_version("0.0.0"), "1.0.1")
        self.assertEqual(mod.next_version("invalid"), "1.0.1")

    def test_respects_xdg_data_home_in_cli(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            xdg_data = root / "custom-data"
            (root / "Library" / "Application Support" / "Google" / "Chrome").mkdir(parents=True)

            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), *DARK_ARGS],
                env=self._clean_env(tmp, data_home=str(xdg_data)),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            expected_dir = xdg_data / "dotfiles" / "chrome-theme"
            self.assertEqual(res.stdout.strip(), str(expected_dir))
            self.assertTrue((expected_dir / "manifest.json").is_file())


if __name__ == "__main__":
    unittest.main()
