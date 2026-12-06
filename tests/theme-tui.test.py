#!/usr/bin/env python3
"""Unit and PTY smoke tests for bin/theme-tui.py and bin/theme menu integration."""

from __future__ import annotations

import fcntl
import importlib.util
import os
import pty
import select
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
TUI_PATH = REPO / "bin" / "theme-tui.py"
THEME_SH_BIN = REPO / "bin" / "theme"

spec = importlib.util.spec_from_file_location("theme_tui", str(TUI_PATH))
assert spec is not None and spec.loader is not None
tui = importlib.util.module_from_spec(spec)
sys.modules["theme_tui"] = tui
spec.loader.exec_module(tui)


class ThemeLoadingTests(unittest.TestCase):
    def test_all_themes_load_with_required_colors(self) -> None:
        sh_files = sorted((REPO / "themes").glob("*.sh"))
        self.assertGreaterEqual(len(sh_files), 20)

        themes = tui.load_themes(REPO, current_id="everforest-dark")
        self.assertEqual(len(themes), len(sh_files))
        self.assertEqual(themes[0].id, "everforest-dark")

        required_hex = (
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
            "diff_del",
            "diff_add",
        )
        for t in themes:
            self.assertTrue(t.name, f"Missing name in {t.id}")
            self.assertIn(t.mode, ("dark", "light"), f"Invalid mode in {t.id}")
            self.assertTrue(t.accent, f"Missing accent in {t.id}")
            self.assertTrue(t.ghostty, f"Missing ghostty in {t.id}")
            self.assertTrue(t.bat, f"Missing bat in {t.id}")
            self.assertTrue(t.nvim_colorscheme, f"Missing nvim_colorscheme in {t.id}")
            for key in required_hex:
                val = t.palette.get(key, "")
                self.assertRegex(val, tui.HEX_COLOR_RE, f"Invalid hex for {key} in {t.id}: {val!r}")
            for tc in (True, False):
                ce = tui.ColorEngine(t.palette, truecolor=tc)
                self.assertRegex(ce.accent_hex, tui.HEX_COLOR_RE)
                self.assertRegex(ce.on_accent_hex, tui.HEX_COLOR_RE)
                painted = ce.paint(ce.accent_hex, t.name, bold=True)
                self.assertIn(t.name, tui.strip_ansi(painted))


class WallpaperDiscoveryTests(unittest.TestCase):
    def test_load_wallpapers_discovers_realistic_and_illustrated(self) -> None:
        walls = tui.load_wallpapers(REPO)
        self.assertGreater(len(walls), 20)
        styles = {w.style for w in walls}
        self.assertEqual(styles, {"realistic", "illustrated"})
        keys = {w.key for w in walls}
        self.assertIn("realistic/everforest-coast.jpg", keys)
        self.assertIn("everforest-dark.jpg", keys)
        for w in walls:
            self.assertNotEqual(w.key, "gradient")
            self.assertTrue(w.path.is_file())

    def test_current_wallpaper_state_and_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            old = os.environ.get("XDG_STATE_HOME")
            try:
                os.environ["XDG_STATE_HOME"] = tmp
                self.assertEqual(tui.read_current_theme(REPO), "everforest-dark")
                self.assertEqual(
                    tui.read_current_wallpaper(REPO, "everforest-dark"),
                    "realistic/everforest-coast.jpg",
                )
                state_dir = Path(tmp) / "dotfiles"
                state_dir.mkdir(parents=True, exist_ok=True)
                (state_dir / "wallpaper").write_text("everforest-dark\teverforest-dark.jpg\n", encoding="utf-8")
                self.assertEqual(tui.read_current_wallpaper(REPO, "everforest-dark"), "everforest-dark.jpg")
                # Mismatched owner falls back to default for the active theme
                self.assertEqual(tui.read_current_wallpaper(REPO, "nord"), "realistic/arctic-radar.jpg")
            finally:
                if old is None:
                    os.environ.pop("XDG_STATE_HOME", None)
                else:
                    os.environ["XDG_STATE_HOME"] = old


class FilteringAndStateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.themes = tui.load_themes(REPO, current_id="everforest-dark")
        self.walls = tui.load_wallpapers(REPO)

    def test_filter_themes_and_wallpapers(self) -> None:
        matched_t = tui.filter_themes(self.themes, "latte")
        self.assertEqual([t.id for t in matched_t], ["catppuccin-latte"])

        matched_light = tui.filter_themes(self.themes, "light")
        self.assertTrue(all(t.mode == "light" for t in matched_light))
        self.assertGreaterEqual(len(matched_light), 4)

        matched_w = tui.filter_wallpapers(self.walls, "arctic")
        self.assertEqual([w.key for w in matched_w], ["realistic/arctic-radar.jpg"])

        empty_t = tui.filter_themes(self.themes, "definitely-nonexistent-theme")
        self.assertEqual(empty_t, [])

    def test_state_filter_and_tab_switching(self) -> None:
        state = tui.ThemeState(
            dotfiles=REPO,
            themes=self.themes,
            wallpapers=self.walls,
            active_theme="everforest-dark",
            active_wallpaper="realistic/everforest-coast.jpg",
        )
        state.set_filter("nord")
        self.assertEqual([t.id for t in state.filtered_themes], ["nord"])
        state.set_filter("")
        self.assertEqual(len(state.filtered_themes), len(self.themes))

        state.switch_tab("wallpapers")
        self.assertEqual(state.tab, "wallpapers")
        state.set_filter("coast")
        self.assertTrue(any(w.key == "realistic/everforest-coast.jpg" for w in state.filtered_wallpapers))
        state.switch_tab()
        self.assertEqual(state.tab, "themes")

    def test_key_navigation_filter_esc_and_select_once_exit_codes(self) -> None:
        app = tui.ThemeTUI(dotfiles=REPO, select_once=True)
        # Navigation keys
        self.assertFalse(app._handle_key("DOWN"))
        self.assertEqual(app.state.theme_cursor, 1)
        self.assertFalse(app._handle_key("j"))
        self.assertEqual(app.state.theme_cursor, 2)
        self.assertFalse(app._handle_key("k"))
        self.assertEqual(app.state.theme_cursor, 1)
        self.assertFalse(app._handle_key("G"))
        self.assertEqual(app.state.theme_cursor, len(app.state.filtered_themes) - 1)
        self.assertFalse(app._handle_key("g"))
        self.assertEqual(app.state.theme_cursor, 0)

        # Live filter + Esc clears filter without quitting
        self.assertFalse(app._handle_key("/"))
        self.assertTrue(app.state.filter_active)
        for ch in "nord":
            self.assertFalse(app._handle_key(ch))
        self.assertEqual([t.id for t in app.state.filtered_themes], ["nord"])
        self.assertFalse(app._handle_key("ENTER"))
        self.assertFalse(app.state.filter_active)
        self.assertEqual(app.state.filter_text, "nord")
        # Esc clears lingering filter text instead of exiting
        self.assertFalse(app._handle_key("ESC"))
        self.assertEqual(app.state.filter_text, "")
        self.assertGreater(len(app.state.filtered_themes), 1)

        # Tab / Ctrl-W / Left / Right toggle tabs
        self.assertFalse(app._handle_key("TAB"))
        self.assertEqual(app.state.tab, "wallpapers")
        self.assertFalse(app._handle_key("CTRL_W"))
        self.assertEqual(app.state.tab, "themes")
        self.assertFalse(app._handle_key("RIGHT"))
        self.assertEqual(app.state.tab, "wallpapers")
        self.assertFalse(app._handle_key("LEFT"))
        self.assertEqual(app.state.tab, "themes")

        # Esc in --select-once without applying exits 10; with applied_any exits 0
        self.assertTrue(app._handle_key("ESC"))
        self.assertEqual(app.state.exit_code, 10)
        app.state.should_exit = False
        app.state.applied_any = True
        self.assertTrue(app._handle_key("q"))
        self.assertEqual(app.state.exit_code, 0)


