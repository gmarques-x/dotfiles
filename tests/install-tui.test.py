#!/usr/bin/env python3
"""Unit and PTY smoke tests for bin/install-tui.py and Brewfile.apps."""

from __future__ import annotations

import fcntl
import importlib.util
import os
import pty
import select
import stat
import struct
import subprocess
import sys
import tempfile
import termios
import threading
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
TUI_PATH = REPO / "bin" / "install-tui.py"

spec = importlib.util.spec_from_file_location("install_tui", str(TUI_PATH))
assert spec is not None and spec.loader is not None
tui = importlib.util.module_from_spec(spec)
sys.modules["install_tui"] = tui
spec.loader.exec_module(tui)


class BrewfileAppsTests(unittest.TestCase):
    def test_required_ai_options_present_with_categories(self) -> None:
        items = tui.parse_brewfile_apps(REPO / "Brewfile.apps")
        by_token = {a.token: a for a in items}
        for required in (
            "claude",
            "claude-code",
            "chatgpt",
            "codex",
            "antigravity",
            "antigravity-cli",
        ):
            self.assertIn(required, by_token, f"Missing {required} in Brewfile.apps")
            self.assertTrue(by_token[required].description, f"Empty description for {required}")
            self.assertTrue(by_token[required].category, f"Empty category for {required}")

        # Verify categories are populated and distinct
        categories = {a.category for a in items}
        self.assertGreaterEqual(len(categories), 3)

    def test_default_selected_apps_excludes_anthropic_and_openai(self) -> None:
        items = tui.parse_brewfile_apps(REPO / "Brewfile.apps")
        with tempfile.TemporaryDirectory() as tmp:
            saved_file = Path(tmp) / "apps"
            # Missing saved file: select all apps except Anthropic/OpenAI apps
            selected = tui.default_selected_apps(items, saved_file)
            for excluded in ("claude", "claude-code", "chatgpt", "codex"):
                self.assertNotIn(excluded, selected)
            for included in ("antigravity", "antigravity-cli", "ghostty", "hyperkey", "obsidian"):
                self.assertIn(included, selected)
            self.assertEqual(len(selected), len(items) - 4)

            # Existing saved file strictly overrides first-run defaults
            saved_file.write_text("ghostty\ncodex\n", encoding="utf-8")
            self.assertEqual(tui.default_selected_apps(items, saved_file), {"ghostty", "codex"})

            # Empty saved file (user explicitly unmarked all) keeps nothing selected
            saved_file.write_text("", encoding="utf-8")
            self.assertEqual(tui.default_selected_apps(items, saved_file), set())

    def test_install_catalog_includes_all_cli_tools_fonts_lab_vpn_and_excludes_mandatory(self) -> None:
        items = tui.parse_install_catalog(REPO)
        by_token = {a.token: a for a in items}

        # Every entry in Brewfile and Brewfile.apps must appear in the picker catalog
        for expected in (
            # Everyday & shell CLI tools
            "eza",
            "zoxide",
            "bat",
            "fzf",
            "ripgrep",
            "fd",
            "jq",
            "starship",
            "atuin",
            "git",
            "git-delta",
            "gh",
            "zsh-completions",
            "zsh-autosuggestions",
            "zsh-syntax-highlighting",
            "defaultbrowser",
            "displayplacer",
            # Editors, network, yazi & preview helpers, fonts, Lab VPN
            "neovim",
            "tree-sitter-cli",
            "lazygit",
            "python",
            "node",
            "mtr",
            "nmap",
            "ipcalc",
            "wireguard-tools",
            "lab-vpn",
            "yazi",
            "poppler",
            "sevenzip",
            "resvg",
            "ffmpeg",
            "imagemagick",
            "font-jetbrains-mono",
            "font-sf-pro",
            # GUI apps
            "ghostty",
            "obsidian",
            "antigravity",
        ):
            self.assertIn(expected, by_token, f"Missing {expected} in install catalog")
            self.assertTrue(by_token[expected].description, f"Empty description for {expected}")
            self.assertTrue(by_token[expected].category, f"Empty category for {expected}")

        # Mandatory installs from steps 1-2 must not be in the optional picker
        for mandatory in ("homebrew", "brew", "onedrive"):
            self.assertNotIn(mandatory, by_token, f"Mandatory {mandatory} should not be in catalog")

        # Verify filtering finds CLI tools cleanly
        zoxide_rows = tui.build_app_rows(items, "zoxide")
        self.assertEqual([items[p].token for k, p in zoxide_rows if k == "app"], ["zoxide"])
        eza_rows = tui.build_app_rows(items, "eza")
        self.assertEqual([items[p].token for k, p in eza_rows if k == "app"], ["eza"])

    def test_default_selected_items_fresh_legacy_and_saved_states(self) -> None:
        items = tui.parse_install_catalog(REPO)
        cli_and_custom = {a.token for a in items if a.source != "apps"}
        with tempfile.TemporaryDirectory() as tmp:
            packages_file = Path(tmp) / "packages"
            legacy_apps = Path(tmp) / "apps"

            # Fresh run: all CLI tools, fonts, Lab VPN, and non-Anthropic/OpenAI apps
            fresh = tui.default_selected_items(items, packages_file, legacy_apps)
            self.assertTrue(cli_and_custom.issubset(fresh))
            for excluded in ("claude", "claude-code", "chatgpt", "codex"):
                self.assertNotIn(excluded, fresh)
            self.assertIn("eza", fresh)
            self.assertIn("zoxide", fresh)
            self.assertIn("lab-vpn", fresh)
            self.assertIn("ghostty", fresh)

            # Upgrade from legacy ~/.local/state/dotfiles/apps: preserve legacy app choices + pre-select CLI/Lab VPN
            legacy_apps.write_text("ghostty\ncodex\n", encoding="utf-8")
            migrated = tui.default_selected_items(items, packages_file, legacy_apps)
            self.assertEqual(migrated, {"ghostty", "codex"} | cli_and_custom)

            # Unified packages file strictly overrides defaults (allows unselecting CLI tools)
            packages_file.write_text("ghostty\neza\n", encoding="utf-8")
            self.assertEqual(tui.default_selected_items(items, packages_file, legacy_apps), {"ghostty", "eza"})

            # Empty packages file keeps nothing selected
            packages_file.write_text("", encoding="utf-8")
            self.assertEqual(tui.default_selected_items(items, packages_file, legacy_apps), set())


