#!/usr/bin/env bash
# night-sprint phase chain - one runner over a whole multi-conductor run.
#
#   phase-chain.sh init   <PWS> <SKILL_REFERENCES_DIR> <SLUG> [KEY=VALUE ...]
#                                            KEY is MODEL, AUTOCOMPACT_PCT, CONTEXT_WINDOW,
#                                            WARN_AT_USED, RELAY_AT_USED or CEILING_USED; each
#                                            left out takes the sprint default (session-facts.py).
#                                            A bare number is the legacy CONTEXT_WINDOW argument.
#                                            Quote each one: "MODEL=opus[1m]" unquoted is a glob,
#                                            and zsh fails it with `no matches found`
#   phase-chain.sh add    <PWS> <PHASE> <CWD> [NEXT_PHASE]
#   phase-chain.sh start  <PWS> <PHASE>      launch the first phase, then start the runner
#   phase-chain.sh runner <PWS>              start the detached runner unless one is running
#   phase-chain.sh waiting <PWS> <PHASE> on|off
#                                            mark (on) or clear (off) state/<PHASE>.waiting-on-user,
#                                            so a conductor never types `touch` or `rm` itself - an
#                                            org policy can make `rm` prompt even in auto mode
#
# A night-marathon run is several conductors in a row: the research conductor, then one build
# conductor per PR. Inside each sprint, watch.sh revives a ticket session that dies. Nothing
# used to watch the conductors themselves, or the hop between them: a conductor launched its
# successor with a bare `claude --bg`, saw it `busy` six seconds later, and ended. On 2026-10-02
# that successor died 2.5 minutes in on "API Error: Connection lost mid-response" - a transient
# error a resume fixes - and the run sat dead for six hours until a person noticed.
#
# So a phase chain is an ordinary night-sprint workspace whose tags are PHASES:
#   state/<PHASE>.cwd      where the phase conductor runs (its repo, or the run workspace)
#   state/<PHASE>.next     the phase after it
#   state/<PHASE>.session  its live session id - written by launch.sh, by revive.sh after a
#                          resume, and by the conductor itself on start and after every relay
#   state/<PHASE>.status   DONE | BLOCKED: <reason>, written by the conductor as its LAST action
#   prompt-<PHASE>.txt     its rendered prompt, which must exist before its predecessor is DONE
#   PHASE_CHAIN            the marker that puts watch.sh and revive.sh into phase mode
#
# and ONE runner, watch.sh, runs over it for the whole run, detached from every session, so no
# conductor's death can take it down. It launches the next phase through advance.sh when a
# conductor writes DONE, and revives a dead conductor through revive.sh - classify, resume on
# the same conversation in the same cwd, then restart, then abandon - repointing the session file
# each time. A conductor that ended its own turn with no error is waiting, not dead, and is left
# alone. Every launch, death and revive lands in state/EVENTS.log; the reports read it from there.

set -uo pipefail

CMD="${1:?usage: phase-chain.sh init|add|start|runner <PWS> ...}"
PWS="${2:?usage: phase-chain.sh $CMD <PWS> ...}"

# A conductor is quiet for long stretches (a Monitor wait, a review-mode gate), and its quiet
# costs nothing to check because the classifier, not the clock, decides whether it is dead. So
# the phase runner looks sooner than a sprint runner: a dead conductor is found in minutes.
POLL=60
STALL=5

ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# The detach itself lives in runner.sh, shared with every sprint's own runner.
start_runner() {
  bash "$PWS/runner.sh" start "$PWS" "$POLL" "$STALL"
}

