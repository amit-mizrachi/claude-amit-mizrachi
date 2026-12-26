#!/usr/bin/env bash
# night-sprint acceptance gate - is the thing actually green, at the sha that is actually pushed?
#
#   accept.sh <WORKSPACE> [TIMEOUT_SECONDS] [WORKTREE] [REPO]
#
# WORKTREE defaults to the sprint's own (`<WS>/WORKTREE`). The async `CI` ticket passes its own
# snapshot tree (`"$PWD"`), because the shared tree belongs to TEST and FIX-TEST and may sit
# behind the pushed head. An empty WORKTREE means the default.
#
# REPO is a multi-repo sprint's repo key (a `CI-<key>` ticket passes its own). The worktree and
# branch then default to that repo's (repos/<key>/), and the verdict goes to
# state/ACCEPTANCE-<key>.verdict, so one repo's CI ticket never overwrites another's verdict.
#
# Writes state/ACCEPTANCE.verdict, one line:
#   PASS <sha>                every check (required or not) passed at the pushed head
#   FAIL <sha> <what>         a check failed, or local and remote disagree
#   UNKNOWN <sha> <why>       no PR, no checks reported, or the wait ran out
#
# Prints the same line. Exit 0 on PASS, 1 on FAIL, 2 on UNKNOWN.
#
# WHY IT EXISTS. A sprint reported all 21 of its stages complete and finished with a red PR.
# Every one of those stages was telling the truth about itself: each session ran the verify
# command, each saw green, each wrote DONE. DONE means "this session finished its work". It
# has never meant "the branch is acceptable", and a night that treats the two as the same
# thing ships a red PR with a green report on top of it.
#
# The specific way it went wrong is worth naming, because it is the common one: the local
# check and CI did not check the same things. A formatter failure came back from CI twice and
# was twice read as a warning-only lint rule. So this script asks the ONE authority that
# cannot be misread - the checks GitHub actually ran, at the sha that is actually pushed - and
# it compares the pushed sha to the local HEAD first, because a green check on a commit that
# was never pushed proves nothing at all.

set -uo pipefail

WS="${1:?usage: accept.sh <WORKSPACE> [TIMEOUT_SECONDS] [WORKTREE]}"
TIMEOUT="${2:-900}"
WT_ARG="${3:-}"
REPO_KEY="${4:-}"

STATE="$WS/state"
mkdir -p "$STATE"
# shellcheck source=repos.sh
. "$WS/repos.sh"
OUT="$STATE/ACCEPTANCE.verdict"
[ -n "$REPO_KEY" ] && OUT="$STATE/ACCEPTANCE-$REPO_KEY.verdict"
WT="${WT_ARG:-$(repo_fact "$WS" "$REPO_KEY" WORKTREE)}"

verdict() {
  printf '%s\n' "$*" > "$OUT"
  printf '%s acceptance %s%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${REPO_KEY:+$REPO_KEY }" "$*" >> "$STATE/EVENTS.log"
  printf '%s\n' "$*"
}

cd "$WT" || { verdict "UNKNOWN - no-worktree $WT"; exit 2; }

LOCAL="$(git rev-parse HEAD 2>/dev/null || echo)"
[ -n "$LOCAL" ] || { verdict "UNKNOWN - cannot read HEAD"; exit 2; }

# Ask by branch name, not by the checkout: a worktree on a detached HEAD has no branch, a bare
# `gh pr view` there finds no PR, and the caller stalls on UNKNOWN.
BRANCH="$(repo_fact "$WS" "$REPO_KEY" BRANCH 2>/dev/null || echo)"
PR="$(gh pr view ${BRANCH:+"$BRANCH"} --json number -q .number 2>/dev/null || echo)"
[ -n "$PR" ] || { verdict "UNKNOWN $LOCAL no PR on this branch yet"; exit 2; }

# THE AUTHORITY IS THE PR'S HEAD, NOT A LOCAL REF.
#
# This used to compare HEAD against `git rev-parse @{upstream}`, which reads the local
# remote-tracking ref - a cached answer from the last fetch, not the branch as GitHub sees it
# now. Another checkout advancing the same branch leaves both of those at A while `gh pr checks`
# reports on B, and the verdict then says "A passed" on the strength of B's checks. So ask
# GitHub what the PR head actually is, and require it to be the commit we are vouching for.
pr_head() { gh pr view "$PR" --json headRefOid -q .headRefOid 2>/dev/null || echo; }

REMOTE="$(pr_head)"
if [ -z "$REMOTE" ]; then
  verdict "UNKNOWN $LOCAL cannot read the PR head from GitHub"
  exit 2
fi
if [ "$LOCAL" != "$REMOTE" ]; then
  verdict "FAIL $LOCAL is not the PR head ($REMOTE) - push, or fetch what someone else pushed, before claiming green"
  exit 1
fi

