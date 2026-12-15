"""python3 -m unittest discover tests   (no packages, no Codex, no network)"""

import json
import os
import stat
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

TMP = tempfile.mkdtemp()
os.environ["CODEX_BRIDGE_HOME"] = os.path.join(TMP, "bridge")
sys.path.insert(0, str(Path(__file__).parents[1] / "amit-mizrachi/mcp/codex-bridge"))

import server  # noqa: E402
import transcript  # noqa: E402

CALL = "toolu_call"


def user(content, **extra):
    return {"type": "user", "message": {"content": content}, **extra}


def assistant(*blocks, **extra):
    return {"type": "assistant", "message": {"content": list(blocks)}, **extra}


def text(value):
    return {"type": "text", "text": value}


def result(value):
    return user([{"type": "tool_result", "tool_use_id": "x", "content": value}])


def call(tool_use_id=CALL, **extra):
    return assistant({"type": "tool_use", "id": tool_use_id, "name": "codex_advise", "input": {}}, **extra)


class Case(unittest.TestCase):
    def setUp(self):
        self.config = Path(tempfile.mkdtemp(dir=TMP))
        patcher = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": str(self.config)})
        patcher.start()
        self.addCleanup(patcher.stop)

    def write(self, *records, name="proj/session.jsonl"):
        path = self.config / "projects" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(json.dumps(r) + "\n" for r in records))
        return path

    def render(self, *records):
        self.write(*records, call())
        return transcript.conversation(CALL, wait=0)[0]


class Finding(Case):
    def test_picks_the_conversation_that_made_the_call(self):
        self.write(user("other"), call("toolu_other"), name="proj/b.jsonl")
        mine = self.write(user("mine"), call(), name="proj/a.jsonl")
        self.assertEqual(transcript.find_transcript(CALL, wait=0), mine)

    def test_subagent_conversation(self):
        self.write(user("parent"), call("toolu_agent"))
        sub = self.write(user("child"), call(), name="proj/session/subagents/agent-1.jsonl")
        self.assertEqual(transcript.find_transcript(CALL, wait=0), sub)

    def test_merely_mentioning_the_id_is_not_a_match(self):
        self.write(user("see " + CALL), result(CALL), {"type": "api-request-blob", "x": call()})
        with self.assertRaisesRegex(ValueError, "nothing was sent"):
            transcript.find_transcript(CALL, wait=0)

    def test_waits_for_a_late_write(self):
        path = self.write(user("hi"))
        real_sleep = time.sleep

        def late(seconds):
            path.write_text(path.read_text() + json.dumps(call()) + "\n")
            real_sleep(0)

        with mock.patch.object(transcript.time, "sleep", late):
            self.assertEqual(transcript.find_transcript(CALL, wait=2), path)


