"""Find the Claude Code conversation a tool call came from, and render it as plain text.

Claude Code sends every MCP call with its tool-use id (`_meta["claudecode/toolUseId"]`) and
writes each conversation to <config dir>/projects/<project>/<session>.jsonl, with subagents in
<session>/subagents/. The transcript that contains the id is the caller's conversation, so a
match is proof, and no match is an error: guessing could send someone else's session.

The transcript format is internal to Claude Code. Record types not known here are skipped.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path

BUDGET = 400_000            # characters, roughly 85-100K tokens
FIRST_LIMIT = 60_000        # the opening request or compact summary
CLIP_STEPS = (8000, 3000, 1000, 400)
RECENT = 20                 # newest entries that keep the largest clip limit
TAIL_BYTES = 4_000_000      # the call was just made, so its record is near the end of the file
FRESH_SECONDS = 600

SECRETS = [re.compile(p) for p in (
    r"-----BEGIN (?:[A-Z]+ )*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END (?:[A-Z]+ )*PRIVATE KEY(?: BLOCK)?-----|\Z)",
    r"(?:AKIA|ASIA)[0-9A-Z]{16}",
    r"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}",
    r"xox[abeprs]-[A-Za-z0-9-]{10,}",
    r"(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}",
    r"eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}",
)]


def projects_dir() -> Path:
    return Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects"


def redact(text: str) -> str:
    for pattern in SECRETS:
        text = pattern.sub("[redacted secret]", text)
    return text


def clip_middle(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    head = limit * 2 // 3
    tail = limit - head
    return f"{text[:head]}\n[... {len(text) - limit} characters cut ...]\n{text[-tail:]}"


# --------------------------------------------------------------------------- #
# finding the conversation
# --------------------------------------------------------------------------- #


def blocks_of(record: dict) -> list:
    message = record.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if isinstance(content, str):
        return [{"type": "text", "text": content}]
    return [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []


def makes_call(record: dict, tool_use_id: str) -> bool:
    return record.get("type") == "assistant" and any(
        b.get("type") == "tool_use" and b.get("id") == tool_use_id for b in blocks_of(record))


def parse(line: str) -> dict:
    try:
        record = json.loads(line)
    except ValueError:
        return {}
    return record if isinstance(record, dict) else {}


def has_call(path: Path, tool_use_id: str) -> bool:
    with path.open("rb") as fh:
        size = fh.seek(0, os.SEEK_END)
        fh.seek(max(0, size - TAIL_BYTES))
        tail = fh.read().decode("utf-8", "replace")
    return any(tool_use_id in line and makes_call(parse(line), tool_use_id)
               for line in tail.splitlines())


def fresh_transcripts(root: Path) -> list:
    found = []
    for pattern in ("*/*.jsonl", "*/*/subagents/**/*.jsonl"):
        for path in root.glob(pattern):
            try:
                mtime = path.stat().st_mtime
            except OSError:
                continue
            if time.time() - mtime < FRESH_SECONDS:
                found.append((mtime, path))
    return [path for _, path in sorted(found, key=lambda f: f[0], reverse=True)]


def find_transcript(tool_use_id: str, wait: float = 8.0) -> Path:
    """The transcript holding this call. It is written asynchronously, so wait for it a little."""
    root = projects_dir()
    deadline = time.time() + wait
    while True:
        for path in fresh_transcripts(root):
            try:
                if has_call(path, tool_use_id):
                    return path
            except OSError:
                continue
        if time.time() >= deadline:
            raise ValueError("could not find this conversation's transcript, so nothing was sent. "
                             "Use codex_ask and describe the situation instead.")
        time.sleep(0.2)


# --------------------------------------------------------------------------- #
# rendering
# --------------------------------------------------------------------------- #


def result_text(content) -> str:
    if isinstance(content, str):
        return content
    parts = []
    for block in content if isinstance(content, list) else []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "text":
            parts.append(block.get("text") or "")
        else:
            parts.append(f"[{block.get('type', 'unknown')} omitted]")
    return "\n".join(parts)


def entries_of(record: dict) -> list:
    """(kind, heading, text) for each part worth showing. Thinking and the built-in advisor's
    answers are left out: this reviewer should reach its own view."""
    role = record["type"]
    out = []
    for block in blocks_of(record):
        kind = block.get("type")
        if kind == "text" and (block.get("text") or "").strip():
            if role == "assistant":
                out.append(("assistant", "ASSISTANT", block["text"]))
            elif record.get("isMeta"):
                out.append(("tool", "CONTEXT ADDED BY THE HARNESS", block["text"]))
            else:
                out.append(("user", "USER", block["text"]))
        elif kind == "tool_use":
            out.append(("tool", f"TOOL CALL {block.get('name')}",
                        json.dumps(block.get("input"), ensure_ascii=False)))
        elif kind == "tool_result":
            heading = "TOOL RESULT" + (" (error)" if block.get("is_error") else "")
            out.append(("tool", heading, result_text(block.get("content"))))
        elif kind in ("image", "document"):
            out.append(("tool", "ATTACHMENT", f"[{kind} omitted]"))
    return [(k, h, redact(t)) for k, h, t in out]


def load(path: Path, tool_use_id: str):
    """Entries since the last compaction, up to the call, and the call's working directory."""
    entries = []
    with path.open(errors="replace") as fh:
        for line in fh:
            record = parse(line)
            if record.get("type") not in ("user", "assistant"):
                continue
            if makes_call(record, tool_use_id):
                return entries, record.get("cwd")
            if record.get("isCompactSummary"):
                entries = []
            entries.extend(entries_of(record))
    raise ValueError("the transcript changed while it was being read; try again")


