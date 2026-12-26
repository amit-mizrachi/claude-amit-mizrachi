#!/usr/bin/env bash
# product-research - bring the run back to the session the user is looking at.
#
#   follow-run.sh <WORKSPACE> started     # wait until the first question is really being worked on
#   follow-run.sh <WORKSPACE> finished    # wait until the report is written
#
# Run it as a BACKGROUND command: it costs nothing while it waits, and its exit wakes the session.
#
# Exit 0  the thing happened; the output says what to tell the user.
# Exit 1  it did not: nothing started in START_MINUTES (30), or nothing moved for QUIET_MINUTES (90).
#         The output is the evidence.
#
# WHY "really". A session id only proves a launch. Sessions have sat for hours on a trust dialog, a
# new-MCP-server dialog, a permission prompt or an undelivered prompt, all with a valid id. Only a
# reply from the model in the ticket's transcript proves work.

set -uo pipefail

WS="${1:?usage: follow-run.sh <WORKSPACE> started|finished}"
WHAT="${2:?usage: follow-run.sh <WORKSPACE> started|finished}"
STATE="$WS/state"
PROJECTS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
POLL="${POLL_SECONDS:-20}"
START_LIMIT=$(( ${START_MINUTES:-30} * 60 ))
QUIET_LIMIT=$(( ${QUIET_MINUTES:-90} * 60 ))

[ -d "$WS" ] || { echo "follow-run: no workspace at $WS"; exit 1; }

transcripts() {   # the transcript of every session given on stdin
  local sid
  while read -r sid; do
    [ -n "$sid" ] && [ "$sid" != unresolved ] && ls "$PROJECTS"/*/"$sid"*.jsonl 2>/dev/null
  done
}
ticket_ids() { cat "$STATE"/T*.session 2>/dev/null; }
all_ids() { cat "$STATE"/*.session "$WS"/CONDUCTOR.session 2>/dev/null; }

newest() {   # epoch seconds of the last thing the run wrote
  { ls -d "$WS"/*.md "$STATE"/* 2>/dev/null; all_ids | transcripts; } \
    | python3 -c 'import os,sys
t=[0]
for p in sys.stdin.read().splitlines():
    try: t.append(os.path.getmtime(p))
    except OSError: pass
print(int(max(t)))'
}

evidence() {
  echo "--- last events"; tail -5 "$STATE/EVENTS.log" 2>/dev/null
  echo "--- statuses"; for f in "$STATE"/*.status; do [ -f "$f" ] && echo "$(basename "$f" .status): $(head -1 "$f")"; done
  echo "--- launch logs"; for f in "$STATE"/*.launch.log; do [ -f "$f" ] && { echo "$(basename "$f")"; tail -3 "$f"; }; done
}

case "$WHAT" in
  started)
    begin=$(date +%s)
    while :; do
      while read -r t; do
        if grep -q '"type":"assistant"' "$t" 2>/dev/null; then
          echo "STARTED - the first question is being researched"
          exit 0
        fi
      done < <(ticket_ids | transcripts)
      if [ $(( $(date +%s) - begin )) -ge "$START_LIMIT" ]; then
        echo "NOT STARTED after $(( START_LIMIT / 60 )) minutes"
        evidence
        exit 1
      fi
      sleep "$POLL"
    done ;;
  finished)
    size=-1
    while :; do
      if [ -s "$WS/REPORT.md" ]; then
        now=$(wc -c < "$WS/REPORT.md" | tr -d ' ')
        if [ "$now" = "$size" ]; then   # the same size twice: the write is over
          echo "FINISHED - report: $WS/REPORT.md"
          if [ -s "$STATE/DELIVERABLES" ]; then cat "$STATE/DELIVERABLES"; else cat "$STATE/ARTIFACT.url" 2>/dev/null; fi
          exit 0
        fi
        size="$now"
      elif [ $(( $(date +%s) - $(newest) )) -ge "$QUIET_LIMIT" ]; then
        echo "QUIET - nothing in the run has moved for $(( QUIET_LIMIT / 60 )) minutes and there is no report"
        evidence
        exit 1
      fi
      sleep "$POLL"
    done ;;
  *) echo "follow-run: unknown argument $WHAT (started or finished)"; exit 1 ;;
esac
