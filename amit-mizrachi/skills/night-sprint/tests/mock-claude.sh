#!/usr/bin/env bash
# A stand-in for the `claude` CLI, so the recovery paths can be tested without a live harness.
#
# Put its directory first on PATH and point MOCK_STATE at a scratch directory:
#   MOCK_STATE=/tmp/x PATH="$(dirname mock)/bin:$PATH"
#
# State it reads and writes under $MOCK_STATE:
#   agents.json   the array `claude agents --json` returns. Tests write this.
#   launches      one line per `--bg` invocation: `<name> <resumed-sid> <new-sid> <cwd>`.
#   last-prompt   the prompt the last `--bg` invocation was given (its final argument).
#   settings      one line per `--bg` invocation: `<name> <--settings JSON, or none>`, so a test
#                 can assert the model and compaction line a launch, resume or restart passed.
#   next-sid      the sessionId the NEXT --bg launch should register (default: a fresh uuid-ish)
#   register      if 1, a --bg launch appends its new session to agents.json. Default 1.
#   stops         one line per `stop`: `stop <id>`. Tests read this. `stop` also kills the row's
#                 pid, if it has one, as the real `claude stop` ends the session's process.
#   rms           one line per `rm`: `rm <id>`. `rm` also drops the matching row from agents.json,
#                 unless rm-sticks holds 1 (an rm that does not take).
#   agents-fail   if 1, `agents` exits 1 with no output (a CLI that cannot answer).
#   fork-note     if 1, a `--bg --resume` prints the harness's note that the resumed session is
#                 still running and a copy was started.
#   bg-fail       if 1, a `--bg` launch fails as the real one does in an untrusted folder.
#
# Like the real CLI it refuses every command from a deleted cwd (2026-10-04: the runner's cwd
# was deleted under it, and every call it made failed this way), and a `--bg` launch prints the
# real banner, `backgrounded . <short id> . <name>`.
#
# It supports only what the sprint's scripts actually call: `agents --json`, `stop`, `rm`, and
# `--bg --resume`. Anything else exits 0 quietly so a stray call cannot fail a test for the
# wrong reason.

set -uo pipefail

S="${MOCK_STATE:?mock-claude needs MOCK_STATE}"

if ! pwd -P >/dev/null 2>&1; then
  echo "error: The current working directory was deleted, so that command didn't work. Please cd into a different directory and try again." >&2
  exit 1
fi

mkdir -p "$S"
[ -f "$S/agents.json" ] || printf '[]' > "$S/agents.json"

case "${1:-}" in
  agents)
    [ "$(cat "$S/agents-fail" 2>/dev/null || echo 0)" = "1" ] && exit 1
    cat "$S/agents.json"
    exit 0
    ;;
  stop)
    printf '%s\n' "stop ${2:-}" >> "$S/stops"
    # Like the real one: the session's process goes away. Tests that give a row a live pid (a
    # stand-in process they spawned) see it stopped; a made-up pid is simply not there to kill.
    pid="$(python3 - "$S/agents.json" "${2:-}" <<'PY'
import json, sys
try:
    rows = json.load(open(sys.argv[1]))
except Exception:
    rows = []
for r in rows:
    if r.get("id") == sys.argv[2] and r.get("pid"):
        print(r["pid"])
        break
PY
)"
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    exit 0
    ;;
  rm)
    printf '%s\n' "rm ${2:-}" >> "$S/rms"
    [ "$(cat "$S/rm-sticks" 2>/dev/null || echo 0)" = "1" ] && exit 0
    python3 - "$S/agents.json" "${2:-}" <<'PY'
import json, sys
path, short = sys.argv[1], sys.argv[2]
try:
    rows = json.load(open(path))
except Exception:
    rows = []
json.dump([r for r in rows if r.get("id") != short], open(path, "w"))
PY
    exit 0
    ;;
esac

# A --bg launch. Pull out -n <name>, --resume <sid> and --settings <json>; ignore the rest.
name=""
resumed=""
settings=""
prev=""
for a in "$@"; do
  case "$prev" in
    -n|--name) name="$a" ;;
    --resume)  resumed="$a" ;;
    --settings) settings="$a" ;;
  esac
  prev="$a"
done

[ -n "$name" ] || exit 0

if [ "$(cat "$S/bg-fail" 2>/dev/null || echo 0)" = "1" ]; then
  echo "Workspace not trusted. Run \`claude\` in $PWD once and accept the trust prompt, then retry." >&2
  exit 1
fi

new_sid="$(cat "$S/next-sid" 2>/dev/null || echo)"
[ -n "$new_sid" ] || new_sid="mock-$(( $(wc -l < "$S/launches" 2>/dev/null || echo 0) + 1 ))-$name"
rm -f "$S/next-sid"

printf '%s %s %s %s\n' "$name" "${resumed:-none}" "$new_sid" "$PWD" >> "$S/launches"
printf '%s\n' "${@: -1}" > "$S/last-prompt"
printf '%s %s\n' "$name" "${settings:-none}" >> "$S/settings"

if [ "$(cat "$S/register" 2>/dev/null || echo 1)" = "1" ]; then
  python3 - "$S/agents.json" "$name" "$new_sid" <<'PY'
import json, sys
path, name, sid = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    rows = json.load(open(path))
except Exception:
    rows = []
rows.append({"sessionId": sid, "id": sid[:8], "name": name,
             "state": "working", "status": "idle", "pid": None,
             "startedAt": 1000 + len(rows)})
json.dump(rows, open(path, "w"))
PY
fi
if [ -n "$resumed" ] && [ "$(cat "$S/fork-note" 2>/dev/null || echo 0)" = "1" ]; then
  echo "note: session ${resumed:0:8} is already running in the background, so this started a copy as ${new_sid:0:8}."
fi
printf 'backgrounded \302\267 %s \302\267 %s\n' "${new_sid:0:8}" "$name"
exit 0
