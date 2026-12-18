#!/usr/bin/env bash
# night-sprint runner - owns the routine, escalates only what needs a judgement.
#
#   watch.sh <WORKSPACE> [POLL_SECONDS] [STALL_MINUTES] [--observe] [--once]
#
# It runs DETACHED, started by `runner.sh start` (or phase-chain.sh), never as a Monitor's child:
# the harness kills a Monitor's command at its 30-minute cap, and a runner that dies with its
# conductor cannot revive anything. What it prints goes to state/runner.log, and the conductor's
# Monitor runs `runner.sh follow`, which turns each new line into one event.
#
# Every line it prints becomes a Monitor event in the conductor's context, so what it prints
# is a budget. It used to print everything it saw: 28 routine heartbeats and 21 successful
# handoffs in one night, each of which the conductor read, logged and answered with the same
# scripted `launch.sh` call it could not have answered any other way. That is a model doing a
# script's job with a model's context.
#
# So this script now DOES the routine and reports the exceptions:
#
#   it does     advance the chain on a terminal status (via advance.sh)
#               remove a finished session from the agent list once the chain has moved past it (via close.sh)
#               revive a dead or stalled session (via revive.sh, whose ladder bounds it)
#               pause the sprint on a quota failure, wait out the limit, resume afterwards
#   it reports  a real blocker, two agents on one tag, an auth failure, a budget that never
#               came back, the first PR that needs opening, the end of the blocking chain while
#               async tags still run (CHAIN-DONE), and the end of the sprint
#
# EVERYTHING it does lands in state/EVENTS.log, timestamped. That file is the ledger the
# morning report is built from, and it costs the conductor nothing until it reads it once at
# the end. Silence from this script means the sprint is running, not that it has died: a
# heartbeat follows any full hour with nothing to say.
#
# `--observe` turns the acting off and prints every verdict instead, which is the old
# behaviour. Useful for debugging a sprint by hand; never what a night run wants.
# `--once` runs a single sweep and exits - for the offline tests and for a look by hand.
#
# THE SAME RUNNER WATCHES A PHASE CHAIN. When the workspace holds a PHASE_CHAIN file (see
# phase-chain.sh), every tag is a phase CONDUCTOR - night-marathon's research conductor, then
# each build conductor - and this one process, detached, owns the hop from one to the next and
# revives any of them that dies. Two things change: a conductor that ended its own turn with no
# error is waiting, not dead, so it is logged once and left alone; and a finished conductor is
# closed only once it has HANDED ON - it wrote DONE and the next phase's session exists. The last
# phase and a BLOCKED one keep their row: that final message is what somebody reads in the morning.
#
# IN BOTH MODES the runner also sweeps retire.sh: conductors that relayed (and a night-marathon's
# launcher) recorded themselves in state/conductors.retired, and are removed once their turn ends.
#
# Reads, per tag, in state/:
#   <tag>.session  - the launcher's background session id
#   <tag>.status   - the session's own terminal word: DONE | BLOCKED: r | RELAYED: t | SKIPPED: r
#   <tag>.next     - its successor, wired at setup, and rewritable by the session BEFORE it
#                    writes its status. advance.sh is the only thing that reads the pair.
#   <tag>.async    - present = nothing waits for this tag (the CI ticket). The runner still
#                    launches, revives and closes it, and does not exit while it runs; but once
#                    only async tags are left it says CHAIN-DONE, so the report does not wait.
#
# Exits 0 when every tag with a .session also has a .status - nothing is left running, async
# tags included.

set -uo pipefail

WS="${1:?usage: watch.sh <WORKSPACE> [POLL_SECONDS] [STALL_MINUTES] [--observe]}"

# A RUNNER LIVES ALL NIGHT, SO IT MUST NOT LIVE IN A FOLDER SOMEONE MAY DELETE. It inherits the
# cwd of whatever shell ran `runner.sh start`, and every child - `claude agents`, `claude stop` -
# inherits it from here. On 2026-10-04 that was inputs/stage-c-spec/issues, a peer re-copied the
# spec at 07:26, and the runner spent the rest of the night unable to see any session.
cd "$WS" 2>/dev/null || cd /
POLL="${2:-120}"
STALL_MIN="${3:-25}"
# A SESSION WHOSE LAST TURN ENDED ON A TRANSIENT API ERROR IS DEAD, NOT QUIET. It needs no 25-minute
# stall to prove it. On 2026-12-17 a DNS outage (ENOTFOUND) ended FIX-TEST's turn; the first revive was
# refused because the error record had just been written, and the session then read `working`/idle, so
# nothing tried again until STALL_MIN. The conductor revived it by hand after 22 minutes.
TRANSIENT_STALL_MIN=5
[ "$STALL_MIN" -lt "$TRANSIENT_STALL_MIN" ] && TRANSIENT_STALL_MIN="$STALL_MIN"
ACT=1
ONCE=0
for a in "$@"; do
  case "$a" in
    --observe) ACT=0 ;;
    --once)    ONCE=1 ;;
  esac
done

# shellcheck source=agents.sh
. "$WS/agents.sh"
# shellcheck source=repos.sh
. "$WS/repos.sh"