class Rendering(Case):
    def test_shows_messages_calls_and_results_up_to_the_call(self):
        self.write(user("fix it"), assistant(text("looking"), {"type": "tool_use", "id": "x", "name": "Bash",
                   "input": {"command": "ls"}}), result([text("a.py")]), call(cwd="/repo"), user("later"))
        out, cwd = transcript.conversation(CALL, wait=0)
        for part in ("fix it", "looking", "TOOL CALL Bash", '"ls"', "a.py"):
            self.assertIn(part, out)
        self.assertNotIn("later", out)
        self.assertEqual(cwd, "/repo")

    def test_starts_at_the_last_compaction(self):
        out = self.render(user("ancient"), user("summary of it", isCompactSummary=True), user("new"))
        self.assertNotIn("ancient", out)
        self.assertIn("summary of it", out)
        self.assertIn("new", out)

    def test_skips_thinking_bookkeeping_images_and_the_builtin_advisor(self):
        out = self.render(
            user("go"), {"type": "api-request-blob", "message": {"content": "BLOB"}},
            assistant({"type": "thinking", "thinking": "THOUGHT"}),
            assistant({"type": "advisor_tool_result", "content": {"text": "ADVICE"}}),
            user([{"type": "image", "source": {"data": "BASE64"}}]),
            result([{"type": "image", "source": {"data": "BASE64"}}]))
        for part in ("BLOB", "THOUGHT", "ADVICE", "BASE64"):
            self.assertNotIn(part, out)
        self.assertEqual(out.count("[image omitted]"), 2)

    def test_redacts_secrets_even_where_text_is_cut(self):
        secrets = ["AKIA" + "A" * 16, "ghp_" + "a" * 36, "sk-ant-" + "b" * 40, "sk-proj-" + "c" * 40,
                   "xoxb-" + "1" * 20,
                   "-----BEGIN RSA PRIVATE KEY-----\nQUJD\n-----END RSA PRIVATE KEY-----"]
        edge = "x" * (transcript.CLIP_STEPS[0] * 2 // 3 - 10)
        out = self.render(user("keys " + " ".join(secrets)), result(edge + secrets[0] + "y" * 9000))
        for secret in secrets:
            self.assertNotIn(secret[-14:], out)
        self.assertNotIn("AKIAAA", out)

    def test_redaction_leaves_ordinary_words_alone(self):
        words = "task-management-of-the-integration-sync-worker"
        self.assertEqual(transcript.redact(words), words)

    def test_nothing_is_cut_when_it_fits(self):
        self.assertIn("z" * 50_000, self.render(user("go"), result("z" * 50_000)))

    def test_large_conversation_fits_and_keeps_what_matters(self):
        records = [user("ORIGINAL REQUEST")]
        for i in range(400):
            records += [assistant(text(f"step {i} " + "w" * 1500)), result("r" * 20000)]
            if i % 50 == 0:
                records.append(user(f"correction {i}"))
        records.append(result("NEWEST RESULT"))
        out = self.render(*records)
        self.assertLess(len(out), transcript.BUDGET * 1.05)
        for part in ("ORIGINAL REQUEST", "correction 0", "correction 350", "step 399", "NEWEST RESULT",
                     "entries left out"):
            self.assertIn(part, out)


class Server(Case):
    def fake_codex(self, body):
        path = Path(tempfile.mkdtemp(dir=TMP)) / "codex"
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)
        patcher = mock.patch.object(server, "CODEX_BIN", str(path))
        patcher.start()
        self.addCleanup(patcher.stop)

    ECHO = ("""python3 -c 'import json,sys; print(json.dumps({"type":"item.completed","item":"""
            """{"type":"agent_message","text":"GOT["+sys.stdin.read()+"]"}}))'\n""")

    def advise(self, meta, arguments=None):
        return server.handle({"id": 1, "method": "tools/call", "params": {
            "name": "codex_advise", "arguments": arguments or {}, "_meta": meta}})

    def test_conversation_reaches_codex_and_leaves_no_copy(self):
        self.fake_codex(self.ECHO)
        self.write(user("CANARY"), call(cwd=TMP))
        out = self.advise({server.TOOL_USE_ID_META: CALL})
        self.assertNotIn("isError", out)
        self.assertIn("CANARY", out["content"][0]["text"])
        run = server.newest_run()
        self.assertFalse((run / "stdin.txt").exists())
        self.assertNotIn("CANARY", (run / "meta.json").read_text())
        self.assertEqual(server.read_meta(run)["sandbox"], "read-only")

    def test_stdin_file_is_private(self):
        self.fake_codex("exit 0\n")
        modes = []
        real = server.subprocess.Popen

        def spy(*args, **kwargs):
            modes.append([stat.S_IMODE(f.stat().st_mode) for f in server.RUNS_DIR.glob("*/stdin.txt")])
            return real(*args, **kwargs)

        with mock.patch.object(server.subprocess, "Popen", spy):
            server.wait_for(server.launch("hi", cwd=TMP, stdin_text="secret"), 10)
        self.assertEqual(modes, [[0o600]])

    def test_without_an_id_nothing_is_sent_even_if_the_model_supplies_one(self):
        self.write(user("CANARY"), call())
        with mock.patch.object(server, "launch") as launch:
            out = self.advise({}, {"tool_use_id": CALL})
        self.assertTrue(out["isError"])
        launch.assert_not_called()

    def test_other_runs_still_get_empty_stdin(self):
        self.fake_codex(self.ECHO)
        run = server.launch("hi", cwd=TMP)
        self.assertTrue(server.wait_for(run, 10))
        self.assertIn("GOT[]", server.summarize(run))


if __name__ == "__main__":
    unittest.main()
