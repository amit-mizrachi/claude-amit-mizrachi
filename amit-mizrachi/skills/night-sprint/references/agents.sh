#!/usr/bin/env bash
# night-sprint shared helper - ask the harness about background sessions, reliably.
#
# Sourced, not run:  . "$WS/agents.sh"
# Provides:          agents_json [WORKTREE]   -> a JSON array on stdout, never empty output
#                    turn_ended SID|FILE      -> 0 if its last turn closed (it waits for a message)
#                    ended_on_api_error SID|FILE -> 0 if its last message is an API error
#                    session_pid SID          -> the pid of a LIVE session, or nothing
#                    nothing_armed SID        -> 0 if it is alive and no tool can wake it
#                    stop_session SID         -> stop it, and return 0 only once it is gone
#                    remove_session SID       -> stop it and take it off the agent list
#                    SESSION_SETTINGS         -> the --settings every sprint session starts with
# Run, not sourced:  bash <WS>/agents.sh settings [WS] -> prints SESSION_SETTINGS, for a launch no
#                    script makes (a conductor relaying through /next-prompt, a research kickoff).
#                    The workspace is the argument if given, else the folder this file sits in -
#                    never an inherited $WS, which can name another sprint's workspace. Exits 1,
#                    printing nothing, unless that workspace holds MODEL and AUTOCOMPACT_PCT.
#
# WHY THIS EXISTS. Three scripts need the same list, and they used to each call
# `claude agents --json --all --cwd "$WT"` their own way. That filter has been observed to
# return `[]` for a worktree whose sessions are demonstrably running under exactly that cwd.
# Every caller then drew the same wrong conclusion: no rows for this tag, so the session is
# gone. The watcher reported healthy sessions as DIED, and the reviver could not resolve the
# id of a session it had just started. One sprint patched it locally and the fix never
# reached the skill, which is the other half of the bug.
#
# So: ask with the filter, and if that comes back empty ask again without it. An unfiltered
# list is never wrong, only broader - and every caller here already matches on the session
# name or id, which is what actually narrows the answer. The filter is an optimisation; it
# is not allowed to be the source of truth.

# Every session a sprint starts or revives is a worker, not a session its user drives, so it
# keeps out of Remote Control even when the user turned on `remoteControlAtStartup` for their
# own sessions. Otherwise each ticket, review and revive lands on the user's phone list.
#
# The model and the compaction line are pinned here too, from <WS>/MODEL and <WS>/AUTOCOMPACT_PCT
# (session-facts.py resolves both, and validates them, so either is safe to put in JSON as is): a
# session started without a model takes the user's default, and the context gauge is only right
# when every session runs the window CONTEXT_WINDOW names. A workspace bootstrapped before these
# files existed keeps the old settings. Each read is an `if`, so sourcing a legacy workspace
# succeeds under `set -e` too.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then WS="${2:-$(cd "$(dirname "$0")" && pwd)}"; fi
SESSION_SETTINGS='{"remoteControlAtStartup":false'
_ns_model=""
_ns_compact=""
if [ -n "${WS:-}" ] && [ -f "$WS/MODEL" ]; then _ns_model="$(tr -d '[:space:]' < "$WS/MODEL")"; fi
if [ -n "${WS:-}" ] && [ -f "$WS/AUTOCOMPACT_PCT" ]; then _ns_compact="$(tr -d '[:space:]' < "$WS/AUTOCOMPACT_PCT")"; fi
if [ -n "$_ns_model" ]; then SESSION_SETTINGS="$SESSION_SETTINGS"',"model":"'"$_ns_model"'"'; fi
if [ -n "$_ns_compact" ]; then
  SESSION_SETTINGS="$SESSION_SETTINGS"',"env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"'"$_ns_compact"'"}'
fi
SESSION_SETTINGS="$SESSION_SETTINGS}"
unset _ns_model _ns_compact

