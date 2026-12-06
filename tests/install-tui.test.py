#!/usr/bin/env python3
"""Unit and PTY integration tests for bin/install-tui.py, Brewfiles, .zprofile, and install.sh."""

from __future__ import annotations

import contextlib
import fcntl
import importlib.util
import io
import json
import os
import pty
import re
import select
import shutil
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
from unittest import mock

REPO = Path(__file__).resolve().parent.parent
TUI_PATH = REPO / "bin" / "install-tui.py"

spec = importlib.util.spec_from_file_location("generic_install_tui", str(TUI_PATH))
assert spec is not None and spec.loader is not None
tui = importlib.util.module_from_spec(spec)
sys.modules["generic_install_tui"] = tui
spec.loader.exec_module(tui)


def _run_pty(
    cmd: list[str],
    *,
    env: dict[str, str],
    cols: int = 100,
    rows: int = 34,
    timeout: float = 15.0,
    on_output: object = None,
) -> tuple[int, str]:
    master, slave = pty.openpty()
    fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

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
    deadline = time.monotonic() + timeout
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
            if callable(on_output):
                decoded = b"".join(chunks).decode("utf-8", errors="replace")
                on_output(master, tui.strip_ansi(decoded))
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
    if proc.poll() is None:
        proc.kill()
    rc = proc.wait(timeout=5)
    return rc, b"".join(chunks).decode("utf-8", errors="replace")


class RepoAgnosticHygieneTests(unittest.TestCase):
    def test_no_hardcoded_dotfiles_or_lab_strings(self) -> None:
        src = TUI_PATH.read_text(encoding="utf-8")
        legacy_share = "seed" + "vault"
        forbidden = re.compile(
            rf"{legacy_share}|10\.150\.\d+\.\d+|192\.168\.150\.\d+|onedrive|lab[-_ ]?vpn|second[- ]?brain|obsidian",
            re.IGNORECASE,
        )
        matches = forbidden.findall(src)
        self.assertEqual(matches, [], f"Forbidden repo-specific strings found: {matches}")


