#!/usr/bin/env bash
# night-sprint context nudge - the PostToolUse hook of every sprint session (SESSION_SETTINGS in
# agents.sh wires it). It measures the session's window after each tool call and tells the session
# ONCE at WARN_AT_USED and ONCE at RELAY_AT_USED, and again after a compaction empties the window.
# Silent otherwise, and it never fails a call.
#
# WHY: the prompts ask each session to measure itself, and two sessions of one night did not. On
# 2026-12-21 T05 went from 7% to 29% in four minutes with no check, and TEST passed 25% unseen; the
# harness auto-compacted both at about 295k tokens and neither handed off.
#
#   context-nudge.sh    reads the hook's JSON on stdin; the workspace is the folder it sits in
set -uo pipefail
WS="$(cd "$(dirname "$0")" && pwd)"
SID="$(python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
# A subagent has its own window; its calls say nothing about the parent.
if not d.get("agent_id"):
    print(d.get("session_id") or "")
' 2>/dev/null)"
case "$SID" in ''|*[!A-Za-z0-9-]*) exit 0 ;; esac
num() { tr -cd '0-9' < "$WS/$1" 2>/dev/null; }
WARN="$(num WARN_AT_USED)"; RELAY="$(num RELAY_AT_USED)"; WINDOW="$(num CONTEXT_WINDOW)"
[ -n "$WARN" ] && [ -n "$RELAY" ] && [ -n "$WINDOW" ] || exit 0
MARK="$WS/state/.nudge-$SID"
USED="$(bash "$WS/context-used.sh" "$SID" "$WINDOW" 2>/dev/null)"
case "$USED" in ''|*[!0-9]*) exit 0 ;; esac
# Below the first line with a mark on disk: the harness compacted this session. The window fills a
# second time, so speak a second time.
if [ "$USED" -lt "$WARN" ]; then rm -f "$MARK-warn" "$MARK-relay"; exit 0; fi
[ -f "$MARK-relay" ] && exit 0
if [ "$USED" -ge "$RELAY" ]; then
  : > "$MARK-relay"
  MSG="Context gauge: $USED% used, past the $RELAY% handoff line. Stop reading and apply the $RELAY% rule of your prompt (CONTEXT RELAY in $WS/PLAN.md) now, before auto-compaction drops your reasoning."
elif [ "$USED" -ge "$WARN" ] && [ ! -f "$MARK-warn" ]; then
  : > "$MARK-warn"
  MSG="Context gauge: $USED% used, past the $WARN% line. Start nothing new: finish and commit what you are on. The handoff line is $RELAY%."
else
  exit 0
fi
python3 -c 'import json, sys
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": sys.argv[1]}}))' "$MSG"
exit 0