# decline_undecided_mcp <dir>: add to SESSION_SETTINGS a "no" for every server in <dir>/.mcp.json
# the user has not decided on. Claude Code asks about such a server at startup, before it reads the
# prompt, and nobody is there to answer: on 2026-12-28 T02 and REVIEW-C1 of attach-triggered-row
# stopped on that question, and each resume met it again. It only ever declines, for the sprint's
# sessions alone: approving a server is the user's decision. An approval in the main checkout's
# settings.local.json counts for its worktrees; its enableAllProjectMcpServers does not (it was
# set that night, and the question came anyway). Any error leaves SESSION_SETTINGS as it was.
decline_undecided_mcp() {
  local dir="${1:-}" main="" out
  [ -n "$dir" ] && [ -f "$dir/.mcp.json" ] || return 0
  main="$(cd "$dir" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null || echo .)/.." 2>/dev/null && pwd -P)" || main=""
  out="$(python3 -I - "$SESSION_SETTINGS" "$dir" "$main" 2>/dev/null <<'PY'
import json, os, sys
settings, tree, main = json.loads(sys.argv[1]), sys.argv[2], sys.argv[3]
def read(path):
    try:
        with open(path) as f: data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}
config = os.environ.get("CLAUDE_CONFIG_DIR")
home = os.path.expanduser("~")
own = [read(os.path.join(config or os.path.join(home, ".claude"), "settings.json")),
       read(os.path.join(tree, ".claude/settings.json")),
       read(os.path.join(tree, ".claude/settings.local.json"))]
projects = read(os.path.join(config or home, ".claude.json")).get("projects") or {}
own += [projects.get(p) or {} for p in {tree, os.path.realpath(tree)}]
if any(s.get("enableAllProjectMcpServers") is True for s in own):
    sys.exit(0)
shared = [projects.get(main) or {}, read(os.path.join(main, ".claude/settings.local.json"))] if main else []
decided = {n for s in own + shared
           for k in ("enabledMcpjsonServers", "disabledMcpjsonServers") for n in s.get(k) or []}
servers = read(os.path.join(tree, ".mcp.json")).get("mcpServers") or {}
undecided = sorted(n for n in servers if n not in decided)
if undecided:
    settings["disabledMcpjsonServers"] = undecided
    print(json.dumps(settings, separators=(",", ":")))
PY
)" || return 0
  [ -z "$out" ] || SESSION_SETTINGS="$out"
  return 0
}

# shellcheck shell=bash

agents_json() {
  # PATCHED (machina-feedback sprint, 2026-09-23): the WORKTREE argument is accepted and IGNORED.
  # `claude agents --cwd <wt>` has returned `[]` on this harness, and has also returned ONE
  # UNRELATED row - a non-empty answer the old fallback trusted, which made the runner call the
  # sprint's own live sessions dead. Every caller already matches rows by name or session id, so
  # the unfiltered list is both sufficient and correct.
  #
  # A FAILED READ IS NOT AN EMPTY LIST. On 2026-10-04 the runner's cwd was deleted under it (a
  # peer session ran `rm -rf` + `cp -R` on the spec folder the runner was started from). From then
  # on every `claude` call it made exited 1 with "The current working directory was deleted", this
  # function turned that into `[]`, and every caller read `[]` as "no such session": a working
  # session was called DIED, its stop was a no-op, the resume forked a copy, the new ids never
  # resolved and the restart put a third session on the tag. So: run the CLI from `/`, which always
  # exists, and on any failure still print `[]` (callers parse it) but RETURN 1, so a caller that
  # must not guess - liveness, stop, close - can tell "unknown" from "gone".
  local out="" rc=0
  out="$(cd / && claude agents --json --all 2>/dev/null)" || rc=$?
  out="$(printf '%s' "$out" | tr -d '\000')"
  if [ "$rc" -ne 0 ] || ! printf '%s' "$out" | python3 -c 'import json,sys
sys.exit(0 if isinstance(json.load(sys.stdin), list) else 1)' 2>/dev/null; then
    echo "agents_json: 'claude agents' failed (rc=$rc) - the agent list is UNKNOWN, not empty" >&2
    printf '[]'
    return 1
  fi
  printf '%s' "$out"
}