class CliAndThemeTests(unittest.TestCase):
    def test_parse_cli_flags_and_worker_forwarding(self) -> None:
        args, extra = tui.parse_cli_args([
            "--title", "my-repo",
            "--subtitle", "Zero-dependency setup",
            "--worker", "/tmp/my-repo/install.sh",
            "--log-name", "my-repo",
            "--",
            "--agent", "all",
        ])
        self.assertEqual(args.title, "my-repo")
        self.assertEqual(args.subtitle, "Zero-dependency setup")
        self.assertEqual(args.worker, "/tmp/my-repo/install.sh")
        self.assertEqual(args.log_name, "my-repo")
        self.assertEqual(extra, ["--agent", "all"])

        args2, extra2 = tui.parse_cli_args(["--demo", "--custom-flag"])
        self.assertTrue(args2.demo)
        self.assertEqual(extra2, ["--custom-flag"])

    def test_theme_loading_and_color_engine(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            themes_dir = tmp_path / "themes"
            themes_dir.mkdir()
            (themes_dir / "custom-nord.sh").write_text(
                'name="Nord"\nmode="dark"\naccent="blue"\nblue="#88c0d0"\nfg="#eceff4"\n',
                encoding="utf-8",
            )
            state_dir = tmp_path / "state" / "dotfiles"
            state_dir.mkdir(parents=True)
            (state_dir / "theme").write_text("custom-nord\n", encoding="utf-8")

            with mock.patch.dict(os.environ, {"XDG_STATE_HOME": str(tmp_path / "state")}, clear=False):
                os.environ.pop("TUI_THEME", None)
                os.environ.pop("TUI_THEME_FILE", None)
                tid, pal = tui.load_palette(tmp_path)
                self.assertEqual(tid, "custom-nord")
                self.assertEqual(pal["name"], "Nord")
                self.assertEqual(pal["blue"], "#88c0d0")

                for tc in (True, False):
                    ce = tui.ColorEngine(pal, truecolor=tc)
                    self.assertEqual(ce.accent_hex, "#88c0d0")
                    out = ce.paint(ce.accent_hex, "hello", bold=True)
                    self.assertIn("hello", out)

                app = tui.InstallerTUI(base_dir=tmp_path, title="demo", demo=True)
                self.assertEqual(app.state.theme_id, "custom-nord")
                (themes_dir / "alt.sh").write_text('name="Alt"\naccent="red"\nred="#ff5555"\n', encoding="utf-8")
                (state_dir / "theme").write_text("alt\n", encoding="utf-8")
                app._reload_theme()
                self.assertEqual(app.state.theme_id, "alt")
                self.assertEqual(app.ce.accent_hex, "#ff5555")
                self.assertIs(app.renderer.ce, app.ce)


class StateMachineAndManualActionTests(unittest.TestCase):
    def test_event_lifecycle_and_manual_action_collection(self) -> None:
        state = tui.AppState(title="tool-kit", subtitle="Standalone Installer")
        state.handle_event({"type": "init", "steps": ["Prepare", "Install", "Verify"]})
        self.assertEqual([s.title for s in state.steps], ["Prepare", "Install", "Verify"])

        state.handle_event({"type": "step", "index": 0, "title": "Prepare"})
        state.handle_event({"type": "task_start", "name": "Check prerequisites"})
        state.handle_event({"type": "task_done", "name": "Check prerequisites", "note": "ok"})
        state.handle_event({"type": "step", "index": 1, "title": "Install"})
        state.handle_event({"type": "step_skip"})
        state.handle_event({"type": "step", "index": 2, "title": "Verify"})
        state.handle_event({"type": "task_start", "name": "Link files"})
        state.handle_event({"type": "detail", "text": "Linking config"})
        state.handle_event({"type": "task_warn", "name": "Link files", "note": "permission check"})
        state.handle_event({"type": "task_skip", "name": "Optional extra"})

        self.assertEqual(state.steps[0].status, "done")
        self.assertEqual(state.steps[1].status, "skip")
        self.assertEqual(state.steps[2].status, "running")
        self.assertEqual(state.steps[2].warnings, 1)

        # Emit duplicate manual_action -> should deduplicate cleanly without incrementing step warnings
        action_ev = {
            "type": "manual_action",
            "title": "Enable Accessibility permissions",
            "steps": ["System Settings -> Privacy & Security -> Accessibility"],
            "verify": "my-doctor",
        }
        state.handle_event(action_ev)
        state.handle_event(action_ev)
        self.assertEqual(len(state.manual_actions), 1)
        self.assertEqual(state.steps[2].warnings, 1)

        # Done event closes running step and accepts optional inline manual_actions
        state.handle_event({
            "type": "done",
            "backup": "~/.local/state/tool-kit/backup/1",
            "next": "Restart your shell.",
            "reboot": True,
            "manual_actions": [
                {"title": "Restart desktop apps", "steps": ["Quit and reopen desktop clients"], "verify": ""}
            ],
        })
        self.assertTrue(state.finished)
        self.assertFalse(state.failed)
        self.assertEqual(state.target_progress, 1.0)
        self.assertEqual(state.steps[2].status, "warn")
        self.assertEqual(len(state.manual_actions), 2)
        self.assertIn("Reboot recommended", state.reboot_note)

    def test_dynamic_steps_without_init(self) -> None:
        state = tui.AppState(title="mini")
        state.handle_event({"type": "step", "index": 0, "title": "First"})
        state.handle_event({"type": "step", "index": 1, "title": "Second"})
        state.handle_event({"type": "finish", "summary": "All done"})
        self.assertEqual(len(state.steps), 2)
        self.assertEqual(state.steps[0].status, "done")
        self.assertEqual(state.steps[1].status, "done")
        self.assertEqual(state.summary_label, "All done")


class ModalAndRendererTests(unittest.TestCase):
    SIZES = [(140, 45), (100, 32), (80, 24), (60, 20), (45, 16)]

    def _make_renderer(self) -> tui.ZenRenderer:
        ce = tui.ColorEngine(tui.DEFAULT_PALETTE, truecolor=True)
        return tui.ZenRenderer(ce)

    def test_render_all_views_and_modals_across_sizes(self) -> None:
        renderer = self._make_renderer()
        state = tui.AppState(title="modular-cli", subtitle="Portable toolkit", demo=True)
        state.handle_event({"type": "init", "steps": ["Profile", "Install", "Verify"]})
        state.handle_event({"type": "step", "index": 0, "title": "Profile"})
        state.handle_event({"type": "task_done", "name": "Detected platform", "note": "macOS"})
        state.handle_event({"type": "step", "index": 1, "title": "Install"})
        state.handle_event({"type": "task_start", "name": "Applying configuration"})
        state.handle_event({"type": "detail", "text": "Writing config"})

        # 1. Active installing screen
        for cols, rows in self.SIZES:
            frame = renderer.render(state, cols, rows, time.monotonic())
            self.assertIn("\x1b[?2026h", frame)
            self.assertIn("\x1b[?2026l", frame)
            plain = tui.strip_ansi(frame)
            self.assertIn("modular-cli", plain)

        # 2. Done screen WITH prominent Manual Steps Remaining box
        done_state = tui.AppState(title="modular-cli", subtitle="Portable toolkit")
        done_state.handle_event({"type": "init", "steps": [f"Step {i}" for i in range(1, 7)]})
        for i in range(6):
            done_state.handle_event({"type": "step", "index": i, "title": f"Step {i + 1}"})
        done_state.handle_event({
            "type": "manual_action",
            "title": "Enable Accessibility permissions",
            "steps": ["System Settings -> Privacy & Security -> Accessibility -> enable helper apps"],
            "verify": "tool-doctor",
        })
        done_state.handle_event({"type": "done", "next": "Open a new terminal."})
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(done_state, cols, rows, time.monotonic()))
            self.assertIn("Manual Steps Remaining", plain)
            self.assertIn("Enable Accessibility", plain)
            if rows >= 24:
                self.assertIn("tool-doctor", plain)

        # 3. request_manual modal
        state.modal = tui.ModalState(
            kind="manual",
            req_id="m1",
            title="Manual Step — Sync Folder Setup",
            subtitle="One-time interactive configuration required",
            manual_steps=[
                "Open the application from Applications",
                "Select Mirror files in Preferences and wait for sync to complete",
            ],
            continue_label="Verify & Continue",
            skip_label="Skip for now",
            manual_verify="ls -la ~/My\\ Drive",
        )
        for cols, rows in self.SIZES:
            frame = renderer.render(state, cols, rows, time.monotonic())
            plain = tui.strip_ansi(frame)
            self.assertIn("MANUAL ACTION", plain)
            self.assertIn("Sync Folder", plain)

        # 4. request_select modal
        state.modal = tui.ModalState(
            kind="select",
            req_id="s1",
            title="Choose Profile",
            subtitle="Pick personal or work defaults",
            options=[
                tui.SelectOption("home", "Home Setup", "Personal defaults"),
                tui.SelectOption("pro", "Pro Setup", "Work defaults"),
            ],
            cursor=0,
        )
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(state, cols, rows, time.monotonic()))
            self.assertIn("Choose Profile", plain)

        # 5. request_checklist modal
        items = tui.normalize_checklist_items([
            {"id": "pkg-a", "label": "pkg-a", "description": "Core utility", "category": "Core", "selected": True, "installed": True},
            {"id": "pkg-b", "label": "pkg-b", "description": "Extra utility", "category": "Extras", "selected": False},
        ])
        state.modal = tui.ModalState(
            kind="checklist",
            req_id="c1",
            title="Select Packages",
            subtitle="Space to toggle",
            checklist_items=items,
            checklist_rows=tui.build_checklist_rows(items, ""),
            cursor=1,
            confirm_label="install",
        )
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(state, cols, rows, time.monotonic()))
            self.assertIn("Select Packages", plain)

        # 6. request_prompt modal
        state.modal = tui.ModalState(
            kind="prompt",
            req_id="p1",
            title="Server Configuration",
            fields=[{"key": "host", "label": "Host IP", "value": "", "required": False, "placeholder": "optional"}],
        )
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(state, cols, rows, time.monotonic()))
            self.assertIn("Server Configuration", plain)

        # 7. request_confirm modal
        state.modal = tui.ModalState(
            kind="confirm",
            req_id="cf1",
            title="Confirm Cleanup",
            items=[f"/tmp/item-{i}" for i in range(12)],
            confirm_label="Proceed",
            cancel_label="Cancel",
        )
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(state, cols, rows, time.monotonic()))
            self.assertIn("Confirm Cleanup", plain)
            self.assertIn("and 2 more", plain)

        # 8. password modal never leaks plaintext
        state.modal = tui.ModalState(
            kind="password",
            req_id="sudo",
            title="Administrator Password",
            subtitle="Installing packages",
            password_value="s3cr3t!",
        )
        plain_pw = tui.strip_ansi(renderer.render(state, 100, 32, time.monotonic()))
        self.assertIn("Administrator Password", plain_pw)
        self.assertIn("•••••••", plain_pw)
        self.assertNotIn("s3cr3t!", plain_pw)

        # 9. Log drawer
        state.modal = None
        state.show_logs = True
        for cols, rows in self.SIZES:
            plain = tui.strip_ansi(renderer.render(state, cols, rows, time.monotonic()))
            self.assertIn("Installation Log", plain)

    def test_request_manual_key_handling_replies(self) -> None:
        app = tui.InstallerTUI(title="test", demo=True)
        sent: list[tuple[str, dict]] = []
        app._send_reply = lambda rid, payload: sent.append((rid, payload))  # type: ignore[method-assign]

        # Continue (ENTER)
        app._open_modal_from_event({
            "type": "request_manual",
            "id": "m-cont",
            "title": "Manual Step",
            "subtitle": "Do the thing",
            "steps": ["Step 1", "Step 2"],
            "continue_label": "Verify & Continue",
            "skip_label": "Skip for now",
        })
        app._handle_key("ENTER")
        self.assertIsNone(app.state.modal)

        # Skip (s)
        app._open_modal_from_event({
            "type": "request_manual",
            "id": "m-skip",
            "title": "Manual Step",
            "steps": ["Step 1"],
            "skip_label": "Skip for now",
        })
        app._handle_key("s")
        self.assertIsNone(app.state.modal)

        # Cancel (ESC)
        app._open_modal_from_event({
            "type": "request_manual",
            "id": "m-esc",
            "title": "Manual Step",
            "steps": ["Step 1"],
        })
        app._handle_key("ESC")
        self.assertIsNone(app.state.modal)

        # Disabled skip_label ignores 's'
        app._open_modal_from_event({
            "type": "request_manual",
            "id": "m-noskip",
            "title": "Required Step",
            "steps": ["Must do this"],
            "skip_label": "",
        })
        app._handle_key("s")
        self.assertIsNotNone(app.state.modal)
        app._handle_key("ENTER")
        self.assertIsNone(app.state.modal)

        self.assertEqual(
            sent,
            [
                ("m-cont", {"id": "m-cont", "skipped": False, "cancelled": False}),
                ("m-skip", {"id": "m-skip", "skipped": True, "cancelled": False}),
                ("m-esc", {"id": "m-esc", "skipped": False, "cancelled": True}),
                ("m-noskip", {"id": "m-noskip", "skipped": False, "cancelled": False}),
            ],
        )

    def test_select_checklist_prompt_confirm_key_handling(self) -> None:
        app = tui.InstallerTUI(title="test", demo=True)
        sent: list[tuple[str, dict]] = []
        app._send_reply = lambda rid, payload: sent.append((rid, payload))  # type: ignore[method-assign]

        # Select
        app._open_modal_from_event({
            "type": "request_select",
            "id": "sel1",
            "title": "Profile",
            "options": [
                {"value": "home", "label": "Home"},
                {"value": "pro", "label": "Pro"},
            ],
        })
        app._handle_key("DOWN")
        app._handle_key("ENTER")

        # Checklist: toggle first off, filter, submit
        app._open_modal_from_event({
            "type": "request_checklist",
            "id": "chk1",
            "title": "Components",
            "items": [
                {"id": "alpha", "label": "alpha", "category": "A", "selected": True},
                {"id": "beta", "label": "beta", "category": "B", "selected": False},
            ],
        })
        app._handle_key("SPACE")  # unselect alpha, move to beta
        app._handle_key("SPACE")  # select beta
        app._handle_key("/")
        for ch in ("b", "e", "t", "a"):
            app._handle_key(ch)
        app._handle_key("ENTER")  # exit filter
        app._handle_key("ENTER")  # submit checklist

        # Prompt: required + optional field + UTF-8 & space
        app._open_modal_from_event({
            "type": "request_prompt",
            "id": "prm1",
            "title": "Identity",
            "fields": [
                {"key": "name", "label": "Full Name", "default": "", "required": True},
                {"key": "note", "label": "Optional Note", "default": "", "required": False},
            ],
        })
        app._handle_key("TAB")
        app._handle_key("ENTER")  # should fail validation on required name
        self.assertIsNotNone(app.state.modal)
        self.assertIn("Required: Full Name", app.state.modal.error)
        app._handle_key("UP")
        for ch in "João":
            app._handle_key(ch)
        app._handle_key("SPACE")
        for ch in "Silva":
            app._handle_key(ch)
        app._handle_key("ENTER")  # advance to optional field
        app._handle_key("ENTER")  # submit with empty optional field

        # Confirm
        app._open_modal_from_event({"type": "request_confirm", "id": "cfm1", "title": "Proceed?"})
        app._handle_key("n")

        self.assertEqual(
            sent,
            [
                ("sel1", {"id": "sel1", "index": 1, "value": "pro", "label": "Pro", "cancelled": False}),
                ("chk1", {"id": "chk1", "cancelled": False, "selected": ["beta"], "chosen": ["beta"]}),
                ("prm1", {"id": "prm1", "cancelled": False, "values": {"name": "João Silva", "note": ""}}),
                ("cfm1", {"id": "cfm1", "confirmed": False}),
            ],
        )

    def test_request_apps_brewfile_backward_compat(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            (base / "Brewfile.apps").write_text(
                '# ── Browsers\ncask "firefox" # Web browser\ncask "chrome" # Alt browser\n',
                encoding="utf-8",
            )
            (base / "Brewfile").write_text(
                '# ── CLI\nbrew "ripgrep" # Fast search\n',
                encoding="utf-8",
            )
            app = tui.InstallerTUI(base_dir=base, title="compat", demo=True)
            app._open_modal_from_event({
                "type": "request_apps",
                "id": "apps-1",
                "title": "Select Apps",
                "default_unselected": ["chrome"],
                "probe_brew": False,
            })
            assert app.state.modal is not None
            by_id = {it.id: it for it in app.state.modal.checklist_items}
            self.assertEqual(set(by_id.keys()), {"firefox", "chrome", "ripgrep"})
            self.assertTrue(by_id["firefox"].selected)
            self.assertFalse(by_id["chrome"].selected)
            self.assertTrue(by_id["ripgrep"].selected)

    def test_modal_overrides_show_logs_for_all_modal_types(self) -> None:
        app = tui.InstallerTUI(title="test", demo=True)
        events = [
            {"type": "request_confirm", "id": "e1", "title": "Confirm"},
            {"type": "request_prompt", "id": "e2", "title": "Prompt", "fields": [{"key": "k", "label": "K"}]},
            {"type": "request_select", "id": "e3", "title": "Select", "options": ["a", "b"]},
            {"type": "request_checklist", "id": "e4", "title": "Checklist", "items": ["x"]},
            {"type": "request_apps", "id": "e5", "title": "Apps", "items": ["y"]},
            {"type": "request_manual", "id": "e6", "title": "Manual", "steps": ["Do step"]},
        ]
        for ev in events:
            app.state.show_logs = True
            app.state.modal = None
            app._open_modal_from_event(ev)
            self.assertIsNotNone(app.state.modal, f"Modal not opened for {ev['type']}")
            self.assertFalse(app.state.show_logs, f"show_logs not cleared for {ev['type']}")

    def test_read_key_burst_arrow_enter_space_utf8_and_pgup(self) -> None:
        r_fd, w_fd = os.pipe()
        try:
            os.write(w_fd, b"\x1b[B\r " + "ç".encode("utf-8") + b"\x1b[5~")
            self.assertEqual(tui.read_key(r_fd), "DOWN")
            self.assertEqual(tui.read_key(r_fd), "ENTER")
            self.assertEqual(tui.read_key(r_fd), "SPACE")
            self.assertEqual(tui.read_key(r_fd), "ç")
            self.assertEqual(tui.read_key(r_fd), "PGUP")
        finally:
            os.close(r_fd)
            os.close(w_fd)

    def test_tty_start_end_and_suspend_resume_dispatch(self) -> None:
        app = tui.InstallerTUI(title="test", demo=True)
        replies: list[dict] = []
        app._send_reply = lambda _rid, payload: replies.append(payload)  # type: ignore[method-assign]

        app._dispatch_event({"type": "tty_start", "reason": "Interactive auth"})
        self.assertTrue(app.state.tty_suspended)
        app._dispatch_event({"type": "tty_end"})
        self.assertFalse(app.state.tty_suspended)

        app._dispatch_event({"type": "tty_suspend", "reason": "Legacy suspend"})
        self.assertTrue(app.state.tty_suspended)
        app._dispatch_event({"type": "tty_resume"})
        self.assertFalse(app.state.tty_suspended)

        self.assertEqual(replies, [{"ok": True}, {"ok": True}, {"ok": True}, {"ok": True}])

    def test_post_summary_and_plain_manual_box_cli(self) -> None:
        app = tui.InstallerTUI(title="my-tool", demo=True)
        app.state.handle_event({"type": "init", "steps": ["Install"]})
        app.state.handle_event({"type": "step", "index": 0, "title": "Install"})
        app.state.handle_event({
            "type": "manual_action",
            "title": "Grant Full Disk Access",
            "steps": ["System Settings -> Privacy & Security -> Full Disk Access"],
            "verify": "my-tool-doctor",
        })
        app.state.handle_event({"type": "done", "next": "All set."})

        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            app._print_post_summary()
        plain = tui.strip_ansi(buf.getvalue())
        self.assertIn("✓ my-tool", plain)
        self.assertIn("Manual Steps Remaining (1)", plain)
        self.assertIn("Grant Full Disk Access", plain)
        self.assertIn("Verify: my-tool-doctor", plain)

        # CLI --print-manual-box fallback
        payload = json.dumps({
            "title": "Restart client",
            "steps": ["Quit and reopen app"],
            "verify": "check-cmd",
        }) + "\n"
        res = subprocess.run(
            [sys.executable, "-B", str(TUI_PATH), "--print-manual-box"],
            input=payload,
            capture_output=True,
            text=True,
            check=True,
        )
        cli_plain = tui.strip_ansi(res.stdout)
        self.assertIn("Manual Steps Remaining (1)", cli_plain)
        self.assertIn("Restart client", cli_plain)
        self.assertIn("Verify: check-cmd", cli_plain)


class PasswordAndAskpassTests(unittest.TestCase):
    def test_async_password_validation_and_esc_cancel(self) -> None:
        app = tui.InstallerTUI(title="test", demo=True)
        app.tty_fd = 1
        ev = threading.Event()
        box: dict = {}
        app._askpass_waiter = (ev, box)
        modal = tui.ModalState(kind="password", req_id="sudo", title="Administrator Password")
        app.state.modal = modal

        started = threading.Event()
        release = threading.Event()
        lock_free: list[bool] = []

        def fake_validate(pw: str) -> bool:
            acquired = app.state.lock.acquire(blocking=False)
            lock_free.append(acquired)
            if acquired:
                app.state.lock.release()
            started.set()
            release.wait(timeout=2.0)
            return pw == "secret"

        app._validate_sudo_password = fake_validate  # type: ignore[method-assign]
        for ch in "secret":
            app._handle_key(ch)
        app._handle_key("ENTER")
        self.assertTrue(started.wait(timeout=2.0))
        self.assertTrue(modal.password_validating)
        release.set()
        self.assertTrue(ev.wait(timeout=2.0))
        self.assertEqual(lock_free, [True])
        self.assertEqual(box, {"ok": True, "password": "secret"})

        # ESC cancel wakes waiter with ok=False
        ev2 = threading.Event()
        box2: dict = {}
        app._askpass_waiter = (ev2, box2)
        app.state.modal = tui.ModalState(kind="password", req_id="sudo", title="Administrator Password")
        app._handle_key("ESC")
        self.assertTrue(ev2.is_set())
        self.assertEqual(box2, {"ok": False})
        self.assertGreater(app._sudo_cancel_until, time.monotonic())

    def test_askpass_socket_server_roundtrip_and_cleanup(self) -> None:
        app = tui.InstallerTUI(title="test", demo=False)
        app._start_askpass_server()
        ask_dir = app._askpass_dir
        script = app._askpass_script
        assert ask_dir is not None and script is not None
        try:
            self.assertEqual(stat.S_IMODE(ask_dir.stat().st_mode), 0o700)
            self.assertEqual(stat.S_IMODE((ask_dir / "askpass.sock").stat().st_mode), 0o600)

            app._cached_sudo_pw = "ram-secret"
            res = subprocess.run([str(script), "Password:"], capture_output=True, text=True, timeout=5, check=False)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout.strip(), "ram-secret")

            app._cached_sudo_pw = None
            app.state.tty_suspended = True
            res2 = subprocess.run([str(script), "Password:"], capture_output=True, text=True, timeout=5, check=False)
            self.assertEqual(res2.returncode, 1)
            self.assertEqual(res2.stdout, "")
        finally:
            app._stop_askpass_server()

        self.assertIsNone(app._cached_sudo_pw)
        self.assertFalse(ask_dir.exists())


