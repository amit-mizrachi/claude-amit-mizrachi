---
name: review-and-fix
description: Loop simplify -> deep-review (Astra 6.2 by default) -> fix over the current change, with each round's edits in fresh subagents, fixing every finding, until a review surfaces only nits (Minor findings), which are fixed without another round. Use only when the user names it ("review-and-fix", /review-and-fix) or asks for the loop itself ("simplify, review and fix until clean", "loop the review until only nits"), not for a one-off "review and fix this". Invoking it is the explicit request agent-skills:simplify requires.
---

# review-and-fix

Repeat three skills over the current change: `agent-skills:simplify` -> `deep-review` -> fix every
confirmed finding, nits included. Only **Critical** and **Important** findings earn another round; once a
review finds nothing above a nit (deep-review's **Minor**), fix those nits and stop without re-reviewing.

Invoking this skill is the user's explicit request for a review -> fix -> re-review loop and for
simplification. A standing preference for a single fix round does not apply here; the one about not
running tests mid-task still does (see Check).

## Who runs what

This session is the **conductor**. It runs Setup, the review (Step 3), the round decision (Step 4),
Final verification and the report, and it owns the ledger. The edits run in fresh subagents, so the
conductor's context holds only their short summaries and the loop does not need a new session:

- **Prep worker** (Steps 1-2): one subagent per round that simplifies and checks.
- **Fix worker** (Step 5, plus the verify half of Step 4): one subagent per round that checks every
  finding against the code and fixes the confirmed ones.

Invoking this skill is the user's request for these subagents. Each worker is exactly one `Agent`
call, `subagent_type: general-purpose`, `model: opus`, run in the foreground of the loop: wait for it
before the next step, and never edit the tree while a worker runs. Its prompt names the ledger path,
the literal `BASE_SHA`, the round, its steps (quote them from this skill), and the unrelated files
it must not edit. A worker reads the ledger, writes its results there, runs no nested subagents,
never asks the user (it returns open questions instead) and ends with a summary of at most 15 lines:
what it changed (file:line), the counts, and anything left for the conductor. If a worker fails or
returns nothing, run it once more; a second failure stops the loop as "check failed" or "review
incomplete", whichever step it was on.

In Codex (no `Agent` tool), the conductor runs every step itself.

## Setup (once)

0. **The ledger**: create it first, fresh, at
   `"$(git rev-parse --absolute-git-dir)/review-and-fix-ledger.md"` (outside the working tree, so it
   never lands in a review snapshot; works in linked worktrees). If a sandbox or permission rule refuses
   writes there, use `"${TMPDIR:-/tmp}/review-and-fix-<repo>-<branch>.md"` instead. It holds everything later rounds and the
   report need, so the run survives context compaction: the base SHA, the intent and description word
   for word, the unrelated files, the baseline failures, the round and step in progress, a per-round log
   (simplify edits and fixes with file:line, Article 9 edits marked), and every finding with its round,
   severity, confidence, file:line and your verdict (confirmed / partly / wrong + reason). A finding you
   judged wrong is not re-fixed when it comes back; note it as a repeat, unless it cites new evidence or
   a higher severity or confidence, in which case check it again. Two findings are the
   same when they name the same defect in the same symbol of the same file, whatever the wording or line
   number. After context compaction, resume from the ledger instead of running Setup again.
1. **The base**: if the branch has an open PR, its base branch (stacked PRs review only their own
   commits); otherwise the branch it was cut from, usually the default branch. Use `origin/<base branch>`
   when it exists (fetch first), otherwise the local `<base branch>`; ask the user only when the base
   itself is unclear: `BASE_SHA=$(git merge-base <that ref> HEAD)`. Fix it now and use it every round. Record the
   literal SHA in the ledger and write it into every later command; a shell variable does not survive
   between commands.
2. **The change**: what deep-review Step 1 would review against that base, the uncommitted work plus the
   branch's commits. If there is no diff, say so and stop.
3. **Unrelated files**: mark any changed file that is not part of this task (an unrelated untracked note,
   a stray lockfile, someone else's edit). Ask the user if it is unclear. Simplify and fixes never edit
   these; findings in them are reported, not fixed. Every other file, changed or not, is fair game for a
   fix. Record them in the ledger. If every changed file is unrelated, say so and stop. Also record
   in the ledger every file of the change that touches permissions, access control or visibility
   (Article 9), and add any such file a later round touches.
4. **The intent and description**: gather the intent verbatim (deep-review Step 2: Monday ticket, PR
   description or the session's plan, else "none given"), and write deep-review's "What was implemented"
   description now. If Setup 3 marked unrelated files, end the description with one fixed sentence naming
   them: "present in the working tree, not part of this change; do not review". Write both into the
   ledger and pass them word for word every round; never add "fixed X" to them, because that anchors
   the reviewer.
5. **Baseline check**: run Check (below) once before touching anything and record its failures in the
   ledger. A
   failure is pre-existing only when it plainly has nothing to do with any file or symbol the change
   touches; if unsure, ask the user. Never stash or check out in the user's tree to compare. One that
   names a changed symbol, or a consumer of one (an untouched caller included), is the change's own and
   the loop's to fix like any finding. Failures in Setup 3's unrelated files are reported, not fixed.

## Each round (N = 1, 2, ...; capped at 5)

First compare the changed files with the Setup list plus the files the loop has edited. A newcomer (a
note a hook wrote between rounds, someone else's edit) is classified as in Setup 3, asking if unclear;
an unrelated one is added to the description's "not part of this change" sentence, the only part of the
description that may grow.

### 1. Simplify
Run `agent-skills:simplify` on the changed code: in round 1 the changed hunks of the change (not the
untouched code around them, and never the unrelated files); in later rounds only the lines the previous
round's fixes changed: simplify their form, but never remove, revert or weaken what a fix added or
restored to resolve a finding. Behavior must stay identical, permissions, access-control and visibility logic
included; record any edit there in the ledger for the report (item 4). The prep worker does this itself, with no
further subagents. Do not run tests after each simplification; Step 2 checks the result. If nothing needs
simplifying, say so and move on.

### 2. Check
Run fast static checks over everything the change and the loop's edits touch, dependents included:
lint and typecheck (in shapes-platform, on node 22, `NX_BASE=<BASE> pnpm lint:affected` and
`NX_BASE=<BASE> pnpm typecheck:affected`, with `<BASE>` the literal SHA from the ledger). No tests, no
`npm run dev:test`, no image builds. Fix every failure before reviewing, except pre-existing ones
(Setup 5) and any in unrelated files (Setup 3): those are reported, not fixed, and never stop the loop.
A failure from the environment or tooling (missing install or link-package build, wrong node, Nx cache)
is fixed in the environment, or the user is asked; never in code. A code failure you cannot fix stops
the loop.

### 3. Deep review
Run the `deep-review` skill, Steps 1-4, on a **fresh snapshot of the whole change** against the fixed
`BASE_SHA`, with the Setup intent and description. Tell the user a review round is running; a large diff
takes a while. Never hand the reviewer the ledger or earlier findings, because that anchors it.

The reviewer is **Astra 6.2** by default: Codex model `gpt-6.2-astra` through the codex-bridge MCP,
instead of deep-review's Opus subagent. If the user named another reviewer for this run (`opus`,
`fable`, another Codex slug), use that one every round.
- **Astra (Claude Code)**: check `codex_status` once, at round 1. Then one `codex_start` per round:
  `model: gpt-6.2-astra`, `effort: high`, `sandbox: read-only`, `cwd` the repo root, and the prompt
  deep-review Step 3 fills from `references/reviewer-prompt.md` (snapshot SHA as `{HEAD_SHA}`). Poll
  with `codex_check` until it finishes, show the user the `codex resume <session_id>` line, and record
  the run id in the ledger. The reviewer only reads; it never edits.
- **Astra unavailable** (Codex not installed or not logged in, or the run fails twice): tell the user,
  run that round with deep-review's Opus subagent (one `Agent` call, `general-purpose`, `model: opus`,
  `effort: high`), and note the swap in the ledger for the report (item 2).
- **Codex session**: review in this session per deep-review's Codex rule. This session already knows
  the earlier findings and wrote the fixes, so read the diff as if new and judge each line against the
  code, not against the ledger.

### 4. Decide
The fix worker checks every finding with confidence >= 50 against the code (deep-review Step 5:
confirmed / partly / wrong), adds it to the ledger and fixes it (Step 5). Hand it the review report
as written. The conductor then reads the worker's verdicts and makes the calls below. A finding in an
unrelated file (Setup 3) is reported only.
- **Blocking** = confirmed or partly-confirmed Critical/Important anywhere else, including unchanged
  files the change breaks (a caller, a consumer of a changed helper).
- **Nit** = confirmed or partly-confirmed Minor. Nits are fixed but never cause another round.
- **Article 9**: a finding that touches permissions, access control or visibility rules is fixed like
  any other, at its own severity. Never silently: record it in the ledger so the report lists it for
  human review (item 4).
- **Needs a decision**: a blocking finding that cannot or should not be fixed in place (it needs a
  product decision, an infra apply, or work outside this task). The fix worker leaves it unfixed and
  returns it. The conductor asks the user and records the answer. If the answer calls for a code change,
  `SendMessage` the same fix worker with the answer, and the finding counts as blocking (reviewed next round, or listed as not re-reviewed after
  the last round). Otherwise stop counting it as blocking.
- **Stuck**: a blocking finding that comes back after two fix attempts in earlier rounds becomes a
  needs-a-decision item (above); the rest of the round carries on.
- **No blocking findings left** (needs-a-decision items resolved without a code change aside): fix the nits
  (Step 5), then stop and go to Final verification. This is the last round; the nit fixes are not re-reviewed.
- **Round 5** with blocking findings: ask the user whether to run more rounds. Yes: continue, and ask
  again every five rounds. No: fix everything, then stop and go to Final verification; these fixes are
  not re-reviewed, and the report says so (item 3).

### 5. Fix
The fix worker fixes every confirmed or partly-confirmed finding, blocking and nit, each with the
smallest change that resolves it. Record any fix
that touches permissions, access control or visibility, from this step, Check or Final verification, in
the ledger for item 4. No optional extras from the reviewer's Recommendations, no drive-by refactors.
If blocking findings were fixed and Step 4 did not decide to stop, round N+1 follows, with a new prep
worker whose Simplify and Check cover these fixes before they are reviewed.

## Stop conditions

- **Clean**: a review with no blocking findings; its nits are fixed and no needs-a-decision item is
  open.
- **Clean with user-deferred items**: the same, but the user resolved a needs-a-decision item without
  a code change.
- **Round cap**: the user chose to stop at the cap; the last blocking findings are fixed but not
  re-reviewed.
- **Check failed**: a new lint or typecheck failure the loop could not fix.
- **Review incomplete**: the review could not finish, after the Astra-to-Opus swap in Step 3. Report the loop as incomplete, and never fall back
  to squad-review or a hand review.

## Final verification

After any stop except "review incomplete", run the checks once more on the final tree: lint, typecheck
and, for compiled consumers, build. In shapes-platform, on node 22, with `<BASE>` the literal SHA from
the ledger:
`NX_BASE=<BASE> pnpm lint:affected`, `NX_BASE=<BASE> pnpm typecheck:affected` and
`NX_BASE=<BASE> pnpm build:affected --exclude=shapes-agent` (the exclude only on build: it skips the
image build, not the agent's lint and typecheck). No image
builds and no tests unless the user asked for them; list the test suites that cover the touched code as
not run, so the user can run them. After a "check failed" stop, only run and report. Otherwise a
failure the change caused (not a pre-existing one) is fixed once, with the smallest change, and the
checks re-run; that fix is listed as not re-reviewed (item 3).

## Final report

1. Outcome: clean / clean with user-deferred items / round cap / check failed / incomplete, and how
   many rounds ran.
2. Per round, in one short block each: the reviewer that ran (Astra 6.2, or the swap and why), what simplify changed, the finding counts by severity, what was
   fixed (file:line) and what was dismissed and why.
3. Edits made after the last completed review, not re-reviewed: the final nit fixes, round-5 fixes,
   final-verification fixes, or the fixes and simplify edits left behind by a check-failed or incomplete
   stop. One line each with file:line.
4. Needs human review (Article 9): every file in the change that touches permissions, access control or
   visibility (from the ledger), and every finding, fix and simplify edit there (file:line), each with
   the test suite that covers it or "no covering suite".
5. User decisions: the needs-a-decision items, each with the user's answer and whether it was fixed.
6. Findings in unrelated files, unfixed.
7. Final verification results, failures included with their output, and the checks and test suites not
   run. Say that only affected checks ran; the full root checks are left to CI or the user.
8. Ready to merge: "yes, pending the listed test suites and the full root checks" only when the
   outcome is clean or clean with user-deferred items and verification passed (pre-existing failures
   listed, not counted); otherwise no, saying what is left. When item 4 lists anything, the yes reads
   "yes, after human review of these items, pending the listed test suites and the full root checks".
   With user-deferred items, the yes also names them and their severities as open (item 5). Where the
   repo says "verify before you claim done" with full root checks, say the work is not done
   until they run. If PRs are stacked above this branch, say they still need these fixes carried up.

## Never

- Commit or push, unless the user asks.
- Run `squad-review` or `agent-skills:code-review`, or write a code-review attestation (deep-review's rules
  apply).
- Bypass a git hook.
- Loop past five rounds without the user saying so.