# The 8-char short id a `claude --bg` banner names ("backgrounded . <short> . <name>"), mapped to
# the full session id through its transcript when that already exists. The banner is the one
# record of a launch that does not depend on `claude agents` answering. Prints nothing if absent.
sid_from_launch_log() {
  local short f
  short="$(python3 -c 'import re,sys
s=re.sub(r"\x1b\[[0-9;]*m","",open(sys.argv[1],errors="replace").read())
m=re.findall(r"backgrounded\s+\S+\s+([0-9a-f]{8})\b",s)
print(m[-1] if m else "")' "$1" 2>/dev/null)"
  [ -n "$short" ] || return 1
  f="$(ls -t "$HOME"/.claude/projects/*/"$short"*.jsonl 2>/dev/null | head -1)"
  if [ -n "$f" ]; then basename "$f" .jsonl; else printf '%s' "$short"; fi
}

# ---------------------------------------------------------------- when did it last write?
#
# transcript_last_write SID -> epoch of the newest write to the session's own transcript OR to
# any of its subagents' (`<sid>/subagents/agent-*.jsonl`). Prints nothing if neither exists.
#
# A session waiting on one long subagent writes nothing to its own transcript until that agent
# returns. A review finder hands the whole review to ONE deep-review agent, which takes 10 to 35
# minutes on a big diff. Counted on the session's file alone, that is a 25-minute stall to the
# watcher and a dead transcript to the reviver, and the runner would stop a review that is working.
transcript_last_write() {
  local f
  f="$(ls -t "$HOME"/.claude/projects/*/"$1".jsonl \
             "$HOME"/.claude/projects/*/"$1"/subagents/*.jsonl 2>/dev/null | head -1)"
  [ -n "$f" ] || return 0
  stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null
}

# ---------------------------------------------------------------- did it end its own turn?
#
# turn_ended SID|TRANSCRIPT -> 0 when the session's last turn CLOSED: the transcript's last
# conversation record is the harness's `turn_duration` marker, written when a turn finishes and
# the session goes back to waiting for its next message.
#
# This is the one signal that tells a conductor that is WAITING from one that is stuck or dead,
# and the harness's own labels cannot. Seen on 2026-10-02: a review-mode conductor that posted
# the plan link and ended its turn to wait for the user's picks showed as `state:blocked` - the
# same label as a permission prompt and as a session that ended on an API error. A conductor
# waiting on its Monitor showed as `status:busy` - the same label as a model call that hung. The
# runner read both as stuck, stopped the conductor the user was about to answer, and restarted it.
#
# A real permission prompt, a hung call and a process killed mid-step all stop MID-turn: the last
# record is a tool call or a message, never the marker. An API error also ends the turn, so the
# callers pair this with classify-error.sh: no error AND a closed turn is a session that waits.
turn_ended() {
  local f="$1"
  [ -f "$f" ] || f="$(ls -t "$HOME"/.claude/projects/*/"$1".jsonl 2>/dev/null | head -1)"
  [ -n "$f" ] || return 1
  tail -n 200 "$f" 2>/dev/null | python3 -c 'import json,sys
last=None
for line in sys.stdin:
    try: r=json.loads(line)
    except Exception: continue
    if r.get("isSidechain"): continue
    t=r.get("type")
    if t in ("user","assistant"): last="turn"
    elif t=="system" and r.get("subtype")=="turn_duration": last="ended"
sys.exit(0 if last=="ended" else 1)'
}

# ---------------------------------------------------------------- did it stop on an API error?
#
# ended_on_api_error SID|TRANSCRIPT -> 0 when the last user or assistant record of the main thread is
# the harness's own API error message. Any later record, a tool-only one too, means the session went
# on by itself, so it is 1. classify-error.sh answers another question: it wants TEXT after the error
# before it says recovered, so it still names the error while a session recovers through tool calls.
ended_on_api_error() {
  local f="$1"
  [ -f "$f" ] || f="$(ls -t "$HOME"/.claude/projects/*/"$1".jsonl 2>/dev/null | head -1)"
  [ -n "$f" ] || return 1
  tail -n 200 "$f" 2>/dev/null | python3 -c 'import json,sys
err=False
for line in sys.stdin:
    try: r=json.loads(line)
    except Exception: continue
    if r.get("isSidechain"): continue
    if r.get("type") in ("user","assistant"): err=bool(r.get("isApiErrorMessage"))
sys.exit(0 if err else 1)'
}