class PtyIntegrationTests(unittest.TestCase):
    def test_demo_auto_pty_smoke_and_no_log_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ)
            env["XDG_STATE_HOME"] = tmp
            rc, output = _run_pty(
                [sys.executable, "-B", str(TUI_PATH), "--title", "demo-app", "--subtitle", "Smoke test", "--demo-auto"],
                env=env,
            )
            self.assertEqual(rc, 0, f"Demo TUI exited with {rc}")
            self.assertIn("\x1b[?1049h", output)
            self.assertIn("\x1b[?1049l", output)
            self.assertIn("\x1b[?25h", output)
            plain = tui.strip_ansi(output)
            self.assertIn("demo-app", plain)
            self.assertIn("100%", plain)
            self.assertIn("Manual Steps Remaining", plain)
            self.assertFalse((Path(tmp) / "demo-app" / "last-install.log").exists())

    def test_worker_fd_protocol_end_to_end_pty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            result_file = tmp_path / "worker_replies.json"
            worker_script = tmp_path / "mock_worker.py"
            worker_script.write_text(
                f"""#!{sys.executable} -B
import json, os, sys

assert "--worker" in sys.argv, f"Expected --worker in {{sys.argv}}"
assert "--extra-arg" in sys.argv, f"Expected --extra-arg in {{sys.argv}}"
assert os.environ["TUI_EVENT_FD"] == os.environ["DOTFILES_EVENT_FD"]
assert os.environ["TUI_REPLY_FD"] == os.environ["DOTFILES_REPLY_FD"]

ev_fd = int(os.environ["TUI_EVENT_FD"])
rp_fd = int(os.environ["TUI_REPLY_FD"])
ev_out = os.fdopen(ev_fd, "w", encoding="utf-8", buffering=1)
rp_in = os.fdopen(rp_fd, "r", encoding="utf-8")

def emit(obj):
    ev_out.write(json.dumps(obj) + "\\n")
    ev_out.flush()

def ask(obj):
    emit(obj)
    line = rp_in.readline()
    return json.loads(line)

replies = {{}}
emit({{"type": "init", "steps": ["Choose Profile", "Manual Action", "Finish"]}})

emit({{"type": "step", "index": 0, "title": "Choose Profile"}})
emit({{"type": "task_start", "name": "Selecting profile"}})
replies["select"] = ask({{
    "type": "request_select",
    "id": "prof",
    "title": "Select Profile",
    "options": [{{"value": "home", "label": "Home"}}, {{"value": "pro", "label": "Pro"}}],
}})
emit({{"type": "task_done", "name": "Selecting profile", "note": replies["select"]["value"]}})

emit({{"type": "step", "index": 1, "title": "Manual Action"}})
replies["manual"] = ask({{
    "type": "request_manual",
    "id": "man-1",
    "title": "Manual Verification Step",
    "subtitle": "Please verify manually",
    "steps": ["Complete step A", "Complete step B"],
    "continue_label": "Verify & Continue",
    "skip_label": "Skip for now",
}})
emit({{"type": "task_done", "name": "Manual check", "note": "done"}})

emit({{"type": "step", "index": 2, "title": "Finish"}})
replies["tty_start"] = ask({{"type": "tty_start", "reason": "Quick TTY check"}})
replies["tty_end"] = ask({{"type": "tty_end"}})
emit({{
    "type": "manual_action",
    "title": "Approve system permission",
    "steps": ["Open System Settings -> Privacy"],
    "verify": "run-doctor",
}})
emit({{"type": "done", "summary": "Environment ready", "next": "All done."}})

with open({str(result_file)!r}, "w", encoding="utf-8") as fh:
    json.dump(replies, fh)
""",
                encoding="utf-8",
            )
            os.chmod(worker_script, 0o755)

            stage = {"select": False, "manual": False, "done": False}

            def drive_keys(master_fd: int, plain: str) -> None:
                if not stage["select"] and "Select Profile" in plain:
                    stage["select"] = True
                    time.sleep(0.08)
                    os.write(master_fd, b"\x1b[B\r")  # DOWN + ENTER -> "pro"
                elif stage["select"] and not stage["manual"] and "Manual Verification Step" in plain:
                    stage["manual"] = True
                    time.sleep(0.08)
                    os.write(master_fd, b"s")  # skip manual step
                elif stage["manual"] and not stage["done"] and "Environment ready" in plain:
                    stage["done"] = True
                    time.sleep(0.12)
                    os.write(master_fd, b"\r")  # exit done screen

            env = dict(os.environ)
            env["XDG_STATE_HOME"] = str(tmp_path / "state")
            rc, output = _run_pty(
                [
                    sys.executable,
                    "-B",
                    str(TUI_PATH),
                    "--title",
                    "test-repo",
                    "--subtitle",
                    "E2E Protocol Test",
                    "--worker",
                    str(worker_script),
                    "--",
                    "--extra-arg",
                ],
                env=env,
                on_output=drive_keys,
            )

            self.assertEqual(rc, 0, f"Worker TUI exited with {rc}")
            self.assertTrue(result_file.is_file(), "Worker did not write replies file")
            replies = json.loads(result_file.read_text(encoding="utf-8"))
            self.assertEqual(replies["select"]["id"], "prof")
            self.assertEqual(replies["select"]["value"], "pro")
            self.assertEqual(replies["manual"], {"id": "man-1", "skipped": True, "cancelled": False})
            self.assertEqual(replies["tty_start"], {"ok": True})
            self.assertEqual(replies["tty_end"], {"ok": True})

            plain = tui.strip_ansi(output)
            self.assertIn("test-repo", plain)
            self.assertIn("Manual Steps Remaining (1)", plain)
            self.assertIn("Approve system permission", plain)
            self.assertIn("Verify: run-doctor", plain)
            self.assertTrue((tmp_path / "state" / "test-repo" / "last-install.log").is_file())


