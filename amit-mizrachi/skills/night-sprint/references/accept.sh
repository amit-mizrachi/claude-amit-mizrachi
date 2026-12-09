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
#   PASS <sha>                every required check passed at the pushed head
#   FAIL <sha> <what>         a required check failed, or local and remote disagree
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
# `--required` lists only the required checks that have REPORTED. A required lane that has not
# started yet (ci-complete, infra-guards) is simply absent, so an early read exits 0 on the one
# or two fast lanes (2026-12-09, import-ended-cards CI: PASS printed before ci-complete and
# infra-guards had reported). So read the base branch's required names from its rulesets and
# classic protection, and treat a pass with any of them missing as still pending.
BASE_REF="$(gh pr view "$PR" --json baseRefName -q .baseRefName 2>/dev/null || echo)"
REQUIRED_NAMES=""
if [ -n "$BASE_REF" ]; then
  REQUIRED_NAMES="$( {
    gh api "repos/{owner}/{repo}/rules/branches/$BASE_REF" \
      -q '.[] | select(.type=="required_status_checks") | .parameters.required_status_checks[].context' 2>/dev/null
    gh api "repos/{owner}/{repo}/branches/$BASE_REF/protection/required_status_checks" -q '.contexts[]' 2>/dev/null
  } | sort -u)"
fi
missing_required() {
  local name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    printf '%s\n' "$1" | cut -f1 | grep -qxF "$name" || printf '%s; ' "$name"
  done <<< "$REQUIRED_NAMES"
}

deadline=$(( $(date +%s) + TIMEOUT ))
rc=8
missing=""
while [ "$(date +%s)" -lt "$deadline" ]; do
  out="$(gh pr checks "$PR" --required 2>&1)"; rc=$?
  # A PR stacked on another feature branch has no branch protection, so GitHub reports "no
  # required checks" and exits 1, a false FAIL (2026-12-08, CI-platform and CI-machina both read
  # it as red). Judge such a PR on every check it ran instead.
  case "$out" in
    *"no required checks"*) out="$(gh pr checks "$PR" 2>&1)"; rc=$? ;;
  esac
  if [ "$rc" = 0 ]; then
    missing="$(missing_required "$out")"
    [ -z "$missing" ] || rc=8
  fi
  case "$rc" in
    0|1) break ;;
    *)   sleep 30 ;;
  esac
done

# Whatever happened, record which lanes are not green - a verdict nobody can act on is half a
# verdict. Names only; the logs stay on GitHub where they cost no context.
failing="$(printf '%s\n' "${out:-}" | awk '$2=="fail"||$2=="failure"{printf "%s ", $1}')"

# The PR can advance WHILE we wait - a bot push, another checkout, a rebase. Re-read the head
# before writing PASS, because a pass is a statement about one specific commit and this is the
# only moment we can still check that the commit is the one the checks ran against.
AFTER="$(pr_head)"
if [ "$AFTER" != "$REMOTE" ]; then
  verdict "UNKNOWN $LOCAL the PR head moved to ${AFTER:-unknown} while the checks were running - re-run accept.sh on the new head"
  exit 2
fi

case "$rc" in
  0) verdict "PASS $LOCAL all required checks green (PR #$PR)"; exit 0 ;;
  1) verdict "FAIL $LOCAL required checks failing (PR #$PR): ${failing:-see gh pr checks}"; exit 1 ;;
  *) verdict "UNKNOWN $LOCAL checks still pending after ${TIMEOUT}s (PR #$PR)${missing:+ - not reported yet: $missing}"; exit 2 ;;
esac