class ThemeAndColorTests(unittest.TestCase):
    def test_load_known_themes_and_256_fallback(self) -> None:
        for tid in ("everforest-dark", "nord", "catppuccin-mocha"):
            theme_sh = REPO / "themes" / f"{tid}.sh"
            self.assertTrue(theme_sh.is_file(), f"Missing {theme_sh}")
            old_state = os.environ.get("XDG_STATE_HOME")
            try:
                tmp_state = REPO / ".tmp_test_state_nonexistent"
                os.environ["XDG_STATE_HOME"] = str(tmp_state)
                _, pal = tui.load_palette(REPO)
                for tc in (True, False):
                    ce = tui.ColorEngine(pal, truecolor=tc)
                    rendered = ce.paint(ce.accent_hex, "hello", bold=True)
                    self.assertIn("hello", rendered)
            finally:
                if old_state is None:
                    os.environ.pop("XDG_STATE_HOME", None)
                else:
                    os.environ["XDG_STATE_HOME"] = old_state

    def test_installer_tui_reload_theme(self) -> None:
        old_state = os.environ.get("XDG_STATE_HOME")
        with tempfile.TemporaryDirectory() as tmp:
            try:
                os.environ["XDG_STATE_HOME"] = tmp
                state_dir = Path(tmp) / "dotfiles"
                state_dir.mkdir(parents=True, exist_ok=True)
                (state_dir / "theme").write_text("everforest-dark\n", encoding="utf-8")

                app = tui.InstallerTUI(REPO, demo=True)
                self.assertEqual(app.state.theme_id, "everforest-dark")
                initial_accent = app.ce.accent_hex

                (state_dir / "theme").write_text("nord\n", encoding="utf-8")
                app._reload_theme()
                self.assertEqual(app.state.theme_id, "nord")
                self.assertNotEqual(app.ce.accent_hex, initial_accent)
                self.assertIs(app.renderer.ce, app.ce)
            finally:
                if old_state is None:
                    os.environ.pop("XDG_STATE_HOME", None)
                else:
                    os.environ["XDG_STATE_HOME"] = old_state


