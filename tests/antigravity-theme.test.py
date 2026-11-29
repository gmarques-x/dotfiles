#!/usr/bin/env python3
"""Unit tests for bin/antigravity-theme.py."""

from __future__ import annotations

import importlib.util
import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SCRIPT = REPO / "bin" / "antigravity-theme.py"

spec = importlib.util.spec_from_file_location("antigravity_theme", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["antigravity_theme"] = mod
spec.loader.exec_module(mod)


class AntigravityThemeTests(unittest.TestCase):
    def _setup_antigravity_home(self, root: Path) -> dict[str, Path]:
        cfg = root / ".gemini" / "config" / "config.json"
        cfg.parent.mkdir(parents=True, exist_ok=True)
        cfg.write_text(
            json.dumps(
                {
                    "plugins": ["some-plugin"],
                    "userSettings": {
                        "permissionPreset": "default",
                        "themeMode": "THEME_MODE_DARK",
                        "customThemeSeedsDark": {
                            "background": "#000000",
                            "preset": "Onyx",
                        },
                    },
                }
            ),
            encoding="utf-8",
        )
        os.chmod(cfg, 0o600)

        storage = root / "Library" / "Application Support" / "Antigravity" / "app_storage.json"
        storage.parent.mkdir(parents=True, exist_ok=True)
        storage.write_text(
            json.dumps(
                {
                    "keepComputerAwake": True,
                    "hubSurfaceBackgroundColor": "#000000",
                    "theme-preset-dark": "Onyx",
                }
            ),
            encoding="utf-8",
        )
        os.chmod(storage, 0o644)

        cli = root / ".gemini" / "antigravity-cli" / "settings.json"
        cli.parent.mkdir(parents=True, exist_ok=True)
        cli.write_text(json.dumps({"agentMode": "auto", "colorScheme": "light"}), encoding="utf-8")
        os.chmod(cli, 0o600)

        ide = root / "Library" / "Application Support" / "Antigravity IDE" / "User" / "settings.json"
        ide.parent.mkdir(parents=True, exist_ok=True)
        ide.write_text('{\n    // user comment\n    "workbench.colorTheme": "Default Dark Modern"\n}\n', encoding="utf-8")

        return {"config": cfg, "storage": storage, "cli": cli, "ide": ide}

    def test_noop_when_antigravity_absent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, HOME=tmp)
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "everforest-dark", "dark", "#2d353b", "#d3c6aa", "#a7c080", "#232a2e", "Everforest Dark"],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), "")
            self.assertEqual(list(Path(tmp).iterdir()), [])

    def test_dark_preset_themes_everforest_and_nord(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            paths = self._setup_antigravity_home(Path(tmp))

            changed = mod.apply_antigravity_theme(
                "everforest-dark",
                "dark",
                "#2d353b",
                "#d3c6aa",
                "#a7c080",
                "#232a2e",
                "Everforest Dark",
                home=Path(tmp),
            )
            self.assertTrue(changed)

            cfg = json.loads(paths["config"].read_text(encoding="utf-8"))
            self.assertEqual(cfg["plugins"], ["some-plugin"])
            us = cfg["userSettings"]
            self.assertEqual(us["permissionPreset"], "default")
            self.assertEqual(us["themeMode"], "THEME_MODE_DARK")
            self.assertEqual(
                us["customThemeSeedsDark"],
                {
                    "background": "#2D353B",
                    "foregroundOverride": "#D3C6AA",
                    "primary": "#A7C080",
                    "primaryForegroundOverride": "#232A2E",
                    "preset": "Everforest Dark",
                },
            )
            self.assertEqual(stat.S_IMODE(paths["config"].stat().st_mode), 0o600)

            storage = json.loads(paths["storage"].read_text(encoding="utf-8"))
            self.assertTrue(storage["keepComputerAwake"])
            self.assertEqual(storage["hubSurfaceBackgroundColor"], "#2D353B")
            self.assertEqual(storage["theme-preset-dark"], "Everforest Dark")

            ide_txt = paths["ide"].read_text(encoding="utf-8")
            self.assertIn("// user comment", ide_txt)
            self.assertIn('"workbench.colorTheme": "Everforest Dark"', ide_txt)

            # Now switch to Nord
            mod.apply_antigravity_theme("nord", "dark", "#2e3440", "#d8dee9", "#81a1c1", "#242933", "Nord", home=Path(tmp))
            cfg2 = json.loads(paths["config"].read_text(encoding="utf-8"))
            self.assertEqual(cfg2["userSettings"]["customThemeSeedsDark"]["preset"], "Nord")
            storage2 = json.loads(paths["storage"].read_text(encoding="utf-8"))
            self.assertEqual(storage2["theme-preset-dark"], "Nord")

    def test_light_preset_themes_preserve_dark_seeds(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            paths = self._setup_antigravity_home(Path(tmp))
            mod.apply_antigravity_theme(
                "gruvbox-light",
                "light",
                "#fbf1c7",
                "#3c3836",
                "#d65d0e",
                "#fbf1c7",
                "Gruvbox Light Medium",
                home=Path(tmp),
            )
            cfg = json.loads(paths["config"].read_text(encoding="utf-8"))
            us = cfg["userSettings"]
            self.assertEqual(us["themeMode"], "THEME_MODE_LIGHT")
            self.assertEqual(us["customThemeSeedsDark"], {"background": "#000000", "preset": "Onyx"})
            self.assertEqual(
                us["customThemeSeedsLight"],
                {
                    "background": "#FBF1C7",
                    "foregroundOverride": "#3C3836",
                    "primary": "#D65D0E",
                    "primaryForegroundOverride": "#FBF1C7",
                    "preset": "Gruvbox Material",
                },
            )
            storage = json.loads(paths["storage"].read_text(encoding="utf-8"))
            self.assertEqual(storage["hubSurfaceBackgroundColor"], "#FBF1C7")
            self.assertEqual(storage["theme-preset-light"], "Gruvbox Material")

    def test_custom_theme_without_builtin_preset_clears_stale_preset(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            paths = self._setup_antigravity_home(Path(tmp))
            mod.apply_antigravity_theme(
                "catppuccin-mocha",
                "dark",
                "#1e1e2e",
                "#cdd6f4",
                "#cba6f7",
                "#181825",
                "Catppuccin Mocha",
                home=Path(tmp),
            )
            cfg = json.loads(paths["config"].read_text(encoding="utf-8"))
            seeds = cfg["userSettings"]["customThemeSeedsDark"]
            self.assertNotIn("preset", seeds)
            self.assertEqual(seeds["background"], "#1E1E2E")

            storage = json.loads(paths["storage"].read_text(encoding="utf-8"))
            self.assertNotIn("theme-preset-dark", storage)
            self.assertEqual(storage["hubSurfaceBackgroundColor"], "#1E1E2E")

    def test_cli_settings_resets_override_and_leaves_empty_untouched(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            paths = self._setup_antigravity_home(Path(tmp))
            mod.apply_antigravity_theme("atlas", "dark", "#0f1d28", "#f6e7d1", "#7fbbb3", "#0b1620", home=Path(tmp))
            cli = json.loads(paths["cli"].read_text(encoding="utf-8"))
            self.assertEqual(cli, {"agentMode": "auto", "colorScheme": "terminal"})
            self.assertEqual(stat.S_IMODE(paths["cli"].stat().st_mode), 0o600)

            # Empty settings.json stays `{}` without modification
            paths["cli"].write_text("{}\n", encoding="utf-8")
            mod.apply_antigravity_theme("atlas", "dark", "#0f1d28", "#f6e7d1", "#7fbbb3", "#0b1620", home=Path(tmp))
            self.assertEqual(paths["cli"].read_text(encoding="utf-8"), "{}\n")

    def test_cli_script_invocation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self._setup_antigravity_home(Path(tmp))
            env = dict(os.environ, HOME=tmp)
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "everforest-light", "light", "#fdf6e3", "#5c6a72", "#8da101", "#fdf6e3", "Everforest Light"],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stdout.strip(), "updated")


if __name__ == "__main__":
    unittest.main()