def fmt(entry) -> str:
    return f"### {entry[1]}\n{entry[2]}\n"


def fit(entries: list, budget: int = BUDGET) -> str:
    """Shrink to the budget: long tool output first, then the oldest middle entries."""
    if not entries:
        return ""
    recent_from = len(entries) - RECENT
    shown = entries
    if sum(len(fmt(e)) for e in shown) <= budget:
        return "\n".join(fmt(e) for e in shown)
    for limit in CLIP_STEPS:
        shown = [(k, h, clip_middle(t, CLIP_STEPS[0] if i >= recent_from else limit))
                 if k == "tool" else (k, h, t) for i, (k, h, t) in enumerate(entries)]
        if sum(len(fmt(e)) for e in shown) <= budget:
            return "\n".join(fmt(e) for e in shown)

    shown = [(k, h, clip_middle(t, min(FIRST_LIMIT, budget // 4) if i == 0
                                else min(CLIP_STEPS[0], budget // 8)))
             for i, (k, h, t) in enumerate(shown)]
    keep = {0}
    used = len(fmt(shown[0]))
    newest_first = range(len(shown) - 1, 0, -1)
    # the newest half of the budget goes to recent work, then user messages, then whatever fits
    for wanted, cap in ((lambda i: True, budget // 2),
                        (lambda i: shown[i][0] == "user", budget),
                        (lambda i: True, budget)):
        for i in newest_first:
            if i in keep or not wanted(i):
                continue
            size = len(fmt(shown[i]))
            if used + size > cap:
                break
            keep.add(i)
            used += size

    out, previous = [], -1
    for i in sorted(keep):
        if i - previous > 1:
            out.append(f"[... {i - previous - 1} earlier entries left out ...]\n")
        out.append(fmt(shown[i]))
        previous = i
    return "\n".join(out)


def conversation(tool_use_id: str, wait: float = 8.0):
    """(rendered conversation, cwd of the call)"""
    entries, cwd = load(find_transcript(tool_use_id, wait), tool_use_id)
    text = fit(entries)
    if not text:
        raise ValueError("the conversation is empty, so there is nothing to review")
    return text, cwd
