#!/usr/bin/env python3
"""Unit tests for bin/second-brain-sync.py."""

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
SCRIPT = REPO / "bin" / "second-brain-sync.py"

spec = importlib.util.spec_from_file_location("second_brain_sync", str(SCRIPT))
assert spec is not None and spec.loader is not None
mod = importlib.util.module_from_spec(spec)
sys.modules["second_brain_sync"] = mod
spec.loader.exec_module(mod)


class SecondBrainSyncTests(unittest.TestCase):
    def _setup_env(self, tmp: str) -> tuple[Path, Path, Path, dict[str, str]]:
        root = Path(tmp)
        dev = root / "Developer"
        vault = dev / "second-brain"
        state = root / "state"
        (vault / "01-Projects").mkdir(parents=True)
        (vault / "04-Sessions").mkdir(parents=True)
        state.mkdir(parents=True)
        env = dict(
            os.environ,
            HOME=str(root),
            DEVELOPER_DIR=str(dev),
            SECOND_BRAIN_DIR=str(vault),
            XDG_STATE_HOME=str(state),
            SECOND_BRAIN_NO_AUTO_BACKUP="1",
        )
        return dev, vault, state, env

    def test_scan_developer_indexes_projects_and_preserves_existing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dev, vault, _, env = self._setup_env(tmp)
            # 1. New git project with README
            p1 = dev / "alpha-app"
            p1.mkdir()
            (p1 / "pyproject.toml").write_text("[project]\nname='alpha'\n", encoding="utf-8")
            (p1 / "README.md").write_text("# Alpha\n\nFast CLI for testing.\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(p1), "init", "-b", "main"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            subprocess.run(["git", "-C", str(p1), "remote", "add", "origin", "https://github.com/u/alpha.git"], check=True)

            # 2. Non-git tinker folder & hidden dir
            (dev / "scratch-pad").mkdir()
            (dev / ".hidden-dir").mkdir()

            # 3. Existing curated project should not be overwritten
            curated = vault / "01-Projects" / "curated"
            curated.mkdir(parents=True)
            (curated / "overview.md").write_text("CURATED_CONTENT\n", encoding="utf-8")
            (dev / "curated").mkdir()

            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--scan-developer"],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            created = res.stdout.splitlines()
            self.assertIn("alpha-app", created)
            self.assertIn("scratch-pad", created)
            self.assertNotIn("second-brain", created)
            self.assertNotIn(".hidden-dir", created)

            ov = (vault / "01-Projects" / "alpha-app" / "overview.md").read_text(encoding="utf-8")
            self.assertIn("Fast CLI for testing.", ov)
            self.assertIn("Python", ov)
            self.assertIn("https://github.com/u/alpha.git", ov)
            self.assertTrue((vault / "01-Projects" / "alpha-app" / "decisions.md").is_file())
            self.assertTrue((vault / "01-Projects" / "alpha-app" / "artifacts" / ".gitkeep").is_file())
            self.assertEqual((curated / "overview.md").read_text(encoding="utf-8"), "CURATED_CONTENT\n")

    def test_session_start_hook_creates_project_and_injects_context(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dev, vault, _, env = self._setup_env(tmp)
            proj = dev / "beta-service"
            proj.mkdir()
            payload = {
                "hookEventName": "SessionStart",
                "conversationId": "11111111-2222-3333-4444-555555555555",
                "workspacePaths": [str(proj)],
                "cwd": str(proj),
            }
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--hook"],
                input=json.dumps(payload),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            out = json.loads(res.stdout)
            self.assertIn("injectSteps", out)
            msg = out["injectSteps"][0]["systemMessage"]["systemMessage"]
            self.assertIn("beta-service", msg)
            self.assertTrue((vault / "01-Projects" / "beta-service" / "overview.md").is_file())

    def test_session_start_injects_overview_adrs_sessions_and_redacts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dev, vault, _, env = self._setup_env(tmp)
            proj = dev / "delta-api"
            proj.mkdir()
            pv = vault / "01-Projects" / "delta-api"
            pv.mkdir(parents=True)
            fake_secret = "ghp_1234567890abcdefghijklmnop"
            (pv / "overview.md").write_text(
                "---\ntitle: delta-api Overview\n---\n\n# delta-api\n\n## Purpose\n\nHandles auth routing "
                f"without leaking {fake_secret}.\n",
                encoding="utf-8",
            )
            (pv / "decisions.md").write_text(
                "---\ntitle: delta-api Decisions\n---\n\n| ID | Date | Decision | Status | Record |\n"
                "| --- | --- | --- | --- | --- |\n"
                "| ADR-0001 | 2026-11-01 | Use Ed25519 JWTs | accepted | [[adr-0001-jwt]] |\n"
                "| ADR-0001 | 2026-01-01 | Example | draft | [[adr-0001-example]] |\n",
                encoding="utf-8",
            )
            sdir = vault / "04-Sessions" / "2026-11"
            sdir.mkdir(parents=True)
            (sdir / "2026-11-28-delta-api-11111111.md").write_text(
                "---\ntitle: \"2026-11-28 — Fix JWT clock skew\"\nproject: delta-api\nupdated: 2026-11-28\n---\n\n"
                "### Turn 1: Investigate token expiry\n\n### Turn 2: Add 30s leeway\n",
                encoding="utf-8",
            )
            payload = {
                "hookEventName": "SessionStart",
                "conversationId": "22222222-3333-4444-5555-666666666666",
                "workspacePaths": [str(proj)],
                "cwd": str(proj),
            }
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--hook"],
                input=json.dumps(payload),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            msg = json.loads(res.stdout)["injectSteps"][0]["systemMessage"]["systemMessage"]
            self.assertLessEqual(len(msg), 1800)
            self.assertIn("Handles auth routing", msg)
            self.assertIn("ADR-0001", msg)
            self.assertNotIn("adr-0001-example", msg)
            self.assertIn("Fix JWT clock skew", msg)
            self.assertIn("Add 30s leeway", msg)
            self.assertNotIn(fake_secret, msg)
            self.assertIn("[REDACTED_TOKEN]", msg)

    def test_stop_hook_captures_turns_redacts_secrets_and_updates_single_note(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dev, vault, _, env = self._setup_env(tmp)
            proj = dev / "gamma-tool"
            proj.mkdir()

            transcript = Path(tmp) / "transcript.jsonl"
            fake_secret = "sk-ant-1234567890abcdef123456"
            rows = [
                {"type": "USER_INPUT", "content": "Add caching layer and explain why"},
                {
                    "type": "PLANNER_RESPONSE",
                    "thinking": "INTERNAL_SECRET_THOUGHT_DO_NOT_LOG",
                    "tool_calls": [
                        {"name": "edit_file", "args": {"Path": str(proj / "cache.py")}},
                        {"name": "write_file", "args": {"Path": str(vault / "00-Inbox" / "ignored.md")}},
                    ],
                    "content": "",
                },
                {
                    "type": "PLANNER_RESPONSE",
                    "content": f"Implemented TTL caching in cache.py. Note: avoided storing api_key={fake_secret} in code so secrets stay safe.",
                },
            ]
            transcript.write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")

            payload = {
                "hookEventName": "Stop",
                "terminationReason": "NO_TOOL_CALL",
                "conversationId": "abcdef12-3456-7890-abcd-ef1234567890",
                "workspacePaths": [str(proj)],
                "cwd": str(proj),
                "transcriptPath": str(transcript),
                "artifactDirectoryPath": str(Path(tmp) / ".gemini/antigravity-cli/brain/1"),
            }
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--hook"],
                input=json.dumps(payload),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(json.loads(res.stdout), {"decision": "allow"})

            sessions = list((vault / "04-Sessions").rglob("*.md"))
            self.assertEqual(len(sessions), 1)
            body = sessions[0].read_text(encoding="utf-8")
            self.assertIn("project: gamma-tool", body)
            self.assertIn("- agy", body)
            self.assertIn("Add caching layer", body)
            self.assertIn("cache.py", body)
            self.assertNotIn("INTERNAL_SECRET_THOUGHT_DO_NOT_LOG", body)
            self.assertNotIn(fake_secret, body)
            self.assertIn("[REDACTED", body)
            self.assertNotIn("ignored.md", body)
            self.assertIn("[[overview|gamma-tool]]", body)

            # Second turn updates the same living note instead of creating a duplicate file
            rows.append({"type": "USER_INPUT", "content": "Add unit tests for TTL expiration"})
            rows.append(
                {
                    "type": "PLANNER_RESPONSE",
                    "tool_calls": [{"name": "write_file", "args": {"Path": str(proj / "test_cache.py")}}],
                    "content": "Added test_cache.py covering expiration and eviction behavior across edge cases.",
                }
            )
            transcript.write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")
            res2 = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--hook"],
                input=json.dumps(payload),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res2.returncode, 0)
            sessions2 = list((vault / "04-Sessions").rglob("*.md"))
            self.assertEqual(len(sessions2), 1)
            body2 = sessions2[0].read_text(encoding="utf-8")
            self.assertIn("Turn 2: Add unit tests", body2)
            self.assertIn("test_cache.py", body2)

    def test_stop_hook_ignores_canceled_turns(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dev, vault, _, env = self._setup_env(tmp)
            payload = {
                "hookEventName": "Stop",
                "terminationReason": "USER_CANCELED",
                "conversationId": "99999999-1111-2222-3333-444444444444",
                "lastUserInput": "Do something big",
            }
            res = subprocess.run(
                [sys.executable, "-B", str(SCRIPT), "--hook"],
                input=json.dumps(payload),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0)
            self.assertEqual(json.loads(res.stdout), {"decision": "allow"})
            self.assertEqual(list((vault / "04-Sessions").rglob("*.md")), [])


if __name__ == "__main__":
    unittest.main()