class RendererAndPreviewTests(unittest.TestCase):
    def _assert_frame_bounds(self, frame: str, cols: int, rows: int) -> None:
        self.assertIn("\x1b[?2026h", frame)
        self.assertIn("\x1b[?2026l", frame)
        self.assertIn("╭", frame)
        self.assertIn("╯", frame)
        self.assertIn("t h e m e s", tui.strip_ansi(frame))

        body = frame.replace("\x1b[?2026h\x1b[H\x1b[2J", "").replace("\x1b[?2026l", "")
        lines = body.split("\r\n")
        self.assertLessEqual(len(lines), rows, f"Frame height {len(lines)} exceeded {rows}")
        for idx, line in enumerate(lines):
            w = tui.vis_len(line)
            self.assertLessEqual(w, cols, f"Line {idx} visible width {w} exceeded {cols}: {tui.strip_ansi(line)!r}")

    def test_render_sizes_tabs_and_color_modes(self) -> None:
        themes = tui.load_themes(REPO, current_id="everforest-dark")
        walls = tui.load_wallpapers(REPO)
        sizes = [(120, 36), (90, 28), (60, 20)]

        # Pre-seed a synthetic wallpaper preview so wallpaper tab renders art without spawning magick
        cache = tui.WallpaperPreviewCache(magick_bin="")
        for tc in (True, False):
            renderer = tui.ZenThemeRenderer(truecolor=tc, wallpaper_cache=cache)
            state = tui.ThemeState(
                dotfiles=REPO,
                themes=themes,
                wallpapers=walls,
                active_theme="everforest-dark",
                active_wallpaper="realistic/everforest-coast.jpg",
            )
            for tab in ("themes", "wallpapers"):
                state.switch_tab(tab)
                for cols, rows in sizes:
                    frame = renderer.render(state, cols, rows, time.monotonic(), request_async_wallpapers=False)
                    self._assert_frame_bounds(frame, cols, rows)

    def test_live_retheming_and_select_once_and_spinner(self) -> None:
        themes = tui.load_themes(REPO, current_id="everforest-dark")
        walls = tui.load_wallpapers(REPO)
        renderer = tui.ZenThemeRenderer(truecolor=True)
        state = tui.ThemeState(
            dotfiles=REPO,
            themes=themes,
            wallpapers=walls,
            active_theme="everforest-dark",
            active_wallpaper="realistic/everforest-coast.jpg",
            select_once=True,
        )

        # Highlight Everforest Dark vs Catppuccin Latte -> ANSI background escapes must differ
        ef_idx = next(i for i, t in enumerate(state.filtered_themes) if t.id == "everforest-dark")
        latte_idx = next(i for i, t in enumerate(state.filtered_themes) if t.id == "catppuccin-latte")

        state.theme_cursor = ef_idx
        f_ef = renderer.render(state, 100, 32, 1.0)
        state.theme_cursor = latte_idx
        f_latte = renderer.render(state, 100, 32, 1.0)

        self.assertIn("\x1b[48;2;45;53;59m", f_ef)
        self.assertIn("\x1b[48;2;239;241;245m", f_latte)
        plain_latte = tui.strip_ansi(f_latte)
        self.assertIn("Choose your style to finish setup", plain_latte)
        self.assertIn("apply & finish", plain_latte)
        self.assertIn("keep current", plain_latte)

        # Applying spinner state
        state.applying = True
        state.applying_label = "Catppuccin Latte"
        f_spin = renderer.render(state, 100, 32, 1.0)
        self.assertIn("Applying Catppuccin Latte", tui.strip_ansi(f_spin))

    def test_ppm_halfblock_parser_and_magick_fallback(self) -> None:
        ppm = "P3\n# comment\n2 3\n255\n255 0 0  0 255 0\n0 0 255  255 255 0\n128 128 128  10 20 30\n"
        lines_tc = tui.parse_ppm_to_halfblocks(ppm, truecolor=True, fallback_bg="#2d353b")
        self.assertEqual(len(lines_tc), 2)
        self.assertIn("\x1b[38;2;255;0;0m\x1b[48;2;0;0;255m▀", lines_tc[0])
        self.assertEqual(tui.vis_len(lines_tc[0]), 2)
        # Odd height bottom half falls back to #2d353b (45, 53, 59)
        self.assertIn("\x1b[48;2;45;53;59m▀", lines_tc[1])

        lines_256 = tui.parse_ppm_to_halfblocks(ppm, truecolor=False, fallback_bg="#2d353b")
        self.assertEqual(len(lines_256), 2)
        self.assertIn("\x1b[38;5;", lines_256[0])
        self.assertEqual(tui.vis_len(lines_256[0]), 2)

        # Missing magick returns clean error entry
        walls = tui.load_wallpapers(REPO)
        cache = tui.WallpaperPreviewCache(magick_bin="")
        entry = cache.request_async(walls[0], 30, 10, True, "#2d353b")
        self.assertIsNotNone(entry)
        assert entry is not None
        self.assertEqual(entry.status, "error")
        self.assertIn("imagemagick", entry.error.lower())