STATE="$WS/state"
SEEN="$STATE/.watch-seen"
EVENTS="$STATE/EVENTS.log"
mkdir -p "$STATE"
: > "$SEEN"

WT=""
[ -f "$WS/WORKTREE" ] && WT="$(tr -d '[:space:]' < "$WS/WORKTREE")"
SLUG=""
[ -f "$WS/SLUG" ] && SLUG="$(tr -d '[:space:]' < "$WS/SLUG")"
PHASE=0
[ -f "$WS/PHASE_CHAIN" ] && PHASE=1

# CONTEXT_WINDOW cannot be read off a transcript - a 1M model records the same name as the
# 200k one - so it is pinned at kickoff. CEILING_USED is the only context reading anything
# out here acts on, and even then it only logs: see the `working` case.
CONTEXT_WINDOW=200000
[ -f "$WS/CONTEXT_WINDOW" ] && CONTEXT_WINDOW="$(tr -d '[:space:]' < "$WS/CONTEXT_WINDOW")"
CEILING_USED=60
[ -f "$WS/CEILING_USED" ] && CEILING_USED="$(tr -d '[:space:]' < "$WS/CEILING_USED")"
GAUGE="$WS/context-used.sh"

now_epoch() { date +%s; }
mtime_of() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null; }
hhmm_of()  { date -r "$1" '+%H:%M' 2>/dev/null || date -d "@$1" '+%H:%M' 2>/dev/null; }

LAST_SPOKE="$(now_epoch)"

# log  - durable, free, goes in the ledger and nowhere near the conductor's window
# say  - a Monitor event. Costs context. Only for things a model has to decide.
log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >> "$EVENTS"; }
say() { LAST_SPOKE="$(now_epoch)"; log "EMIT $*"; printf '%s\n' "$*"; }

emit_once() {
  local key="$1"; shift
  grep -qxF "$key" "$SEEN" 2>/dev/null && return 0
  printf '%s\n' "$key" >> "$SEEN"
  say "$@"
}

# Same at-most-once bookkeeping, but for work this script performs rather than reports.
did_once() {
  local key="$1"
  grep -qxF "$key" "$SEEN" 2>/dev/null && return 1
  printf '%s\n' "$key" >> "$SEEN"
  return 0
}

session_last_activity() { transcript_last_write "$1"; }

# WHAT KILLED IT, not merely THAT something did. One classifier, shared with revive.sh, so
# the two can never disagree - and they used to. A `grep isApiErrorMessage` answers "was
# there an error", which lumped a dropped socket in with a spending cap and sent the reviver
# after a wall it could not climb.
classify() {
  local sid="$1"
  [ -x "$WS/classify-error.sh" ] || { echo none; return 0; }
  bash "$WS/classify-error.sh" "$sid" 2>/dev/null || echo none
}

# A phase conductor that ended its own turn with no error is WAITING - for the user's picks at
# the review gate, for its Monitor, for its relay successor - whatever label the harness puts on
# it. See turn_ended in agents.sh for the night this cost. Logged once per session, never revived.
#
# UNLESS NOTHING CAN END THE WAIT. A closed turn waits for its next message. That message comes
# from a Monitor (an event, or the expiry notice the harness sends at 30 minutes at most), from a
# background command that finishes, or from a person. The review gate is the one wait on a person,
# and the conductor marks it with state/<TAG>.waiting-on-user. With no marker, a turn closed for
# longer than WAKE_CAP_MIN, and no tool running in the session (nothing_armed in agents.sh), the
# conductor is not waiting. It forgot to re-arm, or its watch died, and it will sleep until
# morning. Before this check, the guard that protects a waiting conductor protected that one too.
# Such a conductor is revived with CAUSE=unarmed, which tells it to re-arm.
#
# Sets UNARMED=1 when it returns 1 for that reason, so the caller passes the right cause.
WAKE_CAP_MIN="${WAKE_CAP_MIN:-35}"   # the Monitor's 30-minute cap, plus slack for the re-arm
UNARMED=0
conductor_waiting() {
  local tag="$1" sid="$2" cls="$3" label="$4" last idle
  UNARMED=0
  [ "$PHASE" -eq 1 ] && [ "$cls" = "none" ] && turn_ended "$sid" || return 1
  if [ ! -f "$STATE/$tag.waiting-on-user" ]; then
    last="$(session_last_activity "$sid")"
    idle=0
    [ -n "$last" ] && idle=$(( ( $(now_epoch) - last ) / 60 ))
    if [ "$idle" -ge "$WAKE_CAP_MIN" ] && nothing_armed "$sid"; then
      UNARMED=1
      log "UNARMED $tag $sid - turn closed ${idle}m ago, no Monitor or background command to wake it ($label)"
      return 1
    fi
  fi
  did_once "$tag:waiting:$sid" && \
    log "WAITING $tag $sid - ended its own turn with no error ($label); not revived"
  return 0
}