class StateAndRendererTests(unittest.TestCase):
    def _make_state(self) -> "tui.AppState":
        state = tui.AppState(REPO, "everforest-dark", demo=True)
        state.handle_event({"type": "step", "index": 0, "title": "Command Line Tools & Homebrew"})
        state.handle_event({"type": "task_start", "name": "Command Line Tools"})
        state.handle_event({"type": "task_done", "name": "Command Line Tools", "note": "installed"})
        state.handle_event({"type": "step", "index": 1, "title": "OneDrive"})
        state.handle_event({"type": "step_skip"})
        state.handle_event({"type": "step", "index": 2, "title": "Apps & Command-Line Tools"})
        state.handle_event({"type": "task_start", "name": "CLI tools & fonts"})
        state.handle_event({"type": "detail", "text": "Installing neovim"})
        state.handle_event({"type": "log", "level": "warn", "msg": "Sample warning"})
        return state

    def test_event_state_machine(self) -> None:
        state = self._make_state()
        self.assertEqual(state.steps[0].status, "done")
        self.assertEqual(state.steps[1].status, "skip")
        self.assertEqual(state.steps[2].status, "running")
        self.assertEqual(state.steps[2].warnings, 1)
        self.assertEqual(state.steps[2].detail, "Installing neovim")
        self.assertGreater(state.target_progress, 0.1)

        state.handle_event({
            "type": "finish",
            "backup": "~/.local/state/dotfiles/backup/test",
            "reboot": True,
            "reboot_note": "Reboot recommended — restart your Mac to apply all macOS settings, shortcuts & agents.",
        })
        self.assertTrue(state.finished)
        self.assertFalse(state.failed)
        self.assertEqual(state.target_progress, 1.0)
        self.assertEqual(state.steps[2].status, "warn")
        self.assertIn("Reboot recommended", state.reboot_note)

    def test_render_across_terminal_sizes_and_modals(self) -> None:
        _, pal = tui.load_palette(REPO)
        ce = tui.ColorEngine(pal, truecolor=True)
        renderer = tui.ZenRenderer(ce)
        sizes = [(140, 45), (100, 32), (80, 24), (60, 20), (45, 16)]

        # 1. Normal installing view
        state = self._make_state()
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("\x1b[?2026h", frame)
            self.assertIn("\x1b[?2026l", frame)
            self.assertIn("d o t f i l e s", tui.strip_ansi(frame))

        # 1b. Finished view (clean completion + reboot recommendation)
        done_state = tui.AppState(REPO, "everforest-dark", demo=True)
        done_state.handle_event({"type": "step", "index": 0, "title": "Command Line Tools & Homebrew"})
        done_state.handle_event({"type": "finish", "backup": ""})
        for cols, rows in sizes:
            plain_done = tui.strip_ansi(renderer.render(done_state, cols, rows, time.monotonic()))
            self.assertIn("Environment ready", plain_done)
            self.assertIn("Reboot recommended", plain_done)
            if cols >= 60:
                self.assertIn("restart your Mac", plain_done)

        # 2. Apps picker modal
        apps = tui.parse_brewfile_apps(REPO / "Brewfile.apps")
        state.modal = tui.ModalState(
            kind="apps",
            req_id="1",
            title="Apps to Install",
            subtitle="Choose apps",
            apps=apps,
            app_rows=tui.build_app_rows(apps, ""),
            cursor=1,
        )
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("Apps to Install", tui.strip_ansi(frame))

        # 2b. Full catalog picker modal (apps + Brewfile CLI tools + Lab VPN)
        full_catalog = tui.parse_install_catalog(REPO)
        state.modal = tui.ModalState(
            kind="apps",
            req_id="1b",
            title="Apps & Tools to Install",
            subtitle="Choose apps and CLI tools",
            apps=full_catalog,
            app_rows=tui.build_app_rows(full_catalog, "zsh-syntax"),
            cursor=1,
        )
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("Apps & Tools to Install", tui.strip_ansi(frame))

        # 3. OneDrive modal
        state.modal = tui.ModalState(kind="onedrive", req_id="2", title="OneDrive Setup")
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("OneDrive Setup", tui.strip_ansi(frame))

        # 4. Prompt modal
        state.modal = tui.ModalState(
            kind="prompt",
            req_id="3",
            title="Git Identity",
            fields=[{"key": "name", "label": "Full name", "value": "Test User"}],
        )
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("Git Identity", tui.strip_ansi(frame))

        # 5. Confirm modal
        state.modal = tui.ModalState(
            kind="confirm",
            req_id="4",
            title="Move Apple Apps to Trash?",
            items=["/Applications/GarageBand.app (1.2G)"],
        )
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("Trash", tui.strip_ansi(frame))

        # 6. Log drawer
        state.modal = None
        state.show_logs = True
        for cols, rows in sizes:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("Installation Log", tui.strip_ansi(frame))