class PtySmokeTests(unittest.TestCase):
    def _run_in_pty(
        self,
        cmd: list[str],
        env: dict[str, str] | None = None,
        send_bytes: bytes | None = None,
        send_delay: float = 0.2,
    ) -> tuple[int, str]:
        master, slave = pty.openpty()
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 32, 100, 0, 0))

        def setup_ctty() -> None:
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        proc = subprocess.Popen(
            cmd,
            stdin=slave,
            stdout=slave,
            stderr=slave,
            env=env,
            preexec_fn=setup_ctty,
            close_fds=True,
        )
        os.close(slave)

        chunks: list[bytes] = []
        sent = False
        start = time.monotonic()
        deadline = start + 15.0
        while time.monotonic() < deadline:
            if send_bytes is not None and not sent and (time.monotonic() - start) >= send_delay:
                os.write(master, send_bytes)
                sent = True
            r, _, _ = select.select([master], [], [], 0.08)
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                chunks.append(data)
            if proc.poll() is not None:
                while True:
                    r2, _, _ = select.select([master], [], [], 0.05)
                    if not r2:
                        break
                    try:
                        more = os.read(master, 65536)
                    except OSError:
                        break
                    if not more:
                        break
                    chunks.append(more)
                break

        os.close(master)
        rc = proc.wait(timeout=5)
        output = b"".join(chunks).decode("utf-8", errors="replace")
        return rc, output

    def test_auto_demo_pty_smoke(self) -> None:
        rc, output = self._run_in_pty(
            [sys.executable, "-B", str(TUI_PATH), "--dotfiles", str(REPO), "--auto-demo"]
        )
        self.assertEqual(rc, 0, f"Demo TUI exited with {rc}")
        self.assertIn("\x1b[?1049h", output)
        self.assertIn("\x1b[?1049l", output)
        self.assertIn("\x1b[?2026h", output)
        self.assertIn("\x1b[?25h", output)
        plain = tui.strip_ansi(output)
        self.assertIn("t h e m e s", plain)
        self.assertIn("Wallpapers", plain)
        self.assertIn("realistic", plain)

    def test_bin_theme_demo_dispatcher(self) -> None:
        rc, output = self._run_in_pty(["zsh", str(THEME_SH_BIN), "--demo"])
        self.assertEqual(rc, 0, f"bin/theme --demo exited with {rc}")
        self.assertIn("\x1b[?1049h", output)
        self.assertIn("\x1b[?1049l", output)

    def test_select_once_esc_returns_10(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ)
            env["XDG_STATE_HOME"] = tmp
            rc, output = self._run_in_pty(
                ["zsh", str(THEME_SH_BIN), "--select-once"],
                env=env,
                send_bytes=b"\x1b",
                send_delay=0.25,
            )
            self.assertEqual(rc, 10, f"Expected exit 10 on Esc in --select-once, got {rc}")
            self.assertIn("\x1b[?1049h", output)
            self.assertIn("\x1b[?1049l", output)
            self.assertIn("Choose your style to finish setup", tui.strip_ansi(output))

    def test_atlas_split_contrast_and_default_wallpaper(self) -> None:
        themes = {t.id: t for t in tui.load_themes(REPO, current_id="atlas")}
        self.assertIn("atlas", themes)
        atlas = themes["atlas"]
        self.assertEqual(atlas.mode, "dark")
        self.assertEqual(atlas.accent, "orange")
        self.assertEqual(atlas.palette["bg"], "#141312")
        self.assertEqual(atlas.palette["fg"], "#ede1cb")
        self.assertEqual(atlas.palette["orange"], "#e85d1a")
        self.assertEqual(tui.default_wallpaper_for(REPO, "atlas"), "atlas.jpg")

    def test_theme_d_hooks_execution(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cfg = root / "config"
            hook_dir = cfg / "dotfiles" / "theme.d"
            hook_dir.mkdir(parents=True)
            out_file = root / "hook-args.txt"

            # Executable symlink hook (how sibling repos like second-brain bond)
            real_hook = root / "sample-hook.sh"
            real_hook.write_text(
                f"#!/usr/bin/env bash\nprintf '%s|%s|%s\\n' \"$1\" \"$2\" \"$3\" > {out_file}\nprintf 'updated live'\n",
                encoding="utf-8",
            )
            real_hook.chmod(0o755)
            (hook_dir / "sample-hook").symlink_to(real_hook)

            # Failing hook should warn without aborting
            bad_hook = hook_dir / "broken-hook"
            bad_hook.write_text("#!/usr/bin/env bash\nexit 1\n", encoding="utf-8")
            bad_hook.chmod(0o755)

            # Non-executable file should be skipped
            ignored = hook_dir / "README.txt"
            ignored.write_text("not executable\n", encoding="utf-8")

            # Run run_theme_hooks from bin/theme in zsh without executing the CLI entrypoint
            theme_src = (REPO / "bin" / "theme").read_text(encoding="utf-8")
            funcs_only = theme_src.split("\n# ── CLI", 1)[0]
            if funcs_only == theme_src:
                funcs_only = theme_src.split("\n# ── Menu preview", 1)[0]
            script_path = root / "run_hooks.zsh"
            script_path.write_text(
                funcs_only
                + f"\nDOT={str(REPO)!r}\nTHEMES=$DOT/themes\nid=everforest-dark\nload \"$id\"\nrun_theme_hooks\n",
                encoding="utf-8",
            )
            env = dict(os.environ)
            env["XDG_CONFIG_HOME"] = str(cfg)
            res = subprocess.run(
                ["zsh", str(script_path)],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertIn("sample-hook (updated live)", res.stdout)
            self.assertIn("Theme hook failed: broken-hook", res.stderr)
            self.assertTrue(out_file.exists())
            parts = out_file.read_text(encoding="utf-8").strip().split("|")
            self.assertEqual(parts[0], "everforest-dark")
            self.assertEqual(parts[2], "dark")


if __name__ == "__main__":
    unittest.main()
