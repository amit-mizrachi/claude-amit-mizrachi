# <FEATURE TITLE> - night sprint plan

> Sequential autonomous build: one ticket per session, one after another, ONE branch, ONE PR.
> <USER> is asleep. Every session decides for itself, verifies, commits, hands off. No session
> asks a question, and no two sessions run at the same time. ASCII only, no em/en dashes.
> Written by the conductor at kickoff; a cold conductor can resume the sprint from this file
> plus LOG.md plus state/.

## Facts

| | |
|---|---|
| Repo | `<REPO_PATH>` (`<REPO_SLUG>`) |
| Base | `origin/<default>` at `<sha>` |
| Branch | `<type>/<slug>` - the ONLY branch |
| Worktree | `<WORKTREE>` - the ONLY worktree, shared by every session |
| Workspace | `<WS>` |
| Toolchain | `<env setup, e.g. source ~/.nvm/nvm.sh && nvm use 22>` |
| Verify | `<VERIFY>` - the full check, tests included, as CI runs it. It is NEVER run locally, by any session: PR CI runs it, and the async `CI` ticket fixes what is red while nothing waits for it. Recorded so the `CI` ticket knows which lanes CI runs |
| Format / CI parity | `<FORMAT_CHECK>` - the formatter or lint gate CI runs that `Verify` does not. Every session runs this (plus a typecheck or compile if the repo has one) instead of the test suite; FIX-FINAL and FIX-TEST may add a few targeted test files. Local green is not CI green, and that gap has turned a green report into a red PR |
| Permission mode | `<auto - the default; only something else if the user asked for it>` |
| Model / context window | `<MODEL, e.g. opus[1m]>` / `<1000000 | 200000>` - every session the sprint launches starts on this model (`--settings`), and the window is pinned because it cannot be read off a transcript. Compaction at `<AUTOCOMPACT_PCT>`%. The session the user invoked the skill in keeps its own settings and measures its own window |
| Warn at | `<20>`% of the window USED - the session is nudged to start nothing new |
| Relay at | `<25>`% of the window USED - the session hands its tag to a fresh one, below the compaction line so it still holds what the handoff writes down |
| Ceiling | `<28>`% used - the relay is held until a session has produced work, but never past this; it sits below `<AUTOCOMPACT_PCT>`%, where compaction is only the backstop |
| Review cadence | `<final only | checkpoints after T<NN>, T<NN>, plus final>` - and why. Each review is a FIND step and a FIX step |
| Reviewers | the roster in `<WS>/REVIEWERS.md`: `<R1 engine/model/effort/skill, R2 ...>`, from `<the source line and file, or "default">`. Default: one `deep-review` on Opus at high effort. Every row runs at once in each FIND step, fed the scope's tickets verbatim. No lanes, no squad, no fallback |
| Test session | `<walk | none | evals | custom: <cmd>>` - `walk` unless the invocation or a `night-sprint test:` line says otherwise |
| Dev env | `<cloud-box | local-stack | none | path to an env doc>` - from `<the invocation | the instruction-file line and file | the default for this repo>`; preflight `<passed | failed -> fell back to ...>`. Serves `<branch(es)>`. Not covered: `<repos or parts the env cannot run, or none>`. The TEST session follows `<WS>/dev-env.md` |
| How to boot the stack | `<the dev-environment skill name and/or the exact boot command>` - only for `local-stack` (and as the `cloud-box` fallback); the TEST session reads it from here |
| Stacks already up | `<none | name, health URL, the tree it serves, log, stop command, which workspace started it>` - found at kickoff (`keep-stack.sh list` here and in an earlier sprint's workspace, or a stack the user left running). Every session REUSES it: pull in place, hot reload, restart one service at most. Which services do not hot-reload: `<list>` |
{{#MULTI_REPO}}

## 0. Repos - this sprint ends with one branch and one PR per repo

The Repo, Base, Branch, Worktree, Toolchain, Verify and Format rows above are per repo here: each repo's are in `<WS>/REPOS.md` and `<WS>/repos/<key>.env`. Every tag that works in a repo names it in `state/<TAG>.repo`. A tag with none (TEST, FIX-TEST) starts in the first repo's worktree and reaches the others through REPOS.md.

| Key | Tickets | Merge order | Why that order |
|---|---|---|---|
| <key> | <T01, T04, ...> | <1> | <what the other repos need from it live> |

**Cross-repo edges** - every "Blocked by" that crosses repos, and the contract it carries:

- <T<NN> (<key>) needs T<NN> (<key>): the API, schema, event or package it builds against>

**Merge order.** <The order a human merges and deploys the PRs, read off the cross-repo edges. If the edges form a cycle between repos, say how each PR stays safe to merge alone - an additive contract, a flag - and log that call under `Decided without asking`.>

**Every PR body carries these sections** after its own summary. The conductor writes them as it opens each draft PR; `FIX-FINAL-<key>` (or `REVIEW-FINAL-<key>` on the SKIP route) brings them up to date at the end:

1. `## Part of a multi-repo change` - one line per repo: its PR link (or "no PR - nothing landed") and what that repo's part does. Every sibling, never only some.
2. `## Merge order` - the order above, this PR's place in it, and what breaks if it merges out of order.
3. `## Manual steps after merge` - this repo's steps that pass both tests of section 5a (blocks with `REPO: <key>` or `all`), in the order a human does them, paste-ready. None: "None for this repo". Always last: merge the PRs in the order above, and deploy - <USER>'s, always.
{{/MULTI_REPO}}

## 1. Goal

<What the user gets when this sprint lands, in their words. The concrete thing they should be
able to do in the morning that they cannot do tonight. Plus any decision made at kickoff that
the tickets assume - so no session re-litigates it at 3am.>

## 2. Out of scope

<What this sprint deliberately does not do. Prevents a session at 4am from expanding the work
because a ticket looked incomplete on its own.>

## 3. Tickets (in dependency order - this IS the execution order)

Frozen copies live in `<WS>/tickets/`.
{{^BLITZ}}
Blockers are already satisfied by position: ticket NN may assume every ticket before it has
landed on the branch.
{{/BLITZ}}
{{#BLITZ}}
**This is a BLITZ sprint.** Tickets do NOT run in this order: each one is queued
(`state/T<NN>.queued`) with its real blockers in `state/T<NN>.after`, and `schedule.sh` starts
every ticket whose blockers have landed, up to the `MAX_PARALLEL` cap (default 3) at a time. Each ticket builds in
its own worktree on `<BRANCH>--T<NN>` and reaches `<BRANCH>` only through `land.sh`. A ticket
may assume exactly the tickets in its "Blocked by" column have landed - nothing else.
{{/BLITZ}}

| Tag | Ticket | Delivers | Blocked by | Then |
|---|---|---|---|---|
| T01 | `01-<slug>.md` | <end-to-end behaviour this makes work> | none | T02 |
| T02 | `02-<slug>.md` | <...> | T01 | T03 |
| T03 | `03-<slug>.md` | <...> | T02 | T04 |
| REVIEW-C1 | - | ASYNC checkpoint review of T01-T03 with one deep-review run, in a read-only snapshot worktree while T04 builds: findings into `state/REVIEW-C1.findings.md` plus one consolidated PR comment. Writes no code and launches no fixer. Queued, waits on T03 | T03 | nothing |
| ... | | | | |
| T<NN> | `<NN>-<slug>.md` | <...> | T<NN-1> | nothing (REVIEW-FINAL is queued) |
| REVIEW-FINAL | - | carries every still-true checkpoint finding forward into one manifest, then one deep-review run over the whole PR, the ticket-by-ticket acceptance re-read, and the setup sweep. Writes no code. Queued, waits on the last ticket(s) and every checkpoint review | all of them | FIX-FINAL |
| FIX-FINAL | - | fixes the whole night's manifest and every external comment at once, brings the PR description up to date, and takes the PR out of draft (`gh pr ready`). Never waits for CI and never reads it | REVIEW-FINAL | TEST, or end if no test session |
| CI | - | ASYNC (`state/CI.async`): queued, `.waits` = FIX-FINAL, in its own snapshot tree. Loops on the required checks at the pushed head, fixes and pushes what is red (three passes at most), writes `state/ACCEPTANCE.verdict`, posts one PR comment. Runs beside TEST; nothing waits for it, and the runner closes it when it ends | FIX-FINAL (soft wait) | nothing |
| TEST | - | <the chosen test mode>; writes `state/GOLDEN.verdict` | FIX-FINAL | FIX-TEST if an in-scope step failed, else end |
| FIX-TEST | - | one bounded repair pass over `state/TEST.findings.md`, then re-runs the affected golden-path steps. Queues CI2 if it pushed. Only rendered when a test session was chosen | TEST | end |
| CI2 | - | ASYNC, like CI, over the head FIX-TEST pushed. Rendered at kickoff, `.waits` = FIX-TEST CI, queued only by FIX-TEST | FIX-TEST, CI (soft waits) | nothing |
| RETRO | - | ASYNC, last, unless `retro: none`: runs `/amit-mizrachi:retro` over the whole night, applies the High and Medium environment fixes as extra commits on this PR while it is open (else on an open retro PR, else a new draft PR off the base), proposes the rest in `state/RETRO.md`. `.waits` = FIX-FINAL CI (+ TEST); TEST adds FIX-TEST and FIX-TEST adds CI2 when they run | everything above (soft waits) | nothing |
{{#MULTI_REPO}}

**Multi-repo:** add a `Repo` column after `Tag`. Each repo gets its own tail in place of the shared rows above: `REVIEW-C<n>-<key>`, `REVIEW-FINAL-<key>`, `FIX-FINAL-<key>`, and the async `CI-<key>`. Every `REVIEW-FINAL-<key>` waits on every ticket of every repo, so it reads the finished other side of each contract. `TEST`, when chosen, is queued to wait on every `FIX-FINAL-<key>`, never on a CI tag; `FIX-TEST` ends the blocking chain and queues `CI2-<key>` only for the repos it pushed to.
{{/MULTI_REPO}}

## 4. Acceptance - the golden path the tester walks

<The numbered end-to-end steps that prove the feature works, authored HERE at kickoff, not
invented at 4am by the tester. Each step is something observable: a screen, a response, a
row, an eval score.>

1. <step>
2. <step>
3. <step>

## 5. Protocol (identical for every session)

{{^BLITZ}}
1. Work in `<WORKTREE>` on `<BRANCH>`. Never create a branch or worktree. Never force-push or
   merge. Rebase only your own unpushed commits, and only when a push is rejected because the
   branch moved: `git pull --rebase origin <BRANCH>`, then push again. A review finder works in the worktree named in `state/<TAG>.cwd` when
   it has one (a checkpoint snapshot), and only reads.
{{/BLITZ}}
{{#BLITZ}}
1. A ticket works in its OWN worktree, `state/<TAG>.cwd`, on `<BRANCH>--<TAG>`, and lands with
   `land.sh merge` then `land.sh publish` - never by committing to `<BRANCH>` directly. A review
   finder works in its `state/<TAG>.cwd` snapshot, or in `<WORKTREE>` for REVIEW-FINAL, and only
   reads. FIX-FINAL, TEST and FIX-TEST work in `<WORKTREE>` on `<BRANCH>`, after every ticket has
   landed. Nobody rebases, force-pushes or creates another branch.
{{/BLITZ}}
{{#MULTI_REPO}}
1a. **Several repos.** `<WORKTREE>` and `<BRANCH>` in your prompt are your tag's repo's
   (`state/<TAG>.repo`, listed in `<WS>/REPOS.md`). Read another repo's worktree only to learn a
   contract; never edit, commit or run anything there. Push with `git push origin HEAD:<branch>`.
   Every manual-step block starts with `REPO: <key | all>`.
{{/MULTI_REPO}}
2. Implement only your own tag's scope. **The full suite never runs locally** - PR CI runs it,
   and the async `CI` ticket fixes what is red. Run the static checks (format / lint, typecheck or
   compile) before each commit; FIX-FINAL and FIX-TEST may add a few targeted test files for
   their own fixes, never the suite. Never `--no-verify`.
3. Final commit body carries `SIGNAL: <TAG>-DONE` or `SIGNAL: <TAG>-BLOCKED: <reason>`. Push.
4. Write `state/<TAG>.summary` (one line, what you did), then `state/<TAG>.status`
   (`DONE` / `BLOCKED: <reason>`) LAST - the status is what releases the next session.
5. Write `state/<TAG>.next` - your successor's tag, or empty - BEFORE the status file. Then
   `bash <WS>/advance.sh <WS> <TAG>` exactly once. That script is the ONLY thing that decides
   what runs next: it reads the pair, claims the tag atomically, and is a harmless no-op if
   the watcher got there first. Two different things deciding the next tag off two different
   files is what once launched a fixer before its finder had decided there was anything to fix.
6. If BLOCKED: push what you have, write the status, and still run `advance.sh` - it will
   correctly launch nothing and record the blocker. The conductor decides what happens next.
7. The moment you hit something only a human can do - a key to paste, a unit to apply, an app
   to register, a flag to switch - append a `STEP / WHY / WHERE / VALUE / LANDS / SECRET /
   BLOCKING` block to `state/<TAG>.manual`. Do not attempt it. See section 8.

## 5a. Manual steps - what the night cannot do for the user

Some of this feature is not code: a secret gets pasted, a terraform unit gets applied, a
third-party app gets registered. Those are <USER>'s by definition and no unattended session
attempts them. But a sprint that lands green and leaves them unnamed ships something nobody can
turn on, so every session records what it meets, as it meets it, in `state/<TAG>.manual`:

    STEP:     <one line: what a human must do>
    WHY:      <what breaks without it - the concrete failure>
    WHERE:    <the URL, dashboard path or command, as concretely as it is known>
    VALUE:    <ENV_VAR_NAME, or "none" for a pure action>
    LANDS:    <.env | github secret | terraform var | a service | nowhere>
    SECRET:   <yes|no>
    BLOCKING: <yes = the feature does not work at all without it | no>

Be concrete about WHERE, and never invent a menu path nobody walked. Never write a real secret
value into that file, a commit, a summary, or the PR.

**A block must pass BOTH tests.** (1) REQUIRED: the shipped feature does not work until this
happens. (2) HUMAN-ONLY: no agent could have done it - it needs a credential no agent holds, a
console no agent can reach, a human approval, or it is a production mutation policy puts on a
person. A key the deployed feature needs passes both. A `.env.local` somebody fills to run the
app on their laptop fails the first, as does drift already broken on the base ref and a judgement
call <USER> may want to reverse. Anything an agent could simply have done - adding a var to
`.env.example`, wiring a config key, updating a runbook - fails the second: the session that
found it either does it, or writes one line to `state/FOLLOWUPS.md` for the morning report to
turn into a ticket.

**An apply the shipped code needs is planned as an ORDER, not a step.** Before you write "apply
unit X before merge" into a ticket, read the repo's apply rules (who applies, and from which
ref) and its deploy-order note. A repo that applies only from fresh `main` cannot apply a
resource that exists only on the sprint branch. A service that reads config once at boot breaks
until a restart when the resource arrives later. Then the infra is its own PR, merged and applied
first: name it here, and keep the sprint PR's merge blocked on it.

Known from kickoff, before a single session runs:

- <anything the conductor already knows will need the user - a key, an apply, a flag>

## 5b. The setup verdict

`REVIEW-FINAL` sweeps the branch diff for setup (new env reads, new `secrets.*` in workflows,
new infra units, new migrations, new third-party integrations), checks what is already
configured, applies both tests above, and writes `state/SETUP.verdict` - `NEEDED` or `NONE`. It
does that sweep because it already has the whole diff loaded for the review, so it is nearly
free there. If a test session runs, it settles the verdict last, because it is the only session
that tries to run the thing.

`NONE` means the morning report states "nothing to set up" as a finding, naming what was swept.

## 6. CONTEXT RELAY - you manage your own window, and a ticket may take more than one session

A context window is smaller than some tickets, and a session that pushes on until it is full does
not stop cleanly. So no session runs itself to the end of its window: it hands its tag to a fresh
one early, while it still has most of a window left to explain itself. `T03` becomes
`T03 -> T03c2 -> T03c3`: one ticket, several sessions, still strictly one at a time. That is the
intended shape of this sprint, not a sign a ticket went wrong.

**Every session manages its own window, and nothing else can.** No script hands a ticket on from
outside. A hook (`context-nudge.sh`) tells a session once at each line that it has passed it; the
session does the rest. A session that does not measure itself runs until the harness auto-compacts it and loses
the reasoning that mattered. So the handoff is the session's own job, and the same job for every
role including the conductor.

Measure with `bash <WS>/context-used.sh --self <CONTEXT_WINDOW>`. **The number counts UP** - 0 is a
fresh session, 100 is a full one, exactly as `/context` reports it. Measure after each commit,
after any fan-out returns, after any noisy build or search, before opening a group of unread files,
before starting the next acceptance criterion, and whenever you cannot remember the last check.

| Rung | Reading | The session does |
|---|---|---|
| Narrow | `<WARN_AT_USED>`% used | Starts nothing new. Finishes what it is on, stops widening its reading, opens no new front |
| Hand off | `<RELAY_AT_USED>`% used | Consolidates and hands its tag to a fresh session, per the steps below |

Two guards keep the early handoff from becoming waste, and both are the session's to apply. A
session **one command from green finishes instead of handing off**. And a session that **has not
changed a single file does not hand off at all** - its successor would start exactly where it did,
minus the reading, which is how a ticket loops all night without being built. Past
`<CEILING_USED>`% used that second guard expires: hand off anyway and say in the continuation
prompt that the ticket was bigger than the plan thought. With no file changed there is nothing to
commit, so that relay skips step 1 below, carries its reading (files read, the approach chosen, the
first file to change) in the continuation prompt instead, and starts its summary with
`CEILING RELAY, nothing committed:`.

Claude Code compacts every session the sprint launches at `<AUTOCOMPACT_PCT>`% used. Both rungs and the ceiling
sit below that line on purpose: compaction is only the backstop for a session that missed its
check, and a session that compacts before it hands off has lost the reasoning its continuation
prompt was meant to carry.

The conductor does not drive any of this. `watch.sh` reads the same number only to raise
`OVERDUE` when a session is far past its own line and still has not handed off - a report for the
morning, not a lever. Nothing external interrupts a working session.

At `<RELAY_AT_USED>`% used, the session:

1. commits and pushes what it has - WIP with `SIGNAL: <TAG>-RELAYED` in the body if not green;
   never stashes and never reverts;
2. fills `<WS>/continuation-prompt.md` into `<WS>/prompt-<TAG>c2.txt` - what landed, criteria
   met and not met, real static check output, files changed and next, every decision and dead end,
   and the `NEXT_TAG` to launch when the ticket is finally green. A helper script the successor
   reruns lives in `<WS>/state/` and reads `$CLAUDE_JOB_DIR` when it runs, never a literal job id:
   the successor then runs it as is. The prompt carries no command that rewrites a file in place
   (2026-12-20 TESTc20: a relay's `open(f,"w").write(open(f).read()...)` one-liner, meant to
   repoint a job id, emptied `nxt.py` and `step.sh`, and the session spent its start rebuilding
   them from transcripts);
3. writes `state/<TAG>.summary`, then `state/<TAG>.next`, then `state/<TAG>.status` =
   `RELAYED: <TAG>c2` - **`RELAYED`, never `DONE`**: the ticket is still in flight and `DONE`
   would release the next ticket;
4. writes `state/<TAG>.next` = `<TAG>c2`, then runs `bash <WS>/advance.sh <WS> <TAG>`, and
   launches nothing else.

A session that is one command from green finishes instead of relaying.

## 7. Acceptance - what "delivered" means, and what it does not

`DONE` in `state/<TAG>.status` means one session finished its work. It has never meant the branch
is acceptable: a sprint once reported all 21 stages complete over a red PR.

| What | Written by | Means |
|---|---|---|
| `state/<TAG>.status` | each session | that session finished, was blocked, or handed on |
| `state/GOLDEN.verdict` | the TEST session | the golden path above, actually walked: `PASS` / `FAIL` / `UNKNOWN` |
| `state/ACCEPTANCE.verdict` | `accept.sh`, run by the async `CI` ticket | the required CI checks at the PUSHED head sha: `PASS` / `FAIL` / `UNKNOWN`. The CI ticket is async, so the report does NOT wait for this file: it names what the file says at report time, or that CI is still running, and the conductor adds the final CI line when the CI ticket ends |

{{#MULTI_REPO}}
Multi-repo: `state/ACCEPTANCE-<key>.verdict` and `state/SETUP-<key>.verdict` are one file per repo;
`GOLDEN.verdict` stays one file, because the golden path crosses every repo.

{{/MULTI_REPO}}
The morning report's headline verdict comes from the ticket outcomes and `GOLDEN.verdict`, then
names the CI state at report time without waiting for it. A sprint whose every stage said DONE while the
golden path FAILS did not deliver, and the report says so in its first line.

## 8. The conductor, and the runner that does the routine

The conductor writes no product code. It starts `watch.sh` detached (`runner.sh start`), listens
to it through a Monitor on `runner.sh follow` that it re-arms at every 30-minute expiry, and then
handles only what a script cannot. The runner does not die with the conductor or its Monitor.

**`watch.sh` does the routine itself**: it advances the chain through `advance.sh` on every
terminal status, revives dead and stalled sessions through `revive.sh`, and pauses the whole
sprint when the account runs out of capacity, resuming when the limit resets. All of it lands
in `state/EVENTS.log`, timestamped, which is the ledger the morning report is built from.

**It escalates only these**, and each is a judgement:

| Event | The conductor's job |
|---|---|
| `BLOCKED <tag> <reason>` | record it, skip the tickets that depend on it, carry on with the rest |
| `DUP <tag> <ids>` | two agents in one worktree - drop everything and settle it first |
| `AUTH <tag>` / `AUTH-PAUSE` | the sprint is stopped until a human re-authenticates. Report the two-step recovery: `claude /login`, then `revive.sh <WS> <tag> auth-retry`. The tag keeps no terminal status - the work is fine, only the login is not |
| `BUDGET <tag> <class> retry-at <hh:mm>` | nothing to do, but the morning report must explain the gap |
| `BUDGET-EXHAUSTED <tag>` | capacity never returned; report what did and did not land |
| `NEEDS-PR` | open the draft PR - writing a PR body is not a script's job |
| `REVIVE-REFUSED <tag>` | read `state/EVENTS.log` and decide |
| `ON-BATTERY` | tell the user to plug in and open the lid; log it |
| `CHAIN-DONE async=<tags>` | every blocking tag has ended and only async tags (the CI ticket) still run. Write the morning report NOW, with the CI state as it stands; keep the Monitor armed |
| `SWEEP 0 ... all-sessions-terminal` | the watcher exited. Work left? Re-arm it. Sprint over? If the report is already written (CHAIN-DONE), add the final CI line from `state/CI.summary`; otherwise write the report |
| `SWEEP <n> tags=...` | a heartbeat, and only after a full hour of silence. Nothing to do |

**It never interrupts a session that is working.** There is no mechanism for it and the sprint
does not want one: a live session owns its own window and its own handoff. The conductor acts
only on sessions that are already gone and on tags that never started.

It holds itself to the same two rungs as everyone else, measured with
`bash <WS>/context-used.sh --self <CONTEXT_WINDOW>` at every event it does receive (the session
the user invoked the skill in is the one exception: it runs on the user's own model and measures
against that model's window, as SKILL.md says): at `<WARN_AT_USED>`% used it stops taking on
anything beyond watching, and at `<RELAY_AT_USED>`% used it flushes `LOG.md` and `/next-prompt`s
a fresh conductor, passing `--settings` the JSON `bash <WS>/agents.sh settings` prints and
`--permission-mode` the mode in `<WS>/PERMISSION_MODE`, so the successor runs on the sprint's
model, compaction line and permission mode. Never merges and never
deploys - those are <USER>'s.