# ------------------------------------------------------------------- doing the routine
#
# Bounded by construction. advance.sh will not start a tag that is already claimed, and
# revive.sh owns its own ladder (2 resumes, 1 restart, then abandon) and refuses outright to
# touch a session whose transcript is still growing. This loop adds one more bound: a tag it
# just acted on is left alone for a few minutes, so a resume that takes a moment to register
# is never mistaken for a second death.
ACT_COOLDOWN=$(( 5 * 60 ))

recently_acted() {
  # TWO `local`s, deliberately. In a single `local a=$1 b=$a`, the second assignment does not
  # see the first, so this read `$STATE/.acted-` with no tag on it - a path mark_acted never
  # writes. The guard returned "not recently acted" every time and the cooldown did nothing.
  local tag="$1"
  local f="$STATE/.acted-$tag" t
  [ -f "$f" ] || return 1
  t="$(mtime_of "$f")"
  [ -n "$t" ] || return 1
  [ $(( $(now_epoch) - t )) -lt "$ACT_COOLDOWN" ]
}
mark_acted() { : > "$STATE/.acted-$1"; }

# The chain moves. advance.sh decides, this just reacts to its verdict - and stays quiet
# unless the verdict is one a script cannot settle.
do_advance() {
  local tag="$1" out rc
  out="$(bash "$WS/advance.sh" "$WS" "$tag" 2>&1)"; rc=$?
  log "advance($tag) rc=$rc $out"
  case "$rc" in
    2) : ;;   # BLOCKED - the status itself is emitted below, no need to say it twice
    4) emit_once "$tag:held" "HELD $tag - sprint is paused on budget, successor not launched" ;;
  esac
  return "$rc"
}

# A finished session is removed from the agent list, so the night ends with the conductor and
# nothing else. close.sh owns the guard - it leaves a session alone while it is still finishing
# the turn that launches its successor - so this only logs what did not close yet. A removal that
# keeps failing is reported once at the end, not every sweep.
do_close() {
  local tag="$1" out rc nxt
  if [ "$PHASE" -eq 1 ]; then
    # A phase conductor is closed only once the run has moved on to the next one. Its report is in
    # its workspace's REPORT.md, and the next phase is live. The last phase has no .next, and a
    # BLOCKED phase ends the run: both keep their row, because the user reads that final message.
    case "$(head -1 "$STATE/$tag.status" 2>/dev/null)" in DONE*) : ;; *) return 0 ;; esac
    nxt="$(tr -d '[:space:]' < "$STATE/$tag.next" 2>/dev/null)"
    [ -n "$nxt" ] || return 0
    case "$(tr -d '[:space:]' < "$STATE/$nxt.session" 2>/dev/null)" in ""|unresolved) return 0 ;; esac
  fi
  out="$(bash "$WS/close.sh" "$WS" "$tag" "${2:-}" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] && log "close($tag) rc=$rc $out"
  return "$rc"
}

# A conductor that relayed, or a night-marathon launcher, recorded itself with `retire.sh --self`.
# It is removed here once its last turn has ended (retire.sh owns that guard). The runner inherits
# the session id of the conductor that started it, and retire.sh never removes its caller, so the
# id is cleared: the runner is nobody's session.
do_retire() {
  local out rc
  [ "$ACT" -eq 1 ] && [ -s "$STATE/conductors.retired" ] && [ -f "$WS/retire.sh" ] || return 0
  out="$(CLAUDE_CODE_SESSION_ID= bash "$WS/retire.sh" "$WS" "$@" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] && log "retire rc=$rc $out"
  return 0
}

# A dead session comes back, and the conductor hears about it only when a script cannot
# finish the job.
# Returns 99, and ONLY 99, when it did not attempt anything because of the cooldown. The caller
# uses that to keep the death pending: a tag whose recovery was skipped must be retried on a
# later sweep, and the marker that says "already reported this death" must not be spent on a
# sweep where nothing happened.
do_revive() {
  local tag="$1" cause="$2" out rc
  recently_acted "$tag" && { log "revive($tag) skipped - acted < ${ACT_COOLDOWN}s ago"; return 99; }
  mark_acted "$tag"
  out="$(bash "$WS/revive.sh" "$WS" "$tag" "$cause" 2>&1)"; rc=$?
  log "revive($tag,$cause) rc=$rc $out"
  case "$rc" in
    5) # Out of capacity. state/PAUSED now carries the retry time; nothing new launches until
       # it clears. Worth one event, because it is the single biggest thing that can happen to
       # a night's wall-clock and the morning report has to explain the gap.
       local at; at="$(sed -n 's/.*retry-at=\([0-9]*\).*/\1/p' "$STATE/PAUSED" 2>/dev/null)"
       say "BUDGET $tag $(head -1 "$STATE/PAUSED" 2>/dev/null | cut -d' ' -f1) retry-at $(hhmm_of "${at:-0}")"
       ;;
    6) say "AUTH $tag - re-authenticate; no retry can fix this" ;;
    7) say "BUDGET-EXHAUSTED $tag - capacity never returned" ;;
    8) emit_once "$tag:DUP" "DUP $tag - a resume forked a live session and the copy would not stop; see EVENTS.log" ;;
    1) emit_once "$tag:revive-refused" "REVIVE-REFUSED $tag - see EVENTS.log" ;;
  esac
  return "$rc"
}

