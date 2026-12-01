#!/usr/bin/env python3
"""Unit tests for bin/agy-statusline.py."""

from __future__ import annotations

import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SCRIPT = REPO / "bin" / "agy-statusline.py"
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


class AgyStatuslineTests(unittest.TestCase):
    def _run(self, raw_input: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-B", str(SCRIPT)],
            input=raw_input,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            check=False,
        )

    def test_renders_model_context_subagents_and_quota(self) -> None:
        payload = {
            "cwd": "/Users/alice/secret-project",
            "email": "alice@example.com",
            "agent_state": "working",
            "cycle_mode": "plan",
            "model": {"id": "gemini-4-neon", "display_name": "Gemini 4 Neon (High)"},
            "context_window": {
                "context_window_size": 1000000,
                "used_percentage": 42.5,
                "current_usage": {
                    "input_tokens": 25000,
                    "cache_read_input_tokens": 400000,
                    "cache_creation_input_tokens": 0,
                    "output_tokens": 1200,
                },
            },
            "subagents": [
                {"name": "a1", "role": "Researcher", "status": "running"},
                {"name": "a2", "role": "Verifier", "status": "completed"},
            ],
            "task_count": 2,
            "sandbox": {"enabled": True},
            "plan_tier": "Pro",
            "quota": {
                "gemini-5h": {
                    "remaining_fraction": 0.92,
                    "reset_time": "2026-11-30T06:26:00Z",
                    "reset_in_seconds": 17700,
                },
                "gemini-weekly": {
                    "remaining_fraction": 0.99,
                    "reset_time": "2026-12-01T11:26:00Z",
                    "reset_in_seconds": 120000,
                },
            },
            "cost": {"total_usd": 0.42, "estimated": True},
            "terminal_width": 120,
        }
        res = self._run(json.dumps(payload))
        self.assertEqual(res.returncode, 0, res.stderr)
        plain = strip_ansi(res.stdout)
        self.assertIn("WORKING", plain)
        self.assertIn("PLAN", plain)
        self.assertIn("Gemini 4 Neon (High)", plain)
        self.assertIn("42.5%", plain)
        self.assertIn("425K/1.0M", plain)
        self.assertIn("1 sub", plain)
        self.assertIn("2 tasks", plain)
        self.assertIn("sandbox", plain)
        self.assertIn("Pro", plain)
        self.assertIn("5h", plain)
        self.assertIn("8%", plain)
        self.assertIn("4h 55m", plain)
        self.assertIn("weekly", plain)
        self.assertIn("1%", plain)
        self.assertIn("1d 9h", plain)
        self.assertIn("$0.42", plain)

    def test_narrow_width_and_malformed_inputs(self) -> None:
        narrow = {
            "agent_state": "idle",
            "model": {"display_name": "Gemini Very Long Model Display Name"},
            "context_window": {"context_window_size": 1000000, "used_percentage": 85.0},
            "quota": {"gemini-5h": {"remaining_fraction": 0.5}},
            "terminal_width": 60,
        }
        res_narrow = self._run(json.dumps(narrow))
        self.assertEqual(res_narrow.returncode, 0)
        plain = strip_ansi(res_narrow.stdout)
        self.assertIn("READY", plain)
        self.assertIn("85.0%", plain)
        self.assertIn("50%", plain)

        for bad in ("", "   ", "{not json", "[]"):
            res_bad = self._run(bad)
            self.assertEqual(res_bad.returncode, 0)
            self.assertEqual(res_bad.stdout, "")


if __name__ == "__main__":
    unittest.main()
