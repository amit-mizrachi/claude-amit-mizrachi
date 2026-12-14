#!/usr/bin/env bash
# night-sprint context gauge - how much of a session's context window it has already USED.
#
#   context-used.sh <SESSION_ID> [CONTEXT_WINDOW]
#   context-used.sh --self      [CONTEXT_WINDOW]
#
# Prints one whole number: the percent of the window already used (0-100). 0 is a fresh
# session, 100 is a full one. Prints nothing and exits 1 when it cannot tell - no transcript
# yet, or nothing in it to measure.
#
# THE NUMBER COUNTS UP, AND THAT IS DELIBERATE. This replaced `context-left.sh`, which counted
# the same thing DOWN (percent still free). Every threshold in the sprint reads "used", the way
# `/context` shows it, so the thresholds are small numbers that get bigger as a session fills:
# nudge at 20, hand off at 30. Under the old gauge those same points were 80 and 70, which is
# an easy thing to get backwards and an expensive thing to get backwards - a sprint configured
# with the wrong polarity either relays every session at birth or never relays one at all. The
# rename is the guard: a stale caller asking for `context-left.sh` fails loudly instead of
# silently inverting.
#
# WHY THIS EXISTS. A night sprint is long and a context window is not. A session that runs out
# mid-ticket does not fail loudly; it silently loses everything it worked out and has to be
# rebuilt from the codebase. Measuring the window turns that into a scheduled handoff: the
# sprint relays the ticket into a fresh session while the old one still has most of its window
# left to explain itself. `watch.sh` calls this for every open tag; the conductor calls it on
# itself.
#
# HOW IT MEASURES. Every assistant turn in the transcript records its own `usage`. The size of
# the conversation right now is the last turn's input + cache_creation + cache_read + output -
# cache reads are the bulk of the window, so leaving them out reads as almost-empty when the
# session is nearly full. Sidechain rows are subagents running in their OWN windows; counting
# them reports the parent as full while it is not, so they are skipped.
#
# 0 IS A FRESH SESSION, so the session's first turn is the baseline. A session is born holding
# the system prompt, tool schemas, skill list and its own prompt: about 80K tokens on the
# shapes-platform machine, 40% of a 200K window before it does anything. Counted raw, that put
# every session of threaded-alerts-relay past RELAY_AT_USED (30) at birth: T05 relayed three
# times in twelve minutes, each successor re-reading PLAN.md, and the runner flagged every tag
# OVERDUE within two minutes of launch. The gauge reports the share of the window LEFT AT
# BIRTH that the session has since spent: (now - first) / (window - first).
#
#   CONTEXT_WINDOW defaults to 200000. A 1M-context model needs it passed - the transcript
#   records the model as `claude-opus-5` whether or not it is the 1M variant, so the window
#   cannot be inferred from the file. The sprint pins it in <WS>/CONTEXT_WINDOW at kickoff.

set -uo pipefail

SID="${1:?usage: context-used.sh <SESSION_ID|--self> [CONTEXT_WINDOW]}"
WINDOW="${2:-200000}"

[ "$SID" = "--self" ] && SID="${CLAUDE_CODE_SESSION_ID:-}"
[ -n "$SID" ] || { echo "context-used: no session id (CLAUDE_CODE_SESSION_ID unset?)" >&2; exit 1; }

f="$(ls -t "$HOME"/.claude/projects/*/"$SID".jsonl 2>/dev/null | head -1)"
[ -n "$f" ] || exit 1

# The head holds the baseline turn and the tail the current one; a whole night's transcript is
# large, so neither reads the middle. A partial first line from `tail` fails to parse and is
# skipped. On a short transcript the two overlap, which changes nothing: the first main-thread
# turn seen is the baseline and the last is the current size.
{ head -n 300 "$f"; tail -n 1500 "$f"; } 2>/dev/null | python3 -c '
import json, sys

try:
    win = float(sys.argv[1])
except (IndexError, ValueError):
    win = 0.0
if win <= 0:
    win = 200000.0   # a missing or malformed CONTEXT_WINDOW must not silently disable the relay

used = None
base = None
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        row = json.loads(line)
    except Exception:
        continue
    if row.get("type") != "assistant" or row.get("isSidechain"):
        continue
    msg = row.get("message")
    usage = msg.get("usage") if isinstance(msg, dict) else None
    if not isinstance(usage, dict):
        continue
    used = ((usage.get("input_tokens") or 0)
            + (usage.get("cache_creation_input_tokens") or 0)
            + (usage.get("cache_read_input_tokens") or 0)
            + (usage.get("output_tokens") or 0))
    if base is None:
        base = used

if used is None:
    sys.exit(1)
# A window no larger than the baseline (a wrong CONTEXT_WINDOW) falls back to the raw share,
# so the relay still fires instead of dividing by zero or going negative.
room = win - (base or 0)
pct = 100.0 * (used - base) / room if room > 0 else 100.0 * used / win
print(max(0, min(100, int(round(pct)))))
' "$WINDOW"