class PtySmokeTests(unittest.TestCase):
    def test_demo_auto_pty_smoke(self) -> None:
        master, slave = pty.openpty()
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 34, 100, 0, 0))
        proc = subprocess.Popen(
            [sys.executable, "-B", str(TUI_PATH), "--dotfiles", str(REPO), "--demo-auto"],
            stdin=slave,
            stdout=slave,
            stderr=slave,
            close_fds=True,
        )
        os.close(slave)

        chunks = []
        deadline = time.monotonic() + 15.0
        while time.monotonic() < deadline:
            r, _, _ = select.select([master], [], [], 0.2)
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                chunks.append(data)
            if proc.poll() is not None:
                # Drain any remaining output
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

        self.assertEqual(rc, 0, f"Demo TUI exited with {rc}")
        self.assertIn("\x1b[?1049h", output)
        self.assertIn("\x1b[?1049l", output)
        self.assertIn("\x1b[?25h", output)
        plain = tui.strip_ansi(output)
        self.assertIn("Environment ready", plain)
        self.assertIn("Reboot recommended", plain)
        self.assertIn("restart your Mac", plain)
        self.assertIn("100%", plain)

    def test_live_install_sh_pty_integration(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            master, slave = pty.openpty()
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 34, 100, 0, 0))
            env = dict(os.environ)
            env["HOME"] = tmp
            env["XDG_CONFIG_HOME"] = os.path.join(tmp, ".config")
            env["XDG_CACHE_HOME"] = os.path.join(tmp, ".cache")
            env["XDG_DATA_HOME"] = os.path.join(tmp, ".local", "share")
            env["XDG_STATE_HOME"] = os.path.join(tmp, ".local", "state")
            env["DOTFILES_SKIP"] = "onedrive brew configs ssh github macos debloat trash theme"
            env.pop("DOTFILES_PLAIN", None)
            env.pop("DOTFILES_NONINTERACTIVE", None)

            def setup_ctty() -> None:
                os.setsid()
                fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

            proc = subprocess.Popen(
                ["bash", str(REPO / "install.sh")],
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env=env,
                preexec_fn=setup_ctty,
                close_fds=True,
            )
            os.close(slave)

            chunks: list[bytes] = []
            sent_enter = False
            deadline = time.monotonic() + 15.0
            while time.monotonic() < deadline:
                r, _, _ = select.select([master], [], [], 0.1)
                if r:
                    try:
                        data = os.read(master, 65536)
                    except OSError:
                        break
                    if not data:
                        break
                    chunks.append(data)
                    if not sent_enter and "Environment ready" in tui.strip_ansi(
                        b"".join(chunks).decode("utf-8", errors="replace")
                    ):
                        time.sleep(0.15)
                        os.write(master, b"\r")
                        sent_enter = True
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

            self.assertEqual(rc, 0, f"Live install.sh exited with {rc}")
            self.assertTrue(sent_enter, "Did not see completion screen in live install.sh TUI")
            self.assertIn("\x1b[?1049h", output)
            self.assertIn("\x1b[?1049l", output)
            self.assertIn("\x1b[?25h", output)
            plain = tui.strip_ansi(output)
            self.assertIn("Command Line Tools & Homebrew", plain)
            self.assertIn("Environment ready", plain)
            self.assertIn("Reboot recommended", plain)
            self.assertIn("restart your Mac", plain)