# Wait for the checks to settle, rather than reading a snapshot mid-run and calling a pending
# lane a pass. `gh pr checks --watch` exits 0 when all required checks pass, 1 when any fails,
# 8 when some are still pending - and the timeout keeps a hung lane from holding the night.
#
# A red lane is final only when no workflow run on the head is still going. Marking a draft PR
# ready leaves the draft run's cancelled lanes red on the same commit while the ready run is
# still queued, and `gh pr checks` reports the red one (2026-12-11, CI-platform: a false FAIL on
# ci-complete and infra-guards that passed minutes later). Keep waiting while a run is open.
runs_open() { [ "$(gh run list --commit "$REMOTE" --json status -q '[.[] | select(.status != "completed")] | length' 2>/dev/null || echo 0)" != "0" ]; }
# A workflow run appears some seconds after the push. Until one does, an app status check alone
# can read green. Wait up to 5 minutes for the first run; a repo with no workflow for this
# commit (path filters, no CI) then goes on without one.
started=$(date +%s)
runs_started() {
  [ "$(gh run list --commit "$REMOTE" --json status -q 'length' 2>/dev/null || echo 0)" != "0" ] \
    || [ $(( $(date +%s) - started )) -ge 300 ]
}
deadline=$(( $(date +%s) + TIMEOUT ))
rc=8
while [ "$(date +%s)" -lt "$deadline" ]; do
  out="$(gh pr checks "$PR" --required 2>&1)"; rc=$?
  # A PR stacked on another feature branch has no branch protection, so GitHub reports "no
  # required checks" and exits 1, a false FAIL (2026-12-08, CI-platform and CI-machina both read
  # it as red). Judge such a PR on every check it ran instead.
  case "$out" in
    *"no required checks"*) out="$(gh pr checks "$PR" 2>&1)"; rc=$? ;;
  esac
  # Straight after a push the head has no check yet, and gh says "no checks reported" with exit
  # 1. That is pending, not red: the run appears within a minute (2026-12-11, CI-genui-tables:
  # the CI session reached for `sleep 60` before accept.sh twice and the harness blocked it).
  case "$out" in
    *"no checks reported"*) rc=8 ;;
  esac
  case "$rc" in
    1) runs_open && sleep 30 || break ;;
    # A green list is final only when no run on the head is still going either. A job behind
    # `needs:` has no check run until its needs finish, so a required aggregate lane (`check`)
    # is simply absent a minute after the push, and the fast required lanes alone read green
    # (2026-12-11, CI-genui-tables: PASS at 9ac306960 while its ci.yml run went red).
    0) if runs_open || ! runs_started; then rc=8; sleep 30; continue; fi
       # Green REQUIRED checks are not a green PR. A repo whose only required check is an app
       # status (shapes-internal: `monday`) reads PASS seconds after the push, before any
       # workflow run exists (2026-12-12, evals-on-boxes BUILD-C: PASS at 2855b49ea, then CI
       # found eval-ops:test, tools:module-size and two typecheck lanes red). Judge every lane.
       all="$(gh pr checks "$PR" 2>&1)"; all_rc=$?
       case "$all_rc" in
         0) break ;;
         1) out="$all"; rc=1; break ;;
         *) rc=8; sleep 30 ;;
       esac ;;
    *)   sleep 30 ;;
  esac
done
# The deadline can fall on a red lane that is still waiting for an open run: the draft run's red
# ci-complete while the ready run is still going. That is pending, not red (2026-12-13,
# remove-old-mcp-apps CI: FAIL on ci-complete at e49f0ac50, PASS two minutes later).
if [ "$rc" = 1 ] && runs_open; then rc=8; fi

# Whatever happened, record which lanes are not green - a verdict nobody can act on is half a
# verdict. Names only; the logs stay on GitHub where they cost no context.
failing="$(printf '%s\n' "${out:-}" | awk '$2=="fail"||$2=="failure"{printf "%s ", $1}')"

# The PR can advance WHILE we wait - a bot push, another checkout, a rebase. Re-read the head
# before writing PASS, because a pass is a statement about one specific commit and this is the
# only moment we can still check that the commit is the one the checks ran against.
# An empty read is GitHub out of reach (network down, laptop asleep), not a moved head: retry it
# before saying so (2026-12-12, CI ticket: "head moved to unknown" on a network blip, no push).
AFTER="$(pr_head)"
for _ in 1 2 3 4 5; do [ -n "$AFTER" ] && break; sleep 20; AFTER="$(pr_head)"; done
if [ -z "$AFTER" ]; then
  verdict "UNKNOWN $LOCAL cannot read the PR head from GitHub after the checks (network) - re-run accept.sh"
  exit 2
fi
if [ "$AFTER" != "$REMOTE" ]; then
  verdict "UNKNOWN $LOCAL the PR head moved to ${AFTER:-unknown} while the checks were running - re-run accept.sh on the new head"
  exit 2
fi

case "$rc" in
  0) verdict "PASS $LOCAL all checks green (PR #$PR)"; exit 0 ;;
  1) verdict "FAIL $LOCAL checks failing (PR #$PR): ${failing:-see gh pr checks}"; exit 1 ;;
  *) verdict "UNKNOWN $LOCAL checks still pending after ${TIMEOUT}s (PR #$PR)"; exit 2 ;;
esac