# The wait is over, or it is not. Nothing here sleeps: the poll interval IS the wait, which
# is why a two-hour spending-limit outage costs one file read per poll and no context at all.
check_pause() {
  [ -f "$STATE/PAUSED" ] || return 0
  local head at
  head="$(head -1 "$STATE/PAUSED")"
  at="$(printf '%s' "$head" | sed -n 's/.*retry-at=\([0-9]*\).*/\1/p')"

  case "$head" in
    auth*) emit_once "sprint:auth-pause" "AUTH-PAUSE $head - the sprint is stopped until a human re-authenticates"
           return 0 ;;
  esac

  [ -n "$at" ] || { log "PAUSED with no retry-at: $head"; return 0; }
  [ "$(now_epoch)" -ge "$at" ] || { log "paused ($head), $(( (at - $(now_epoch)) / 60 ))m to go"; return 0; }

  # Capacity should be back. Clear the pause FIRST so the resumed sessions can launch their
  # successors, then bring every parked tag back on the conversation it already had.
  rm -f "$STATE/PAUSED"
  local parked="" bf tag
  for bf in "$STATE"/*.budget-blocked; do
    [ -e "$bf" ] || continue
    tag="$(basename "$bf" .budget-blocked)"
    rm -f "$bf" "$STATE/.acted-$tag"
    parked="$parked $tag"
    do_revive "$tag" budget-retry || true
  done
  say "BUDGET-CLEARED resumed${parked:- nothing}"
}

sweep=0
quiet=0
QUIET_LIMIT=3
# POWER. bootstrap.sh warns about battery once, at kickoff; the Mac can leave AC later. On
# 2026-12-17 it was on AC at kickoff (19:14), unplugged by 20:01 and lid-closed on battery at 23:14:
# caffeinate does not hold on battery, so TEST and TESTc2 ran only in 15-minute dark wakes, every
# cloud_box call "sent no response for ~950s", and TEST took 14 hours. Say ON-BATTERY once per
# switch, so the conductor can tell the user while they can still plug in, and log every sweep gap
# that only a sleep explains, so the morning report can name the hours lost.
check_power() {
  local now gap
  now="$(now_epoch)"
  if [ -n "${LAST_SWEEP_AT:-}" ]; then
    gap=$(( now - LAST_SWEEP_AT ))
    [ "$gap" -gt $(( POLL * 3 + 600 )) ] \
      && log "HOST-SLEPT about $(( gap / 60 )) min between sweeps ($(hhmm_of "$LAST_SWEEP_AT")-$(hhmm_of "$now") local)"
  fi
  LAST_SWEEP_AT="$now"
  [ "$(uname)" = "Darwin" ] && command -v pmset >/dev/null 2>&1 || return 0
  if pmset -g batt 2>/dev/null | head -1 | grep -q "Battery Power"; then
    [ -f "$STATE/.on-battery" ] && return 0
    : > "$STATE/.on-battery"
    say "ON-BATTERY - the Mac left AC power ($(hhmm_of "$now") local): caffeinate holds only on AC, so a closed lid or a low charge sleeps every session until someone plugs it in"
  elif [ -f "$STATE/.on-battery" ]; then
    rm -f "$STATE/.on-battery"
    log "power back on AC"
  fi
}

HEARTBEAT_AFTER=$(( 60 * 60 ))   # only if a whole hour passed with nothing worth saying

while true; do
  sweep=$((sweep + 1))
  check_power
  [ "$ACT" -eq 1 ] && check_pause

  # QUEUED TAGS - async checkpoint reviews, and every ticket in blitz mode - are not on the
  # `.next` chain, so no finishing session starts them. The scheduler does, here, once a sweep:
  # it starts whatever has settled dependencies and a free slot, and skips what a blocked
  # dependency has made impossible. It refuses by itself while the sprint is paused.
  if [ "$ACT" -eq 1 ] && [ -f "$WS/schedule.sh" ]; then
    sched="$(bash "$WS/schedule.sh" "$WS" 2>&1)" || log "schedule FAILED: $sched"
    [ -n "$sched" ] && log "schedule: $(printf '%s' "$sched" | tr '\n' ';')"
  fi

  # An auth hold is the one pause nothing automatic can lift. Do not spend a revive, an advance
  # or a `claude agents` call against it every two minutes - say so once and idle until a human
  # logs in and runs `revive.sh <WS> <TAG> auth-retry`.
  if [ "$ACT" -eq 1 ] && [ -f "$STATE/PAUSED" ]; then
    case "$(head -1 "$STATE/PAUSED")" in
      auth*) sleep "$POLL"; continue ;;
    esac
  fi

  # UNKNOWN IS NOT DEAD. With no agent list, every open tag would look like a session that exited.
  # Advance and close still run on status files; liveness, DUP and revive wait for a good read.
  if agents="$(agents_json "$WT" 2>/dev/null)"; then
    agents_ok=1; agents_bad=0
  else
    agents_ok=0; agents_bad=$(( ${agents_bad:-0} + 1 ))
    log "agents read FAILED (sweep $agents_bad running) - liveness checks skipped this sweep"
    [ "$agents_bad" -ge 3 ] && emit_once "sprint:agents-unreadable" \
      "AGENTS-UNREADABLE - 'claude agents' failed $agents_bad sweeps running; no tag is revived until it reads again (see EVENTS.log)"
  fi

  open_tags=""
  open_n=0
  any_done=0

  for sf in "$STATE"/*.session; do
    [ -e "$sf" ] || continue
    tag="$(basename "$sf" .session)"
    sid="$(tr -d '[:space:]' < "$sf")"
    st="$STATE/$tag.status"

    # 0. ONE TAG, ONE SESSION. Never auto-fixed: picking the live session out of two and
    #    auditing which files they overwrote in each other's blind spot is judgement, and
    #    nothing else this watcher says about the tag can be trusted until it is settled.
    #    Checked BEFORE the status branch: a duplicate does not stop being one because one copy
    #    wrote DONE (2026-10-04, T02 had three live sessions when its DONE landed).
    if [ -n "$SLUG" ] && [ "$agents_ok" -eq 1 ]; then
      dup="$(printf '%s' "$agents" | python3 -c 'import json,sys
pre=sys.argv[1]
try: rows=json.load(sys.stdin)
except Exception: sys.exit(0)
live=[r for r in rows
      if r.get("pid") and r.get("state")!="done"
      and (r.get("name")==pre or str(r.get("name") or "").startswith(pre+"-"))]
if len(live)>1: print(" ".join(sorted(str(r.get("id") or "?") for r in live)))' "ns-$SLUG-$tag" 2>/dev/null)"
      [ -n "$dup" ] && emit_once "$tag:DUP" "DUP $tag $dup"
    fi

    # 1. The session reported its own outcome. That always wins, and it is also the moment
    #    the chain moves - through advance.sh, which reads `.next` (written BEFORE the status)
    #    so a session's last-minute decision about its successor is never raced.
    #    An EMPTY status file is no outcome: schedule.sh reads it as "not ended" and launches the
    #    tag, so reading it here as an end closed the session schedule.sh had just started
    #    (2026-11-19, T13). Both read it the same way now; requeue.sh is how a tag goes back.
    if [ -n "$(head -1 "$st" 2>/dev/null | tr -d '[:space:]')" ]; then
      line="$(head -1 "$st")"
      case "$line" in
        DONE*|SKIPPED*) any_done=1 ;;
      esac
      if [ "$ACT" -eq 1 ]; then
        # Advance exactly once per tag - unless it was HELD by a pause, in which case the
        # chain still has to move when capacity comes back, so leave the marker off.
        if [ ! -f "$STATE/.advanced-$tag" ]; then
          do_advance "$tag"; arc=$?
          [ "$arc" -ne 4 ] && : > "$STATE/.advanced-$tag"
        fi
        # The chain has moved past this tag, so its session has nothing left to do. BLOCKED
        # included: `claude rm` keeps the transcript, so `claude --resume <sessionId>` reopens it.
        [ -f "$STATE/.advanced-$tag" ] && [ ! -f "$STATE/.closed-$tag" ] && { do_close "$tag" || true; }
        # A blocker is the one terminal state a script must not absorb: a ticket stopped for a
        # real reason, its dependents have to be skipped, and only a model can decide which.
        case "$line" in
          BLOCKED*) reason="${line#BLOCKED}"; reason="${reason#:}"
                    emit_once "$tag:BLOCKED" "BLOCKED $tag ${reason# }" ;;
          # Once per tag and status: every poll re-read every finished tag, and one night's
          # EVENTS.log held ~100 identical "terminal" lines (2026-12-08).
          *)        did_once "$tag:terminal:$line" && log "terminal $tag: $line" ;;
        esac
      else
        case "$line" in
          DONE*)    emit_once "$tag:DONE"    "DONE $tag" ;;
          BLOCKED*) reason="${line#BLOCKED}"; reason="${reason#:}"
                    emit_once "$tag:BLOCKED" "BLOCKED $tag ${reason# }" ;;
          RELAYED*) cont="${line#RELAYED}"; cont="${cont#:}"
                    emit_once "$tag:RELAYED" "RELAYED $tag ${cont# }" ;;
          SKIPPED*) emit_once "$tag:SKIPPED" "SKIPPED $tag ${line#SKIPPED*: }" ;;
          *)        emit_once "$tag:STATUS"  "DONE $tag ($line)" ;;
        esac
      fi
      continue
    fi

    open_n=$((open_n + 1))
    open_tags="$open_tags $tag"
    [ "$agents_ok" -eq 1 ] || continue

    # The harness's `state` decides the branch below; its `status` (busy = a model call is
    # running) only tells a conductor that is waiting from one that hung mid-call.
    row="$(printf '%s' "$agents" \
      | python3 -c 'import json,sys
sid=sys.argv[1]
try: rows=json.load(sys.stdin)
except Exception: sys.exit(0)
for r in rows:
    if r.get("sessionId")==sid or r.get("id")==sid[:8]:
        print(r.get("state") or "-", r.get("status") or "-"); break' "$sid" 2>/dev/null)"
    state="${row%% *}"
    hstatus="${row#* }"
    [ "$state" = "-" ] && state=""

    case "$state" in
      blocked)
        # Sitting on a permission prompt no background session can ever answer - or, for a phase
        # conductor, waiting on a person: the harness labels a session that ended its turn asking
        # the user something `blocked` too, and the review gate is exactly that.
        # A session whose last turn ended on an API error reads `blocked` as well: on 2026-12-12 a
        # DNS outage (ENOTFOUND) was logged as a permission prompt and spent FIX-FINAL's resume
        # AND restart rungs. So classify first; only an error-free `blocked` is a prompt.
        cls="$(classify "$sid")"
        case "$cls" in
          "transient host-sleep"*) cause=host-sleep ;;
          transient*) cause=api-error ;;
          quota*|auth*) cause="${cls%% *}" ;;
          *) cause=permission-prompt ;;
        esac
        if conductor_waiting "$tag" "$sid" "$cls" "state blocked"; then
          :
        elif [ "$UNARMED" -eq 1 ] && [ "$ACT" -eq 1 ]; then
          do_revive "$tag" unarmed || true
        elif [ "$UNARMED" -eq 1 ]; then
          emit_once "$tag:UNARMED" "UNARMED $tag $sid"
        elif [ "$ACT" -eq 1 ]; then
          log "STUCK $tag $cause class=$cls $sid"
          do_revive "$tag" "$cause" || true
        else
          emit_once "$tag:STUCK" "STUCK $tag $cause class=$cls $sid"
        fi
        ;;
      working)
        # HOW FULL IS IT - and this is a LOG LINE, not a lever. Every session measures itself
        # and hands its own tag on; there is no way to message a running session and the
        # scripts that faked one forked sessions into duplicates. So a session past its own
        # ceiling is something the morning report should mention and nothing anybody can act
        # on tonight, which makes it exactly the wrong thing to spend a Monitor event on.
        if [ -x "$GAUGE" ]; then
          used="$(bash "$GAUGE" "$sid" "$CONTEXT_WINDOW" 2>/dev/null)"
          case "$used" in
            ''|*[!0-9]*) : ;;
            *) if [ "$used" -ge "$CEILING_USED" ]; then
                 if [ "$ACT" -eq 1 ]; then
                   did_once "$tag:OVERDUE" && log "OVERDUE $tag used-${used}pct $sid"
                 else
                   emit_once "$tag:OVERDUE" "OVERDUE $tag used-${used}pct $sid"
                 fi
               fi ;;
          esac
        fi

        last="$(session_last_activity "$sid")"
        if [ -n "$last" ]; then
          idle=$(( ( $(now_epoch) - last ) / 60 ))
          cls=""
          # Classify from TRANSIENT_STALL_MIN on, so an API-error death is revived early; any other
          # quiet session still waits the full STALL_MIN.
          if [ "$idle" -ge "$TRANSIENT_STALL_MIN" ]; then
            cls="$(classify "$sid")"
            case "$cls" in transient*) : ;; *) [ "$idle" -ge "$STALL_MIN" ] || cls="" ;; esac
          fi
          if [ -n "$cls" ]; then
            case "$cls" in
              "transient host-sleep"*) cause=host-sleep ;;
              transient*) cause=api-error ;;
              quota*|auth*) cause="${cls%% *}" ;;
              *) cause=idle ;;
            esac
            if conductor_waiting "$tag" "$sid" "$cls" "status $hstatus, idle-${idle}m"; then
              # A conductor between turns. `busy` included: a session with a Monitor armed reads
              # busy while it waits, and a call that really hung never closed its turn.
              :
            elif [ "$UNARMED" -eq 1 ] && [ "$ACT" -eq 1 ]; then
              do_revive "$tag" unarmed || true
            elif [ "$UNARMED" -eq 1 ]; then
              emit_once "$tag:UNARMED" "UNARMED $tag $sid"
            elif [ "$ACT" -eq 1 ]; then
              log "STALLED $tag idle-${idle}m class=$cls $sid"
              do_revive "$tag" "$cause" || true
            else
              emit_once "$tag:STALLED" "STALLED $tag idle-${idle}m class=$cls $sid"
            fi
          fi
        fi
        ;;
      done|"")
        # The process is gone and it never wrote a status. One grace poll first, because a
        # filesystem write and a process exit do not land in the same instant.
        if grep -qxF "$tag:maybe-died" "$SEEN" 2>/dev/null; then
          cls="$(classify "$sid")"
          case "$cls" in
            "transient host-sleep"*) cause=host-sleep ;;
            transient*) cause=api-error ;;
            quota*|auth*) cause="${cls%% *}" ;;
            *) cause=ended-without-signal ;;
          esac
          if [ "$ACT" -eq 1 ]; then
            # COOLDOWN FIRST, THEN CONSUME THE DEATH. The other order loses the tag: `did_once`
            # marked the death reported, `do_revive` then declined because it had acted three
            # minutes earlier, and every later sweep failed the `did_once` check - so the
            # recovery never happened and the tag sat unfinished until morning. With 120-second
            # polls and a five-minute cooldown that is the ordinary case for a resumed session
            # that fails immediately, and for a quota probe that hits the limit again.
            if recently_acted "$tag"; then
              log "DIED $tag class=$cls $sid - within cooldown, leaving the death pending"
            elif did_once "$tag:DIED"; then
              log "DIED $tag class=$cls $sid"
              do_revive "$tag" "$cause"
              rrc=$?
              # Belt as well as braces: if it still declined, un-consume so a later sweep retries.
              [ "$rrc" -eq 99 ] && sed_out="$(grep -vxF "$tag:DIED" "$SEEN" 2>/dev/null || true)" \
                && printf '%s\n' "$sed_out" > "$SEEN"
            fi
          else
            emit_once "$tag:DIED" "DIED $tag $cause $sid (class=$cls)"
          fi
        else
          printf '%s\n' "$tag:maybe-died" >> "$SEEN"
        fi
        ;;
    esac
  done

  # The one thing the conductor owns at a DONE boundary: the draft PR. Early CI and early bot
  # review are why it opens after the first ticket rather than at the end, and writing a PR
  # body is not a script's job. Asked once, then never again.
  #
  # A multi-repo sprint has one PR per repo, so it asks once PER REPO, the first time a tag of
  # that repo ends DONE (a continuation counts for its ticket's repo).
  if [ "$any_done" -eq 1 ] && [ -f "$WS/REPO_KEYS" ]; then
    repo_keys=()
    read -r -a repo_keys < "$WS/REPO_KEYS"
    for key in "${repo_keys[@]}"; do
      [ -f "$STATE/.pr-asked-$key" ] && continue
      landed=0
      for done_sf in "$STATE"/*.status; do
        [ -e "$done_sf" ] || continue
        case "$(head -1 "$done_sf")" in DONE*) ;; *) continue ;; esac
        [ "$(repo_of "$WS" "$(basename "$done_sf" .status)")" = "$key" ] && { landed=1; break; }
      done
      [ "$landed" -eq 1 ] || continue
      repo_wt="$(repo_fact "$WS" "$key" WORKTREE 2>/dev/null || true)"
      repo_br="$(repo_fact "$WS" "$key" BRANCH 2>/dev/null || true)"
      : > "$STATE/.pr-asked-$key"
      if [ -z "$(cd "$repo_wt" 2>/dev/null && gh pr view "$repo_br" --json number -q .number 2>/dev/null)" ]; then
        emit_once "sprint:needs-pr:$key" "NEEDS-PR $key - a $key ticket has landed and $repo_br has no PR yet; open its draft and cross-link it to the other repos' PRs"
      fi
    done
  elif [ "$any_done" -eq 1 ] && [ -n "$WT" ] && [ ! -f "$STATE/.pr-asked" ]; then
    if [ -z "$(cd "$WT" 2>/dev/null && gh pr view --json number -q .number 2>/dev/null)" ]; then
      : > "$STATE/.pr-asked"
      emit_once "sprint:needs-pr" "NEEDS-PR - a ticket has landed and the branch has no PR yet; open the draft"
    else
      : > "$STATE/.pr-asked"
    fi
  fi

  # A sprint PR merged while the sprint still runs (2026-11-19: the user squash-merged #4200 while
  # its final review ran). Everything that lands after the merge reaches a dead branch, and only the
  # final review noticed. Said once per PR, so the conductor can carry the rest onto a follow-up
  # branch off the base and tell the sessions still running.
  if [ -f "$WS/REPO_KEYS" ]; then
    pm_keys=()
    read -r -a pm_keys < "$WS/REPO_KEYS"
    for key in "${pm_keys[@]}"; do
      [ -f "$STATE/.pr-asked-$key" ] && [ ! -f "$STATE/.pr-merged-$key" ] || continue
      pm_wt="$(repo_fact "$WS" "$key" WORKTREE 2>/dev/null || true)"
      pm_br="$(repo_fact "$WS" "$key" BRANCH 2>/dev/null || true)"
      if [ "$(cd "$pm_wt" 2>/dev/null && gh pr view "$pm_br" --json state -q .state 2>/dev/null)" = "MERGED" ]; then
        : > "$STATE/.pr-merged-$key"
        emit_once "sprint:pr-merged:$key" "PR-MERGED $key - the $pm_br PR is merged; what lands from now on needs a follow-up PR off the base"
      fi
    done
  elif [ -f "$STATE/.pr-asked" ] && [ ! -f "$STATE/.pr-merged" ] && [ -n "$WT" ]; then
    if [ "$(cd "$WT" 2>/dev/null && gh pr view --json state -q .state 2>/dev/null)" = "MERGED" ]; then
      : > "$STATE/.pr-merged"
      emit_once "sprint:pr-merged" "PR-MERGED - the sprint PR is merged; what lands from now on needs a follow-up PR off the base"
    fi
  fi

  # PATCHED (machina-feedback sprint, 2026-09-23): the SWEEP 0 race. `open_n` only counts tags
  # that already have a .session file, so the gap between a status landing and its successor's
  # .session being written (launch.sh resolves the id AFTER the claim, a relay launches its own
  # continuation) read as "nothing running" and the runner exited with work outstanding. Before
  # counting a sweep as quiet, ask whether any wired successor or claimed tag still has no status.
  pending="$(python3 - "$STATE" <<'PYOUT'
import os, sys, glob
st = sys.argv[1]
def status(t):
    p = os.path.join(st, t + ".status")
    line = open(p).readline().strip() if os.path.exists(p) else ""
    return line or None   # an empty file is no outcome, as in schedule.sh
out = set()
for sp in glob.glob(os.path.join(st, "*.status")):
    tag = os.path.basename(sp)[:-len(".status")]
    line = status(tag) or ""
    nxt = ""
    if line.startswith("RELAYED"):
        nxt = line.split(":", 1)[1].strip() if ":" in line else ""
    elif line.startswith("DONE") or line.startswith("SKIPPED"):
        np = os.path.join(st, tag + ".next")
        nxt = open(np).read().strip() if os.path.exists(np) else ""
    if nxt and status(nxt) is None:
        out.add(nxt)
for cd in glob.glob(os.path.join(st, "claim-*")):
    tag = os.path.basename(cd)[len("claim-"):]
    if status(tag) is None:
        out.add(tag)
# A queued tag with no status is work the scheduler still owes. If nothing is running and it is
# still here five sweeps later, its dependencies can never settle - that is STRANDED, not done.
for qp in glob.glob(os.path.join(st, "*.queued")):
    tag = os.path.basename(qp)[:-len(".queued")]
    if status(tag) is None:
        out.add(tag)
print(" ".join(sorted(out)))
PYOUT
)"
  if [ "$open_n" -eq 0 ] && [ -n "$pending" ]; then
    log "not quiet: outstanding without a live .session: $pending"
    stranded=$((${stranded:-0} + 1))
    # Several sweeps with a wired successor and no session means nothing is going to start it.
    [ "$stranded" -ge 5 ] && emit_once "stranded:$pending" "STRANDED $pending - wired, claimed or queued, no session and no status; launch, unclaim or unqueue it"
  else
    stranded=0
  fi

  # ASYNC TAGS DO NOT HOLD THE REPORT. Once every tag still running or owed is async (the CI
  # ticket), the work the user waits on has ended: say so once, so the conductor writes the
  # morning report now. The runner itself keeps going - it still revives the async tags, closes
  # their sessions when they end, and only then says SWEEP 0.
  async_left="" blocking_left=""
  for t in $open_tags $pending; do
    if [ -f "$STATE/$t.async" ]; then
      case " $async_left " in *" $t "*) ;; *) async_left="$async_left $t" ;; esac
    else
      blocking_left="$blocking_left $t"
    fi
  done
  # Durable, not emit_once: the seen-file is emptied when a runner restarts, and a second
  # CHAIN-DONE would ask for a second report.
  if [ -z "$blocking_left" ] && [ -n "$async_left" ] && [ ! -f "$STATE/.chain-done" ] \
     && ls "$STATE"/*.session >/dev/null 2>&1; then
    : > "$STATE/.chain-done"
    say "CHAIN-DONE async=${async_left# } - every blocking tag has ended; write the morning report now. The runner keeps the async tags going and closes them"
  fi

  do_retire

  if [ "$open_n" -eq 0 ] && [ -z "$pending" ] && ls "$STATE"/*.session >/dev/null 2>&1; then
    quiet=$((quiet + 1))
    if [ "$quiet" -ge "$QUIET_LIMIT" ]; then
      # Last pass before the runner goes: every tag is terminal and nothing is left to launch,
      # so nothing can be mid-handoff. Close whatever the sweeps above left open - a session
      # still `busy` on its final message included - so only the conductor is left on the list.
      if [ "$ACT" -eq 1 ]; then
        unclosed=""
        for sf in "$STATE"/*.session; do
          tag="$(basename "$sf" .session)"
          [ -f "$STATE/.closed-$tag" ] && continue
          do_close "$tag" --force || unclosed="$unclosed $tag"
        done
        [ -n "$unclosed" ] && say "UNCLOSED${unclosed} - these sessions are still on the agent list; see EVENTS.log"
        do_retire --wait 60
      fi
      say "SWEEP 0 tags= all-sessions-terminal (quiet for $quiet sweeps)"
      exit 0
    fi
  else
    quiet=0
  fi

  # A heartbeat ONLY after a full hour of having nothing to say. A busy night is silent
  # because the runner is handling it; a quiet night still proves the watcher is alive.
  if [ $(( $(now_epoch) - LAST_SPOKE )) -ge "$HEARTBEAT_AFTER" ]; then
    paused=""
    [ -f "$STATE/PAUSED" ] && paused=" PAUSED($(head -1 "$STATE/PAUSED"))"
    say "SWEEP $open_n tags=${open_tags# }$paused"
  fi

  [ "$ONCE" -eq 1 ] && exit 0
  sleep "$POLL"
done