class InputHandlingTests(unittest.TestCase):
    def test_read_key_space_and_utf8(self) -> None:
        r_fd, w_fd = os.pipe()
        try:
            os.write(w_fd, b" " + "ç".encode("utf-8"))
            self.assertEqual(tui.read_key(r_fd), "SPACE")
            self.assertEqual(tui.read_key(r_fd), "ç")
        finally:
            os.close(r_fd)
            os.close(w_fd)

    def test_prompt_and_filter_accept_space_and_utf8(self) -> None:
        app = tui.InstallerTUI(REPO, demo=True)
        app.state.modal = tui.ModalState(
            kind="prompt",
            req_id="git-id",
            title="Git Identity",
            fields=[{"key": "name", "label": "Full name", "value": ""}],
            field_idx=0,
        )
        for ch in "Gonçalo":
            app._handle_key(ch)
        app._handle_key("SPACE")
        for ch in "Marques":
            app._handle_key(ch)
        self.assertEqual(app.state.modal.fields[0]["value"], "Gonçalo Marques")

        items = tui.parse_install_catalog(REPO)
        app.state.modal = tui.ModalState(
            kind="apps",
            req_id="apps",
            title="Apps & Tools",
            apps=items,
            app_rows=tui.build_app_rows(items, ""),
            filter_active=True,
        )
        for ch in ("l", "a", "b", "SPACE", "v", "p", "n"):
            app._handle_key(ch)
        self.assertEqual(app.state.modal.filter_text, "lab vpn")


class LoggingAndSummaryTests(unittest.TestCase):
    def test_warnings_list_and_log_file_persistence(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "last-install.log"
            state = tui.AppState(REPO, "everforest-dark", demo=False)
            state.log_path = log_path
            with log_path.open("w", encoding="utf-8") as fh:
                state.log_file = fh
                state.handle_event({"type": "step", "index": 3, "title": "Folders & Configs"})
                state.handle_event({"type": "task_start", "name": "Seedvault SMB share"})
                state.handle_event({"type": "task_warn", "name": "Seedvault SMB share", "note": "unreachable"})
                state.handle_event({"type": "log", "level": "warn", "msg": "! Seedvault SMB share: unreachable"})
                state.handle_event({"type": "log", "level": "warn", "msg": "Seedvault SMB share: unreachable"})
                state.log_file = None

            self.assertEqual(
                state.warnings_list,
                [("Folders & Configs", "Seedvault SMB share: unreachable")],
            )
            content = log_path.read_text(encoding="utf-8")
            self.assertIn("[WARN]", content)
            self.assertIn("Seedvault SMB share: unreachable", content)

    def test_demo_does_not_write_last_install_log(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            master, slave = pty.openpty()
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 34, 100, 0, 0))
            env = dict(os.environ)
            env["XDG_STATE_HOME"] = tmp
            proc = subprocess.Popen(
                [sys.executable, "-B", str(TUI_PATH), "--dotfiles", str(REPO), "--demo-auto"],
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env=env,
                close_fds=True,
            )
            os.close(slave)
            deadline = time.monotonic() + 15.0
            while time.monotonic() < deadline:
                r, _, _ = select.select([master], [], [], 0.2)
                if r:
                    try:
                        if not os.read(master, 65536):
                            break
                    except OSError:
                        break
                if proc.poll() is not None:
                    break
            os.close(master)
            rc = proc.wait(timeout=5)
            self.assertEqual(rc, 0)
            self.assertFalse((Path(tmp) / "dotfiles" / "last-install.log").exists())