case "$CMD" in
  init)
    USAGE="usage: phase-chain.sh init <PWS> <SKILL_REFERENCES_DIR> <SLUG> [KEY=VALUE ...]"
    REF="${3:?$USAGE}"
    SLUG="${4:?$USAGE}"
    shift 4
    mkdir -p "$PWS/state"
    # The conductors run on the model and compaction line a sprint session runs on, from the same
    # resolver bootstrap.sh uses: agents.sh puts MODEL and AUTOCOMPACT_PCT in every launch's
    # --settings, and the runner measures every conductor against CONTEXT_WINDOW. Without them a
    # conductor started on the user's default model, and watch.sh assumed 200k - a 1M conductor
    # read as 90% used a minute after launch, one false OVERDUE per conductor in every report.
    # facts.env here is the phase chain's own, rewritten on every init.
    : > "$PWS/facts.env"
    for kv in "$@"; do
      case "$kv" in
        MODEL=*|AUTOCOMPACT_PCT=*|CONTEXT_WINDOW=*|WARN_AT_USED=*|RELAY_AT_USED=*|CEILING_USED=*)
          printf '%s\n' "$kv" >> "$PWS/facts.env" ;;
        *[!0-9]*|"") echo "phase-chain: FAILED - init takes KEY=VALUE, got '$kv'" >&2; exit 1 ;;
        *) printf 'CONTEXT_WINDOW=%s\n' "$kv" >> "$PWS/facts.env" ;;
      esac
    done
    python3 "$REF/session-facts.py" "$PWS/facts.env" --derive "$PWS" >/dev/null \
      || { echo "phase-chain: FAILED - the model and context facts above were refused" >&2; exit 1; }
    missing=""
    for f in agents.sh repos.sh launch.sh advance.sh watch.sh revive.sh close.sh retire.sh classify-error.sh context-used.sh phase-chain.sh runner.sh trust.sh; do
      if [ -f "$REF/$f" ]; then cp "$REF/$f" "$PWS/$f"; else missing="$missing $f"; fi
    done
    [ -z "$missing" ] || { echo "phase-chain: FAILED - missing from $REF:$missing" >&2; exit 1; }
    chmod +x "$PWS"/*.sh
    printf '%s\n' "$SLUG" > "$PWS/SLUG"
    [ -f "$PWS/PERMISSION_MODE" ] || printf 'auto\n' > "$PWS/PERMISSION_MODE"
    : > "$PWS/PHASE_CHAIN"
    printf '%s phase chain ready\n' "$(ts)" >> "$PWS/state/EVENTS.log"
    echo "phase-chain: $PWS ready"
    ;;
  add)
    PHASE="${3:?usage: phase-chain.sh add <PWS> <PHASE> <CWD> [NEXT_PHASE]}"
    DIR="${4:?usage: phase-chain.sh add <PWS> <PHASE> <CWD> [NEXT_PHASE]}"
    NEXT="${5:-}"
    [ -f "$PWS/PHASE_CHAIN" ] || { echo "phase-chain: $PWS is not initialised - run init first" >&2; exit 1; }
    [ -d "$DIR" ] || { echo "phase-chain: $PHASE cwd $DIR does not exist" >&2; exit 1; }
    printf '%s\n' "$DIR" > "$PWS/state/$PHASE.cwd"
    if [ -n "$NEXT" ]; then printf '%s\n' "$NEXT" > "$PWS/state/$PHASE.next"; else rm -f "$PWS/state/$PHASE.next"; fi
    echo "phase-chain: $PHASE runs in $DIR${NEXT:+, then $NEXT}"
    ;;
  start)
    PHASE="${3:?usage: phase-chain.sh start <PWS> <PHASE>}"
    bash "$PWS/launch.sh" "$PWS" "$PHASE" || exit $?
    start_runner
    ;;
  runner)
    start_runner
    ;;
  waiting)
    PHASE="${3:?usage: phase-chain.sh waiting <PWS> <PHASE> on|off}"
    MARK="$PWS/state/$PHASE.waiting-on-user"
    case "${4:-}" in
      on)  : > "$MARK" ;;
      off) rm -f "$MARK" ;;
      *)   echo "usage: phase-chain.sh waiting <PWS> <PHASE> on|off" >&2; exit 1 ;;
    esac
    ;;
  *)
    echo "phase-chain: unknown command '$CMD' (init | add | start | runner | waiting)" >&2
    exit 1
    ;;
esac