class DotfilesIntegrationTests(unittest.TestCase):
    def test_brewfile_apps_catalog_and_exclusions(self) -> None:
        apps_text = (REPO / "Brewfile.apps").read_text(encoding="utf-8")
        tokens = re.findall(r'^\s*(?:brew|cask)\s+"([^"]+)"', apps_text, flags=re.MULTILINE)
        for required in (
            "ghostty",
            "google-chrome",
            "visual-studio-code",
            "onedrive",
            "claude",
            "claude-code",
            "chatgpt",
            "codex",
            "antigravity",
            "antigravity-cli",
        ):
            self.assertIn(required, tokens, f"Missing {required} in Brewfile.apps")
        self.assertNotIn("obsidian", tokens, "obsidian belongs in second-brain repo, not dotfiles")

    def test_zprofile_exposes_google_cloud_sdk_bin_without_duplicates(self) -> None:
        zsh = shutil.which("zsh")
        if zsh is None:
            self.skipTest("zsh not available")

        zprofile_src = (REPO / "zsh" / ".zprofile").read_text(encoding="utf-8")
        patched = (
            zprofile_src.replace("/opt/homebrew/bin/brew", "/nonexistent/homebrew/bin/brew")
            .replace("/usr/local/bin/brew", "/nonexistent/usr-local/bin/brew")
        )

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            tmp_home = tmp_path / "home"
            local_bin = tmp_home / ".local" / "bin"
            local_bin.mkdir(parents=True)

            prefix_with_sdk = tmp_path / "prefix_with_sdk"
            sdk_bin = prefix_with_sdk / "share" / "google-cloud-sdk" / "bin"
            sdk_bin.mkdir(parents=True)

            prefix_without_sdk = tmp_path / "prefix_without_sdk"
            prefix_without_sdk.mkdir(parents=True)

            zprofile_tmp = tmp_path / ".zprofile"
            zprofile_tmp.write_text(patched, encoding="utf-8")

            res_with = subprocess.run(
                [zsh, "-fc", 'source "$1" && print -r -- "$PATH"', "_", str(zprofile_tmp)],
                env={
                    "HOME": str(tmp_home),
                    "HOMEBREW_PREFIX": str(prefix_with_sdk),
                    "PATH": f"{sdk_bin}:/usr/bin:/bin",
                },
                capture_output=True,
                text=True,
                check=True,
            )
            parts_with = res_with.stdout.strip().split(":")
            self.assertEqual(parts_with[0], str(local_bin))
            self.assertEqual(parts_with.count(str(sdk_bin)), 1)

            res_without = subprocess.run(
                [zsh, "-fc", 'source "$1" && print -r -- "$PATH"', "_", str(zprofile_tmp)],
                env={
                    "HOME": str(tmp_home),
                    "HOMEBREW_PREFIX": str(prefix_without_sdk),
                    "PATH": "/usr/bin:/bin",
                },
                capture_output=True,
                text=True,
                check=True,
            )
            parts_without = res_without.stdout.strip().split(":")
            self.assertEqual(parts_without[0], str(local_bin))
            self.assertNotIn(str(prefix_without_sdk / "share" / "google-cloud-sdk" / "bin"), parts_without)

    def test_live_install_sh_pty_integration(self) -> None:
        if shutil.which("xcode-select") is None:
            self.skipTest("xcode-select shim not available")
        if not (Path("/opt/homebrew/bin/brew").is_file() or Path("/usr/local/bin/brew").is_file()):
            self.skipTest("brew binary/shim not available")

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            fake_home = tmp_path / "home"
            fake_home.mkdir()
            sent_enter = {"done": False}

            def drive_done(master_fd: int, plain: str) -> None:
                if not sent_enter["done"] and "Manual Steps Remaining" in plain:
                    sent_enter["done"] = True
                    time.sleep(0.15)
                    os.write(master_fd, b"\r")

            env = dict(os.environ)
            env["HOME"] = str(fake_home)
            env["XDG_CONFIG_HOME"] = str(fake_home / ".config")
            env["XDG_STATE_HOME"] = str(fake_home / ".local" / "state")
            env["XDG_CACHE_HOME"] = str(fake_home / ".cache")
            env["XDG_DATA_HOME"] = str(fake_home / ".local" / "share")
            env["SHELL"] = "/bin/zsh"
            env["DOTFILES_PROFILE"] = "home"
            env["DOTFILES_SKIP"] = "cloud brew configs ssh github macos debloat trash theme"

            rc, output = _run_pty(
                [
                    sys.executable,
                    "-B",
                    str(TUI_PATH),
                    "--title",
                    "dotfiles",
                    "--subtitle",
                    "macOS Foundation Installer",
                    "--worker",
                    str(REPO / "install.sh"),
                ],
                env=env,
                timeout=20.0,
                on_output=drive_done,
            )
            self.assertEqual(rc, 0, f"Live install.sh PTY exited with {rc}")
            plain = tui.strip_ansi(output)
            self.assertIn("Manual Steps Remaining", plain)
            self.assertIn("Enable macOS Accessibility permissions", plain)
            profile_file = fake_home / ".config" / "dotfiles" / "profile"
            self.assertTrue(profile_file.is_file(), "install.sh did not write ~/.config/dotfiles/profile")
            profile_text = profile_file.read_text(encoding="utf-8")
            self.assertIn('PROFILE="home"', profile_text)
            self.assertIn('CLOUD_PROVIDER="gdrive"', profile_text)


if __name__ == "__main__":
    unittest.main()