class PasswordAndLabVpnModalTests(unittest.TestCase):
    def test_render_password_and_labvpn_modals_never_leak_plaintext(self) -> None:
        _, pal = tui.load_palette(REPO)
        ce = tui.ColorEngine(pal, truecolor=True)
        renderer = tui.ZenRenderer(ce)
        state = tui.AppState(REPO, "everforest-dark", demo=True)

        state.modal = tui.ModalState(
            kind="password",
            req_id="sudo",
            title="Administrator Password",
            subtitle="Installing OneDrive",
            password_value="s3cr3t!",
        )
        plain_pw = tui.strip_ansi(renderer.render(state, 100, 32, time.monotonic()))
        self.assertIn("Administrator Password", plain_pw)
        self.assertIn("•••••••", plain_pw)
        self.assertNotIn("s3cr3t!", plain_pw)

        state.modal = tui.ModalState(
            kind="labvpn",
            req_id="labvpn",
            title="Lab VPN",
            labvpn_host="10.150.10.12",
            labvpn_port=445,
            labvpn_reachable=False,
        )
        plain_wait = tui.strip_ansi(renderer.render(state, 100, 32, time.monotonic()))
        self.assertIn("Waiting for Seedvault (10.150.10.12:445)", plain_wait)

        state.modal.labvpn_reachable = True
        plain_ok = tui.strip_ansi(renderer.render(state, 100, 32, time.monotonic()))
        self.assertIn("Seedvault reachable (10.150.10.12:445)", plain_ok)

    def test_password_modal_key_handling_and_validation(self) -> None:
        app = tui.InstallerTUI(REPO, demo=True)
        ev = threading.Event()
        box: dict = {}
        app._askpass_waiter = (ev, box)
        app.state.modal = tui.ModalState(kind="password", req_id="sudo", title="Administrator Password")

        app._validate_sudo_password = lambda pw: pw == "good pass"  # type: ignore[method-assign]
        for ch in ("b", "a", "d", "x"):
            app._handle_key(ch)
        app._handle_key("BACKSPACE")
        app._handle_key("ENTER")
        self.assertIsNotNone(app.state.modal)
        self.assertEqual(app.state.modal.password_value, "")
        self.assertIn("Incorrect password", app.state.modal.error)
        self.assertFalse(ev.is_set())

        for ch in ("g", "o", "o", "d", "SPACE", "p", "a", "s", "s"):
            app._handle_key(ch)
        app._handle_key("ENTER")
        self.assertIsNone(app.state.modal)
        self.assertTrue(ev.is_set())
        self.assertEqual(box, {"ok": True, "password": "good pass"})
        self.assertEqual(app._cached_sudo_pw, "good pass")

        # Cancel flow sets retry suppression and wakes waiter with ok=False
        ev2 = threading.Event()
        box2: dict = {}
        app._askpass_waiter = (ev2, box2)
        app.state.modal = tui.ModalState(kind="password", req_id="sudo", title="Administrator Password", password_value="tmp")
        app._handle_key("ESC")
        self.assertIsNone(app.state.modal)
        self.assertTrue(ev2.is_set())
        self.assertEqual(box2, {"ok": False})
        self.assertGreater(app._sudo_cancel_until, time.monotonic())

    def test_labvpn_modal_replies(self) -> None:
        app = tui.InstallerTUI(REPO, demo=True)
        sent: list = []
        app._send_reply = lambda rid, payload: sent.append((rid, payload))  # type: ignore[method-assign]

        app.state.modal = tui.ModalState(
            kind="labvpn",
            req_id="lv1",
            title="Lab VPN",
            labvpn_host="10.150.10.12",
            labvpn_reachable=True,
        )
        app._handle_key("ENTER")
        self.assertIsNone(app.state.modal)

        app.state.modal = tui.ModalState(kind="labvpn", req_id="lv2", title="Lab VPN", labvpn_host="10.150.10.12")
        app._handle_key("s")
        self.assertIsNone(app.state.modal)
        self.assertEqual(
            sent,
            [("lv1", {"action": "continue", "reachable": True}), ("lv2", {"action": "skip"})],
        )

    def test_askpass_socket_server_roundtrip_and_cleanup(self) -> None:
        app = tui.InstallerTUI(REPO, demo=False)
        app._start_askpass_server()
        ask_dir = app._askpass_dir
        script = app._askpass_script
        self.assertIsNotNone(ask_dir)
        self.assertIsNotNone(script)
        assert ask_dir is not None and script is not None
        try:
            dir_mode = stat.S_IMODE(ask_dir.stat().st_mode)
            sock_mode = stat.S_IMODE((ask_dir / "askpass.sock").stat().st_mode)
            self.assertEqual(dir_mode, 0o700)
            self.assertEqual(sock_mode, 0o600)

            # Cached password returns on stdout with rc=0
            app._cached_sudo_pw = "ram-secret"
            res_ok = subprocess.run(
                [str(script), "Password:"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                timeout=5,
                check=False,
            )
            self.assertEqual(res_ok.returncode, 0)
            self.assertEqual(res_ok.stdout.strip(), "ram-secret")

            # Cancelled state fails fast with rc=1
            app._cached_sudo_pw = None
            app._sudo_cancel_until = time.monotonic() + 10.0
            res_cancel = subprocess.run(
                [str(script), "Password:"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                timeout=5,
                check=False,
            )
            self.assertEqual(res_cancel.returncode, 1)
            self.assertEqual(res_cancel.stdout, "")
        finally:
            app._stop_askpass_server()

        self.assertIsNone(app._cached_sudo_pw)
        self.assertFalse(ask_dir.exists())


if __name__ == "__main__":
    unittest.main()