# ---------------------------------------------------------------- stopping a session, for real
#
# `claude stop` takes the SHORT session id - the `id` field of `claude agents --json`, the eight
# characters the launch banner echoes back. Handed the FULL session UUID that
# state/<TAG>.session holds, it matches nothing, prints "No job matching ..." and exits 1
# WITHOUT stopping anything.
#
# That is how a sprint ends up with two agents in one worktree. The stop silently did nothing -
# its output was discarded and its exit status never read - the `claude --bg --resume` below
# forked a SECOND live session off the same conversation, and the original process carried on
# working. Unwatched, too: state/<TAG>.session had already been repointed at the fork, so the
# watcher followed the new session while the real work went on in the one nobody was reading.
# Both then committed to the same branch.
#
# So: stop by short id, and treat "still alive" as a hard failure. Nothing may be resumed or
# launched for a tag whose previous session is still running.

# The pid the harness holds for a LIVE session. A finished one carries no pid and `state:done`.
session_pid() {
  local rows
  rows="$(agents_json)" || return 2   # unknown - the caller must not read "no pid" as "dead"
  printf '%s' "$rows" | python3 -c 'import json,sys
sid=sys.argv[1]
try: rows=json.load(sys.stdin)
except Exception: sys.exit(0)
for r in rows:
    if r.get("sessionId")==sid or r.get("id")==sid[:8]:
        if r.get("pid") and r.get("state")!="done": print(r["pid"])
        break' "$1"
}

# ---------------------------------------------------------------- will anything wake it?
#
# nothing_armed SID -> 0 only when the session's process is alive AND runs no tool command: no
# Monitor, no background Bash. Anything else - a tool running, no pid, a `ps` that fails - is 1.
#
# A conductor that closed its turn waits for SOMETHING to send it its next message. It is a
# Monitor event or expiry, a background command finishing, or a person. turn_ended says it waits;
# this says whether anything is there to end the wait. A closed turn with nothing armed waits
# forever, and the phase runner must revive it.
#
# How it is read: the harness runs every tool command - Monitor scripts and background Bash alike -
# as a direct child of the session's process, through its shell snapshot
# (`/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-...`). Checked on 2026-10-02 against a
# live background session, with a Monitor and a background Bash armed. The session's other children
# (MCP servers, the status line, caffeinate) never carry `shell-snapshots`, so they do not count.
nothing_armed() {
  local pid
  pid="$(session_pid "$1")"
  [ -n "$pid" ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  command -v pgrep >/dev/null 2>&1 || return 1
  # pgrep exits 1 for "no match" and 2 or more for an error. Only a clean "no match" counts.
  pgrep -P "$pid" -f 'shell-snapshots' >/dev/null 2>&1
  [ $? -eq 1 ]
}

# tool_armed SID -> 0 only when the session's process is alive AND runs a tool command (a Monitor
# or a background Bash). Not the negation of nothing_armed: a missing pid is "not armed" here, so a
# dead session is never mistaken for one that waits.
tool_armed() {
  local pid
  pid="$(session_pid "$1")"
  [ -n "$pid" ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  command -v pgrep >/dev/null 2>&1 || return 1
  pgrep -P "$pid" -f 'shell-snapshots' >/dev/null 2>&1
}

# stop_session SID -> 0 once the process is gone (or there was none), 1 if it will not stop.
# Stop a session and do not report success until its process is actually gone. Escalates only if
# the clean stop does not take: a duplicate live session costs the sprint far more than a hard
# kill does, and the conversation is on disk either way, so it stays resumable.
stop_session() {
  local sid="$1" short pid rc i
  case "$sid" in ""|unresolved) return 0 ;; esac
  short="${sid%%-*}"

  if ! pid="$(session_pid "$sid")"; then
    echo "stop_session: cannot read the agent list - refusing to call $short stopped" >&2
    return 1
  fi
  ( cd / && claude stop "$short" ) >/dev/null 2>&1
  rc=$?

  # No live pid means there is nothing to wait for - the usual case when reviving a session that
  # already died. `claude stop` reporting "No job matching" there is correct, not a failure.
  [ -n "$pid" ] || return 0

  for i in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 1
  done

  # Only ever signal a process that is still the claude session we looked up. A pid the OS has
  # recycled onto something else must not be killed because a sprint wanted its slot back.
  case "$(ps -o command= -p "$pid" 2>/dev/null)" in
    *claude*) : ;;
    *) return 0 ;;
  esac

  echo "stop_session: $short (pid $pid) ignored 'claude stop' (rc=$rc) - sending SIGTERM" >&2
  kill -TERM "$pid" 2>/dev/null
  for i in $(seq 1 10); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 1
  done

  echo "stop_session: $short (pid $pid) survived SIGTERM - sending SIGKILL" >&2
  kill -KILL "$pid" 2>/dev/null
  for i in $(seq 1 5); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 1
  done

  echo "stop_session: $short (pid $pid) will not stop" >&2
  return 1
}

# ---------------------------------------------------------------- removing a finished session
#
# A stopped session stays on the agent list as `state:done` until something removes it, so
# stopping alone still leaves one row per tag in the morning. `claude rm` takes it off the list.
#
# `rm` does NOT delete the sprint's worktree. It deletes only a worktree the session created
# itself (`claude --worktree`). A sprint session is launched with `cd "$WT" && claude --bg`, so it
# runs in a worktree it does not own. Checked on 2.1.280: after `claude rm` on a `done idle`
# session in `.claude/worktrees/<slug>`, the worktree, its branch, an unpushed commit and an
# untracked file were all still there. The transcript stays on disk too, so
# `claude --bg --resume <sessionId>` still continues the conversation; only `claude attach <id>`
# stops working, because there is no listed job left to attach to.

# session_listed SID -> 0 if the agent list still has a row for it. An unreadable list counts as
# listed, so a bad read makes a removal retry instead of passing.
session_listed() {
  local rows
  rows="$(agents_json)" || return 0   # the header says it: an unreadable list counts as listed
  printf '%s' "$rows" | python3 -c 'import json,sys
sid=sys.argv[1]
try: rows=json.load(sys.stdin)
except Exception: sys.exit(0)
sys.exit(0 if any(r.get("sessionId")==sid or r.get("id")==sid[:8] for r in rows) else 1)' "$1"
}

# remove_session SID -> 0 once it is off the list (or was never on it), 1 if it is still there.
# Stops it first through stop_session, so a live process gets the same wait and escalation.
remove_session() {
  local sid="$1" short i
  case "$sid" in ""|unresolved) return 0 ;; esac
  short="${sid%%-*}"

  session_listed "$sid" || return 0
  stop_session "$sid" || return 1

  for i in 1 2 3; do
    ( cd / && claude rm "$short" ) >/dev/null 2>&1
    session_listed "$sid" || return 0
    sleep 1
  done

  echo "remove_session: $short is still listed after 'claude rm'" >&2
  return 1
}

# Run rather than sourced: print the settings, so a launch outside the scripts (a conductor's
# /next-prompt relay, a research kickoff) starts on exactly what launch.sh would pass.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    settings)
      # Every caller of this command launches a session by hand and has no other source for the
      # pin, so both values must be there: a mistyped path, or a workspace the resolver never ran
      # on, would otherwise print Remote Control off and nothing else, and the launch would run
      # on the user's default model. (A legacy workspace runs its own older copy of this file.)
      [ -d "$WS" ] || { echo "agents.sh settings: no workspace at $WS" >&2; exit 1; }
      # Checked on the value the JSON is built from (whitespace stripped), not the file size: a
      # file holding only a newline would otherwise pass and drop the pin from the JSON.
      for f in MODEL AUTOCOMPACT_PCT; do
        v=""
        if [ -f "$WS/$f" ]; then v="$(tr -d '[:space:]' < "$WS/$f")" || v=""; fi
        [ -n "$v" ] || { echo "agents.sh settings: no value in $WS/$f - run session-facts.py --derive or bootstrap.sh first" >&2; exit 1; }
      done
      [ ! -f "$WS/WORKTREE" ] || decline_undecided_mcp "$(cat "$WS/WORKTREE")"
      printf '%s\n' "$SESSION_SETTINGS" ;;
    *) echo "usage: bash agents.sh settings [WS]   (or source it: . \"\$WS/agents.sh\")" >&2; exit 1 ;;
  esac
fi
