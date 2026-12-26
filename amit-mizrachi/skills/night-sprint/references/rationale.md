# Night sprint - why the rules are the rules

**This file is for whoever changes the skill. It is deliberately NOT loaded at runtime.**

`SKILL.md` and the prompt templates are read by sessions, and every word in them is context a
session pays for. So they carry rules and procedures. The incidents that produced those rules
live here, where they cost nothing until somebody is deciding whether a rule can go.

Read this before deleting or relaxing anything. Most of these rules look like over-engineering
right up to the night they save.

---

## The 2026-09-19 audit, and what came out of it

Two completed workflows were measured end to end, deduplicated by `(message.id, requestId)`
across streaming records and inherited resumed-session history, with nested agents counted once.

| Run | Overnight tokens | Wall clock | ccusage estimate |
|---|---:|---|---:|
| `external-mcp-bugfix`, 7 stacked PRs, 21 tags | 410,471,400 | 10h38m | $297.42 |
| `studio-local-deploy` | 184,368,186 | ~4h18m | $158.86 |

Where the larger run's tokens went:

| Stage | Tokens | Share |
|---|---:|---:|
| Seven implementations | 132,500,690 | 32.1% |
| Seven reviews, incl. nested reviewers and one revival | 138,679,348 | 33.6% |
| Seven review-fix sessions | 103,029,691 | 25.0% |
| Conductor | 38,237,928 | 9.3% |

96.7% of the volume was cache reads - repeated context processing, not newly generated text.
That is not the same as 96.7% waste, and it is not the same as 96.7% of cost. **Review plus fixes
was 58.6% of tokens**, which is the pool worth optimising, not a claim that all of it was wasted.

Six changes came out of it, in the order they were worth doing. Each one maps to code:

1. **Classify failures before recovering from them** - `classify-error.sh`, and the quota branch
   in `revive.sh`.
2. **Select review lanes by risk** - the lane table in `review-find-prompt.md`.
3. **Stop paying for a fresh window to fix small things** - `handback.sh`.
4. **Let a script own the routine** - `advance.sh`, and `watch.sh` as a runner.
5. **Render prompts instead of writing them** - `render.sh` and `facts.env`.
6. **Make verification decide completion** - `accept.sh`, `ACCEPTANCE.verdict`, `GOLDEN.verdict`.

Two things the audit explicitly said **not** to change, and they were not changed:

- **The 20 / 30 / 60 context ladder stays as it is.** Neither completed run showed a single
  compaction or a context-triggered relay. Their extra sessions were reviews, fixes and
  revivals. The ladder is worth simplifying one day, but it was **not** a demonstrated cause of
  either run's cost, and replacing one arbitrary percentage with another arbitrary percentage
  without measuring is not an improvement. Test a new threshold before choosing it.
- **Independent review stays.** It caught a UTF-16-versus-UTF-8 byte-budget bug and a new
  20-second deadline that violated an existing 25/30-second ordering. Both were real. The
  expensive part was never the reviewing, it was running six lanes on every tip.

A 25-40% reduction in total token volume is the **experiment target** here, not a measured
saving. The improvements overlap, and much of the review pool was useful work.

---

## Failure recovery

### The spending cap that looked like a permission problem

Two review conversations in `external-mcp-bugfix` stopped on explicit organisation monthly
spend-limit errors:

| Stage | Last error to continuation (UTC) | Gap |
|---|---|---:|
| REVIEW-01 | Sep 18 19:03:49 -> 20:36:09 | 1h32m20s |
| REVIEW-04 | Sep 18 23:40:24 -> Sep 19 01:40:23 | 1h59m58s |

**3h32m together, about a third of the overnight elapsed time.** The operational log recorded
REVIEW-04 as a one-hour permission stall. The raw transcript says two hours and a spending limit.
The recovery misclassified it, and the reviver spent its resume ladder against a wall no retry
could climb.

The root cause was that both `watch.sh` and `revive.sh` sniffed the transcript with
`grep -q isApiErrorMessage`, which answers "was there an error" and not "which kind". A dropped
socket and a spending cap produced the same `api-error` verdict and the same response.

Hence `classify-error.sh`: one classifier, two callers, and the class is named. The strings it
matches are the harness's own, taken from real transcripts on this machine:

    476  API Error: Connection closed mid-response. The response above may be incomplete.
    102  API Error: Unable to connect to API (ENOTFOUND)
     52  You've hit your session limit - resets 4:20pm (Asia/Jerusalem)
     47  API Error: Response stalled mid-stream. The response above may be incomplete.
     42  You've hit your org's monthly spend limit - run /usage-credits to raise it, ...
     20  API Error: 529 Overloaded. ...
     14  Not logged in - Please run /login
      2  Your organization has disabled Claude subscription access for Claude Code - ...
      1  Please run /login - API Error: 401 OAuth access token has expired. ...

Three design points fall straight out of that list:

- **The session limit names its own reset time.** That is the most useful thing in the whole
  list: the sprint can wait exactly as long as the limit lasts instead of guessing or giving up.
  `classify-error.sh` parses it against the error's own timestamp, so the answer is still right
  when something reads the file hours later.
- **The org spend cap names no reset time**, because a human has to raise it. There is no probe
  cheaper than the work itself, so the backoff is 20 / 40 / 60 minutes and the next resume IS
  the probe. Eight waits is most of a night; past that, say so plainly.
- **Auth failures must never reach the ladder.** Retrying a logged-out CLI cannot succeed, and
  every attempt is one more refused request.

**Nothing sleeps.** A reviver that blocked for two hours would take the monitor loop down with
it. It parks the tag in `state/PAUSED` with a retry time and exits; the poll interval is the
wait. A two-hour outage therefore costs one file read per poll and no context at all.

**And nothing new launches while paused.** `launch.sh` and `advance.sh` both refuse. Starting a
fresh session against a cap that is already refusing requests does not get the work done; it
spends one more refused request and leaves a dead tag for the reviver to clean up.

### Two local repairs that never reached the skill

The audit found both, and their real lesson is the second sentence of each.

- **`revive.sh:201` read `${ACTIVE_WITHIN_MIN}`, a name defined nowhere** - the variable is
  `ACTIVE_STALL_MIN`. Under `set -u` that branch aborted instead of refusing, which means the one
  guard standing between the sprint and two agents in one worktree failed open. One sprint
  patched it in its own workspace copy and the fix never came back to the skill, so it kept
  shipping. `tests/run.sh` now asserts no script reads a name nothing defines.
- **`claude agents --json --all --cwd "$WT"` has been observed returning `[]`** for a worktree
  whose sessions are demonstrably running under exactly that cwd. Every caller drew the same
  wrong conclusion - no rows, so the session is gone - and the watcher reported healthy sessions
  as DIED. `agents.sh` now asks with the filter and falls back to the unfiltered list when the
  answer is empty. The filter is an optimisation; it is not allowed to be the source of truth.

Anything patched in a workspace copy at 3am is a fix the skill does not have. The workspace
copies exist so that editing the skill cannot change a running sprint - which is correct, and
which also means every local repair has to be walked back upstream deliberately.

---

## Review

### Why six lanes became "correctness, plus what the diff earns"

Seven tickets launched **44 specialist invocations** - seven each of six standard review roles,
plus two extras. `review-find-prompt.md` required all six, every time.

The seven reviews posted 58 findings: 23 LOW, 24 MEDIUM, 10 HIGH, one BLOCKER, with 36 more
rejected and 26 deferred in triage. That is substantial work, and LOW does not automatically mean
useless. But six lanes on a two-file diff is five reviewers reading the same code to report
nothing.

Two honest caveats, both worth keeping in mind before claiming a saving:

- Reviewing each stacked PR's tip before creating the next branch was correct here, and it was
  the user's explicit request. The expensive choice was the lane count, not the cadence.
- **Going from six lanes to two cuts specialist invocations by two thirds, NOT total tokens by
  two thirds.** Several of those reviewers already ran Sonnet. Measure across the whole run.

### Why the lanes went entirely, for one deep-review reviewer (1.21.0)

Picking lanes by risk fixed the invocation count, not the quality. In October 2026 six
squad-reviewed commits were replayed at their exact heads, each through one blind Opus reviewer
at high effort, and a separate judge rated every real issue from both: the single reviewer found
3 Highs to the squad's 1, 17 High + Medium to 10, and 93% of what it reported was real against
46%. It also caught a bug that had escaped the squad to the PR reviewer. The squad won only on
Low and Nit cleanups. The owner moved every review, in Claude and in Codex, to `deep-review`;
the sprint's finders followed. The details are in the deep-review skill's `references/sources.md`.

Two things changed with it:

- **The finder still triages.** deep-review reports every issue at confidence 50 or more, on
  purpose (a reproduced crash scored 55). The finder opens the code for each one before it
  queues a fix, so the wider band costs triage time, not 3am fixer time.
- **The runner learned to see subagents.** One reviewer on a whole-night diff is one long
  `Agent` call: a median of 9.4 minutes, about 34 for 334 files. During that call the finder's own
  transcript does not move, and `watch.sh` and `revive.sh` read only that file, so at 25 minutes
  the runner would have revived a review that was working. `transcript_last_write` in `agents.sh`
  now takes the newest write across `<sid>.jsonl` and `<sid>/subagents/*.jsonl`.

The fixer still never reviews, although deep-review's own Step 5 says to review a fix diff.
That is a known gap: `FIX-FINAL`'s commits reach the PR reviewed only by CI. Closing it means a
review tag right after `FIX-FINAL`, not a review inside the fixer's window.

### Why FIND and FIX are separate, and why the fixer may be the implementer

Consolidating several specialist reports is the most expensive single act in a night sprint: it
pulls every review plus the whole diff into one window. A session that did that and then fixed
code spent its window twice over, and the reviews were the sessions that hit the handoff line
most often - **mid-triage, which loses the triage**, the most valuable thing the session had
produced. Splitting turns the expensive read into a durable artefact. The findings then cost the
fixer almost nothing to load, and the fixer starts with a clean window for the only part that
needs one.

That argument justifies separating the two steps. It does **not** justify a brand-new heavyweight
session for every fix set, which is what the skill used to require. Seven fix sessions consumed
**103.0M tokens, roughly a quarter of the run**, including legitimate fixes and CI work - and a
good deal of re-reading code the previous session had just written. For five findings in files an
implementer had open twenty minutes ago, a fresh window is the most expensive possible way to
make the change.

Hence `handback.sh`, and hence its three refusals: the implementer's window is past the relay
line, its conversation is gone, or the session is somehow still running. The caller falls back to
a fresh fixer, and does not argue with it.

### Why the manifest is local

The old flow posted every internal finding to GitHub as inline comments and then started a
session whose job was to invoke a general review-addressing skill to read them back. Two network
round trips and a general-purpose skill, in place of reading a local file.

The PR comment still exists, because the PR is where the user and the bots look - but it is
**one** consolidated comment, with inline anchors only where the exact line is the point.

External bot, CI and human threads are genuinely different from internal findings, and the
prompts now say so explicitly. Somebody outside the sprint is waiting on those, so each gets a
reply. The general `address-review` skill's defaults conflict with this skill's treatment of the
PR author's own comments, which is why the fixer is told to use it for external threads only.

---

## Orchestration

### Why a script owns the routine

The conductor of the larger run used **38.2M tokens over 166 recorded response keys**. It
received **28 routine SWEEP heartbeats** alongside 21 DONE events and two STUCK events. Across
the sprint, **102 distinct Bash calls referenced `context-used.sh`**.

A `DONE` event whose only possible answer is a scripted `launch.sh` call is a script's job being
done by a model, with a model's context. So `watch.sh` now does the routine - advance, revive,
pause, resume - and speaks only for the things that need judgement: a real blocker, two agents on
one tag, an auth failure, a budget gap, the first PR, the end of the sprint.

The heartbeat rule follows from the same reasoning: emit one only after a full hour with nothing
else to say. A busy night is silent because the runner is handling it; a quiet night still proves
the watcher is alive.

`state/EVENTS.log` is what makes this safe. Everything the runner does is recorded, timestamped,
and costs the conductor nothing until it reads the file once at report time.

### The transition race

`review-find-prompt.md` had the finder write `DONE` and only **then** work out whether its fixer
had anything to do. `SKILL.md` had the conductor treat `DONE REVIEW-<n>` as "launch the fixer".
Two things deciding the next tag, off two different files, at two different moments.

Locks on individual tags do not help here: the danger is two *different* tags writing the same
worktree.

The fix is ordering plus a single owner. A session writes `state/<TAG>.next` **before**
`state/<TAG>.status`, and `advance.sh` is the only thing that reads the pair. Both the session
and the runner may call it, and they get the same answer because it comes from the same code.
`launch.sh`'s atomic claim remains the backstop.

Keeping the session-side call as well as the runner-side one is deliberate: it means the chain
still moves if the watcher dies, without reintroducing a second decision-maker.

### Why `RELAYED` gets its own branch in `advance.sh`

`RELAYED` read as `DONE` launches the next ticket on top of half of the previous one, with both
sessions committing to the same branch. The continuation tag wins over the wired successor,
always, and `tests/run.sh` asserts it.

---

## Prompts

`SKILL.md` was 757 lines and 10,763 words; the skill plus its references came to 27,741 words.
One kickoff then generated **22 prompts totalling 29,266 words**, plus a 2,965-word plan - mostly
re-typing the same repo path, toolchain line, verify command, branch and thresholds into each
prompt. External kickoff generated 52,030 output tokens before T01 launched; studio's generated
70,979 before its first worker.

Those are word and authoring counts, not billable token counts - the whole skill does not enter
every worker's context. What they establish is duplication at authoring and bootstrap time, and
substitution is the cheapest possible thing to automate.

So `render.sh` fills every slot from `facts.env` plus a small per-tag vars file, and **fails if a
slot is left unfilled**. That check matters as much as the substitution: an unfilled `<VERIFY>` is
a session that wakes at 3am not knowing how to check its own work.

The model still writes what is actually judgement: each ticket's scope, acceptance criteria and
gotchas, the review scope and lanes, the golden path.

For reference, fresh workers in these runs started at roughly 55-60k input-context tokens
(external) and 92-96k (studio). Those baselines include harness and repository instructions and
tool schemas, not only night-sprint - so do not read a prompt-size change straight off them.

---

## Acceptance

All 21 stages of `external-mcp-bugfix` reported completion. **PR #1408 was still red.**

Every one of those stages was telling the truth about itself: each ran the verify command, each
saw green, each wrote `DONE`. `DONE` means "this session finished its work". It has never meant
"the branch is acceptable", and a night that treats the two as the same thing ships a red PR with
a green report on top of it.

The specific mismatch is the common one: **the local check and CI did not check the same things.**
A formatter failure came back from CI and was misdiagnosed as a warning-only lint rule - twice,
in the same night (`external LOG.md:162-215`, and the red PR at `:233`).

Two template defects fed the same problem, and both are fixed:

- `test-prompt.md` let the tester mark `DONE` after failed tests and proceed to reporting.
- `review-fix-prompt.md` let the fixer run `gh pr ready` before anything tested the branch.

Hence three separate files - `<TAG>.status`, `ACCEPTANCE.verdict`, `GOLDEN.verdict` - and hence
`accept.sh` comparing local HEAD to the **pushed** head before it reads a single check result. A
green check on a commit nobody pushed proves nothing.

`FORMAT_CHECK` is a pinned fact for the same reason. A session that discovers a gate CI runs
which `VERIFY` misses should say so: that finding is worth more to the next sprint than the
ticket it was working on.

---

## The rules that predate this audit, and still hold

### Nothing interrupts a working session

There is no way to send a message into a running background session. The sprint used to pretend
otherwise: `remind.sh` and `relay.sh` ran `claude stop` and then `claude --bg --resume` with a
new instruction.

`claude stop` matches only the **short 8-character id**. Handed the full `sessionId` that
`state/<TAG>.session` holds, it prints `No job matching ...` and exits 1 **having stopped
nothing**. Both scripts discarded the message and the exit status, so the stop was a silent no-op
and the resume **forked** the conversation: the original session kept working while the watcher
was repointed at the fork, and both committed to the same branch.

It happened on three separate sprints. It was twice diagnosed and patched in one workspace only,
so it kept shipping. Both scripts were deleted, which removes the failure rather than guarding
it. `claude stop "$(cat state/<TAG>.session)"` is the exact bug: wrong id form, no check.

The trade is explicit and worth restating: **an agent you cannot steer is strictly better than
two agents in one worktree**, and the lever was never reliable anyway.

### Why a narrow rung exists at all

The expensive mistake is not running out of window, it is running out *halfway through
something*. A session that opens a new front at 22% used arrives at the handoff line holding work
nobody can pick up, and its successor inherits a half-finished thing plus a description of it.
Told at 20% to start nothing new, that same session arrives at 25% holding a completed unit, and
the handoff is a paragraph instead of an archaeology report.

### Why the handoff has a floor

At 25% used, the handoff line sits close to a session's startup cost - `PLAN.md`, the ticket,
`LOG.md`, `git log`, the two or three files whose pattern it must mirror - especially on a 200k
window. Handing off at that point gives the successor nothing but a list of files, which it then
reads again. Do that twice and the ticket never gets built. So: **if you have not changed a single
file, do not hand off.** Past `CEILING_USED` the guard expires, and the fact that it expired is
itself something the morning report should carry.

### Why every rung sits below the compaction line

Sprint sessions compact at `AUTOCOMPACT_PCT` (30% by default, passed in `--settings`). The first
cut of that pin relayed at 30% and held a no-progress session to 60%, so compaction landed on the
relay line and far below the ceiling: a session that checked its gauge a little late, or had not
changed a file yet, compacted first and lost the reasoning its handoff was meant to write down.
So the defaults are 20 / 25 / 28 against 30, `session-facts.py` refuses any set where
`WARN <= RELAY <= CEILING < AUTOCOMPACT_PCT` does not hold, and compaction is only the backstop
for a session that missed every line.

### Why the gauge counts up

It used to be `context-left.sh` and counted DOWN - percent still free - so the same two rungs read
80 and 70. That polarity is easy to get backwards and expensive when you do: a sprint configured
the wrong way round either relays every session at birth or never relays one at all. Nothing in
the sprint speaks "free" any more, and a stale caller reaching for `context-left.sh` now fails
loudly instead of silently inverting.

### Why manual steps are written per session

The reason `.manual` blocks are written per session rather than reconstructed from the diff at
the end: the diff shows a new `process.env.FOO`. It does not show that FOO's key lives behind a
dashboard toggle that T04 spent an hour finding at 02:00. That knowledge exists in one session's
window and dies with it.

---

## The review of the audit fixes, and what it caught

The change set above was itself reviewed before it landed, and eight findings came back. They are
worth recording because six of them are the same shape: **a fix that created a new coupling and
did not follow it through to the other end.**

1. **The FIX-TEST prompt was never rendered.** The tester routes an in-scope failure to a
   `FIX-TEST` tag and `launch.sh` refuses a tag with no prompt file, so the whole repair route
   ended at `launch: no prompt file`. The edit that was meant to add it to the kickoff contract
   silently matched nothing - a `replace` with no assertion on a string that had already changed.
   **Assert every mechanical edit.** An unasserted `s.replace` is a no-op waiting to be believed.
2. **`<PR>` cannot be filled at kickoff.** Both review templates carried the slot and `render.sh`
   exits 2 on an unfilled one, but the draft PR opens only after `T01` lands. The prompts now
   discover the number themselves. The test suite had not caught it because it asserted each slot
   was *known*, which is not the same as *resolvable at the moment it is needed*.
3. **A `FIX-FINAL` handback dropped the acceptance gate.** `handback.sh` builds a generic
   "fix, verify, push, advance" prompt. The rendered `FIX-FINAL` contract also runs `accept.sh`,
   takes one bounded repair pass on red, and only leaves draft on PASS. Resuming an implementer
   with the generic prompt silently discarded all of it, so a one-line final fix could end the
   sprint without anything checking CI. It now refuses any tag whose rendered prompt mentions
   `accept.sh` - a mechanical test, so it keeps holding if the gate moves to another tag.
4. **The setup gate overwrote the pending repair.** The tester set `TEST.next=FIX-TEST`, then ran
   the gate unconditionally and overwrote `TEST.next`. The repair pass was dropped at exactly the
   moment it was needed. The setup verdict now waits for a pending repair, and `FIX-TEST` owns it.
5. **A skipped recovery consumed the death that justified it.** `did_once "$tag:DIED"` marked the
   death reported *before* `do_revive` checked its five-minute cooldown. With 120-second polls, a
   resumed session that fails immediately hits the second death inside the cooldown: the revive
   was declined, the marker was spent, and every later sweep failed the `did_once` check. The tag
   sat unfinished until morning. **Never consume the reason for an action before the action
   succeeds.**
6. **`@{upstream}` is a cached answer.** `accept.sh` compared HEAD against the local
   remote-tracking ref, which is whatever the last fetch left there - not the PR as GitHub sees
   it. Another checkout advancing the branch leaves both local refs at A while the checks report
   on B, and the verdict then says "A passed" on B's evidence. It now reads `headRefOid` from the
   PR and re-reads it after the wait, because the head can move while the checks run.
7. **The launch generation was the ladder budget.** `attempt` was `resumes + restarts + 1`, and
   budget retries deliberately do not increment those - so every quota resume in a night was named
   `ns-<slug>-<tag>-r1`, and `resolve_sid` matched the *previous* retry's finished session. The
   real process ran untracked. Two things were conflated because they happened to be the same
   number once. The generation now counts every ledger line, and `resolve_sid` additionally
   excludes every session id that existed before the launch.
8. **The auth recovery could not run.** The auth branch wrote a terminal `<TAG>.status` while its
   own message told the user to log in and revive the tag - but the status guard at the top of
   `revive.sh` exits 0 the moment a status file exists, so the documented procedure was a no-op.
   A tag held up by a logged-out CLI is not a blocked ticket: nothing about the work is wrong. It
   now writes no status, marks the hold, and `revive.sh <WS> <TAG> auth-retry` is a real path that
   clears both markers and resumes. The runner idles while the hold stands rather than spending
   revives against it.

The suite grew from 81 to 105 assertions, including a `claude` mock (`tests/mock-claude.sh`) so
the recovery and session-tracking paths can be driven offline. Findings 5, 7 and 8 were all
invisible to a reading of the diff and only showed up when someone ran the path in isolation.

## Two runner bugs that kept coming back (fixed 2026-09-23, machina-feedback kickoff)

**`claude agents --cwd` is not a filter you can trust.** Over many sprints it returned `[]` for a
worktree that had live sessions in it, and at least once returned ONE UNRELATED row. The earlier
fallback only caught the empty case, so a non-empty wrong answer was trusted and the runner called
the sprint's own live sessions dead. `agents_json` now ignores its argument and always lists every
background session; every caller already matches by name or session id.

**`SWEEP 0` could exit with work outstanding.** `open_n` counts only tags that have a `.session`
file. A successor's `.session` is written after `launch.sh` resolves the id, and a relaying session
launches its own continuation, so there is a window where every visible tag is terminal and the
next one has not appeared. Three quiet sweeps was a mitigation, not a fix. The runner now asks,
before counting a sweep as quiet, whether any wired successor (`.next` of a DONE/SKIPPED tag, or
the target of a RELAYED) or any claimed tag still has no status. If so it is not quiet; after five
such sweeps it escalates `STRANDED <tags>` once, because a wired tag nothing is starting is a
judgement, not a wait.

## Tests run once, at the end (2026-09-30)

Every implementer, continuation and checkpoint fixer used to run the full verify command before
each commit. On a nine-ticket sprint that is the suite paid for a dozen times or more, each run's
output landing in a window that relays at 30% used - and every run but the last tested a branch
that was about to change again. Only the final run tests what ships.

Now no session runs tests until `FIX-FINAL`. Earlier sessions run the static checks only
(`FORMAT_CHECK`, plus a typecheck or compile), which stay cheap and catch the breakage that would
otherwise stop the next ticket from building. `FIX-FINAL` runs `VERIFY` once over the finished
branch, owns every red test whichever ticket caused it, and only then runs `accept.sh`. The
kickoff confirms the command resolves instead of running it.

The trade is deliberate: a test a ticket broke is found at the end, not by that ticket, and the
session fixing it did not write it. `FIX-FINAL` relays like any other session, so a long red list
costs more sessions, not a lost night. `handback.sh` only ever serves checkpoint fixes, so its
prompt now carries `FORMAT_CHECK`, which `bootstrap.sh` derives for it.

## The full suite never runs locally (2026-10-08)

> Supersedes "Tests run once, at the end" above for `FIX-FINAL`.

After CI was handed to a detached watcher, `FIX-FINAL` still ran `VERIFY` in full before it
pushed - a local suite run that held the sprint for the same answer CI gives on the pushed commit.
The user's rule: nobody runs tests locally except a few targeted ones; open the PR, finish the
sprint, and fix red tests asynchronously.

So no session runs `VERIFY` at all. `FIX-FINAL` and `FIX-TEST` may run a handful of test files that
cover their own fixes; every other session runs static checks only. The suite runs on the PR, and
the CI watcher (`ci-watch.sh`) owns every red test, whichever ticket caused it, fixing with the
failing files by name. `VERIFY` stays a pinned fact - it says what CI runs - but the kickoff no
longer runs it even in a dry-run mode.

The trade is the one the earlier entry made, moved one step later: a test a ticket broke is found
by CI, after the sprint, and fixed by a session that did not write it.

## Finished sessions are closed (2026-10-01)

> Superseded the same day by "Finished sessions are removed, not only stopped" below: the
> `claude rm` worry in this entry was wrong.

A session that writes its status and ends its turn does not exit. The harness keeps it as
`state:done status:idle` with a live process, so a sprint of twenty tags ended with twenty idle
sessions in the agent view - every ticket, review, fixer and continuation - and the conductor
with the morning report somewhere among them.

Now the runner closes each tag's session once the tag is terminal and `advance.sh` has run for
it, through `close.sh`. It uses `claude stop`, which keeps the conversation (`claude attach`
still reopens a BLOCKED session), never `claude rm`, which deletes the session's worktree - the
one worktree the whole sprint shares. It never stops a session that is still `busy`: a session
writes its status and THEN calls `advance.sh` in the same turn, and a stop there can kill the
successor's launch between the claim and the session id. A `busy` session is left for the next
sweep, unless its status is older than the stall window. Before the runner exits it makes one
forced pass, when every tag is terminal and nothing is left to launch. `stop_session` moved from
`revive.sh` to `agents.sh` so both scripts stop a session the same way.

## What to measure next time

On comparable 3-7 ticket runs, track: total / cache / output tokens; wall time **excluding quota
downtime**; metered requests by role; reviewer findings accepted versus rejected; repeat CI
failures; manual interventions; escaped defects.

Two things not implemented from the audit, deliberately left for a separate change:

- **Model routing by role.** The launcher pins neither model nor effort. One sprint added a local
  `MODEL` option that never came back upstream. Actual estimates for the larger run were Opus
  $261.98 and Sonnet $35.43, with specialist reviewers already mostly on Sonnet. Piloting Sonnet
  for routine implementation and reporting is worth doing, but changing the model affects speed
  and cost and does **not** by itself reduce the amount of context sent. Verify the installed
  CLI's supported controls before wiring it into both the launch and revive paths.
- **Cheaper verification.** Partly done: tests now run once, in `FIX-FINAL` (see above). Still
  open is measuring what that saved - tokens and wall time per sprint - against the cost of
  red tests found late.

Artifacts behind all of the above: `~/Documents/night-sprint-audit-2026-09-19/` - `report.md`,
`report.html`, `sessions.csv`, `summary.json`.

## Finished sessions are removed, not only stopped (2026-10-01)

The first version of `close.sh` ran `claude stop` and nothing else. That ended the processes but
did not fix what the user saw: a stopped session is still a listed job (`state:done`, no pid), so
the morning agent view still had one row per tag. It also marked a session that had already
exited as "already gone" while its row was still on the list.

It avoided `claude rm` because `rm` "deletes the session's worktree". That was never tested, and it
is wrong for a sprint. Checked on Claude Code 2.1.280 with a throwaway repo: a `claude --bg` session
started inside `.claude/worktrees/<slug>` (as `launch.sh` does), left `done idle`, then
`claude rm <id>`. The session left the list and its process exited. The worktree, its branch, an
unpushed commit and an untracked file were all still there. `rm` deletes only a worktree that the
session created itself (`claude --worktree`). A sprint session runs in one it did not create. The
transcript also stays on disk, and `claude --bg --resume <sessionId>` continued the removed
session with its full context, so revive.sh and a human can still reopen a BLOCKED session. Only
`claude attach <id>` stops working.

So `close.sh` now calls `remove_session` (agents.sh): `stop_session` first, so a live process gets
the same wait and escalation, then `claude rm <short id>`, then a check that the row is gone. It
also removes a session that is listed but has already exited. The busy-turn guard is unchanged.

## Nothing watched the conductors (2026-10-02)

A night-marathon run with two PRs chained three conductors: research, then the shapes-machina
build, then the shapes-platform build. Each hop was a bare `claude --bg` from the conductor that
was finishing. At 00:53Z the machina build conductor launched the platform build, read `busy` from
`claude agents` six seconds later, wrote the id down, stopped its own runner and ended at 00:53:55.
At 00:56:00 the new conductor died on `API Error: Connection lost mid-response` (`server_error`),
2.5 minutes into reading its inputs. That is a transient failure, and a resume fixes it. But
`watch.sh` watches tickets, not conductors, and runs under the conductor's own `Monitor`, so it
dies with the conductor. Nothing ran any classifier or reviver against that session. The build
sat dead from 00:56Z until a person noticed at about 04:53Z, and it was relaunched by hand at
07:00Z - about six hours.

The fix is a runner over the whole run, not another Claude session. A session orchestrator can
die of the same dropped connection, and then nothing watches it. `phase-chain.sh` makes a
night-sprint workspace whose tags are the conductors (`<WS>/phases`, marked `PHASE_CHAIN`). It
runs ONE `watch.sh` over it, detached with `setsid` so it outlives every session and the tool call
that started it. The front door starts it while the user is at the keyboard, so a permission
prompt about a detached process can still be answered. The rest is the sprint machinery already
in place:

- A hop is `advance.sh`: a conductor writes `DONE` to its phase status as its last action, and the
  runner launches the next phase. No conductor launches another one.
- A death is `revive.sh`: classify, resume, then restart, then abandon, and the session file is
  repointed each time. A phase runs where `state/<PHASE>.cwd` says, and a resume runs there too.
  The harness files a transcript under its cwd, so `claude --resume <id>` from another directory
  does not find the conversation.
- The gap is in `state/EVENTS.log` (`STALLED ... class=transient connection-lost`, `revive(...)`).
  Both report-writing conductors are told to name each conductor death with the time from death
  to resume.

**Why a conductor that ended its turn is left alone.** `claude agents` shows a conductor that died
on an API error and one that ended its turn on purpose the same way: `state:working status:idle`.
This was checked live on the paused relaunch, cb7551f1. A review-mode conductor waiting for the
picks, a conductor waiting on its `Monitor`, and a relay whose successor has not yet written its
id all look like the corpse. Only the transcript tells them apart. So in a phase chain `revive.sh`
classifies BEFORE it stops anything, and `class=none` with a status that is not `busy` means
waiting. If a session is busy, silent past the stall window and shows no error, it is a hung call,
and that one is revived. The phase runner uses a 5-minute stall window, not 25, because a
quiet conductor costs one classifier read, not a revive.

**Why finished conductors are not closed.** A conductor's final message is the report the user
reads. The ticket rule "only the conductor is left at the end" does not apply when every tag is a
conductor.

The classifier also learned the exact text: `Connection lost` had fallen through to
`transient unknown`. It now reads `transient connection-lost`, with that night's line as a fixture.

## The build runner died with its conductor (2026-10-02, machina-api)

The machina-api BUILD conductor was abandoned at 14:53Z. It was healthy every time it was
"revived", and abandoning it stopped the build for four hours. Four things went wrong together.

**The waiting check could not see a Monitor wait.** A conductor arms its Monitor and ends its turn.
The harness caps a Monitor at 30 minutes. The sprint runner is silent while things go well (seven
advances between 13:30Z and 14:47Z, zero events), so the conductor's transcript did not change
for 30 minutes at a time. The phase runner killed it at 25. It did this three times, each 4 to 5
minutes before the Monitor would have woken it: 14:00:56Z (wake due 14:01:54Z), 14:27:11Z (wake
due 14:31:12Z), and 14:53:23Z (wake due 14:57:33Z). The research conductor got the same at
12:13Z. The 1.10.0 guard skipped any `busy` session, and a session with a Monitor armed reads
`busy`. 1.10.1 (`turn_ended`) fixed the check, but the run had copied the 1.10.0 scripts at init.
A running sprint never picks up a fix.

**The sprint runner was the Monitor's child.** So it died at every Monitor expiry, and it died
with the conductor. The abandon rung's `stop_session` stopped conductor 1137692f, and the runner
under its Monitor died with it (last sweep 14:51:47Z, next one due 14:53:47Z never ran).
REVIEW-C2 launched FIX-C2 itself at 14:55:00Z. FIX-C2 died at 14:58:39Z on `Connection lost
mid-response`, which a resume fixes in minutes. Nothing was left to resume it until 19:16Z.
`runner.sh` now runs every runner detached, as phase-chain.sh already did for the phase runner.
The conductor's Monitor only follows `state/runner.log` from a stored offset, so an expiry or a
relay loses no line. The follower also restarts a runner that died without `SWEEP 0`.

**A conductor's ladder was per night.** One resume plus one restart per tag fits a ticket that
lives for minutes. A conductor lives for hours and relays to new ids, and every rung it ever used
counted. In a phase chain, only the rungs of the last 60 minutes count now. The `declined-still-
working` refusals also went into the rung ledger, and those 13 rows turned the second real rung
into "revive attempt 15". Refusals now go only to EVENTS.log, and rung messages say
"resume 1 of 1".

**Abandon stopped what it did not replace.** `stop_session` ran before the rung choice, so the
abandon rung stopped a live conductor and launched nothing. In a phase chain, abandon now writes
the status and leaves a live conductor running.

**The waiting guard now needs an end to the wait.** `turn_ended` alone would protect a conductor
that forgot to re-arm, and it would sleep until morning. A closed turn is waiting only while
something can wake it. That means a tool command running in the session (the harness runs Monitor
scripts and background Bash as `zsh -c source .../shell-snapshots/...` children of the session's
pid, checked live), or the review gate's `state/<PHASE>.waiting-on-user` marker. A closed turn
older than 35 minutes with neither is `UNARMED`, and it is resumed with an order to re-arm.

**Not a cause: the 30% relay right after kickoff.** The gauge was right: 298,250 of 1,000,000
tokens. A fresh conductor starts near 100k, and the BUILD conductor writes the spec and the tickets
itself. The relay took 15 seconds. The only context bug was the phase runner's: phase-chain.sh
did not get `CONTEXT_WINDOW`, so it measured against 200k and logged a false "OVERDUE used-90pct"
a minute after launch. `init` now takes the window.

## Nobody waits on CI (2026-10-08)

`FIX-FINAL` used to end the sprint by WAITING: `accept.sh` polled the required checks for up to 15
minutes, a red result got one repair pass and another poll, and the report waited on all of it. The
user's global instructions said the same thing outside sprints ("watch the checks until green"), so a
finished task routinely sat on CI. The user's call: CI must not hold up the sprint or them. The last
code-changing session should finish (or start TEST) and CI should be fixed asynchronously.

**What changed.** `ci-watch.sh` starts ONE detached watcher session and returns. `FIX-FINAL`,
`REVIEW-FINAL` on a SKIP route and `FIX-TEST` call it instead of `accept.sh`. The watcher runs
outside the chain: its files live in `state/ci-watch/`, never `state/<TAG>.*` or `claim-*`, because
`watch.sh` globs those and would revive, count or close it as a tag. It works in its own worktree
(`<WORKTREE>-ci`, detached), so a CI fix never edits the tree TEST or FIX-TEST is using, and pushes
`HEAD:<branch>` without force. A second call while it lives is a no-op (it re-reads the head each
loop); a finished or dead watcher is replaced. `FIX-TEST` gets one narrow exception to "never
rebase": its own unpushed commits, when the watcher pushed in between. `handback.sh` now refuses a
tag whose rendered prompt mentions `ci-watch.sh`, for the same reason it refused `accept.sh`.

**What it costs.** The morning report can no longer promise a CI verdict: `PENDING` is a normal
answer, and the watcher's own PR comment and `state/ci-watch/status` carry the result. The PR leaves
draft only when the watcher sees green, which may be after the report.

## The CI watcher watched instead of fixing (2026-10-09, living-cortex)

PR #568 went red on `static` and `test-apps`. The watcher read the logs, found the real cause - main
had been red since #569 (an empty bundled `stage-policy.json`) - ran one rerun, and wrote `BLOCKED:
red lanes inherited from main, not this branch` with 0 fixes pushed. It was obeying its prompt: "a
check that is red on the base branch too" was filed with flakes and outages as "not this branch's",
worth ONE rerun, and nothing said what to do when the rerun came back red. The user's call: the
watcher fixes CI, it does not just report it. A PR that cannot merge is just as red whoever broke it.

**What changed.** The rerun is now only for flaky or infra failures, and a rerun that comes back red
goes to the fix step. A failure inherited from the base branch is fixed on this branch like any other,
with the breaking base commit named in the commit and the summary. BLOCKED is allowed in two cases
only: the same lane still red after three pushed fixes, or a cause no commit can fix (a CI secret, a
bot permission, an outage that outlasts a rerun), and then it says what a human must do.

**Also.** `accept.sh` found the PR with a bare `gh pr view`, which resolves nothing on the watcher's
detached HEAD; the watcher had to check out a local branch by hand. It now asks by `<WS>/BRANCH`.

## A deleted cwd put three sessions on one tag (2026-10-04, machina-stage-c-production)

The conductor ran `cd inputs/stage-c-spec/issues` at 07:11Z and started the runner from that shell
at 07:14Z. At 07:26Z a peer session refreshed the spec with `rm -rf inputs/stage-c-spec && cp -R`.
The runner's cwd was now a deleted folder, and every `claude` call it made exited 1 with "The
current working directory was deleted". `claude --bg` still worked, because launch.sh and revive.sh
`cd` into the worktree first. So sessions started, and nothing could see them.

**`agents_json` turned "cannot read" into "nothing there".** Every caller then drew the wrong
conclusion: the watcher called a working T02 DIED (it wrote 95 transcript records in the two
minutes around the verdict). `session_is_active` read status "" as not busy and never looked at the
growing transcript. `stop_session` found no pid and reported success. The resume forked a copy (the
harness said so in words: "already running in the background, so this started a copy"), the copy's
id did not resolve, the rung was counted FAILED and the restart added a third session. DUP counted
rows in the same empty list. close.sh logged "already off the list". The same happened on T03 (the
abandon rung then wrote BLOCKED over three live sessions) and on T04, until the conductor restarted
the runner from the workspace root.

**Fixes.** The runner changes to the workspace itself (watch.sh and runner.sh). `agents_json` runs
the CLI from `/` and returns non-zero on a failed or non-JSON answer; every caller that would act on
"gone" treats that as unknown and does nothing, and the watcher says `AGENTS-UNREADABLE` after three
such sweeps. The still-working guard trusts a live pid with a growing transcript whatever its
status, and does nothing when the harness cannot be read. A resume with exit 0 never falls through
to a restart; the fork note stops the copy and keeps the original. launch.sh and revive.sh fall
back to the short id in the `--bg` banner. The DUP check runs before the status branch, because a
duplicate does not end when one copy writes DONE.

**Worth checking.** The `--cwd` comments above (2026-09-23) describe `claude agents` returning `[]`
for sessions that were plainly running. A caller in a deleted cwd produces exactly that symptom.

## No questions once invoked (2026-10-09, user request)

Both `night-sprint` and `night-marathon` used to open with questions: permission mode and test
session, a spec and ticket approval gate, and for the marathon a mode / test / sources / depth
interview plus a brief approval. The user invokes these skills to walk away. Every question at
kickoff is a run that has not started when they come back.

**Rule.** From invocation on, neither skill calls `AskUserQuestion` or asks in text. Each setting
comes from the invocation or a default (`auto`, a test session walked in the default dev env, Standard depth, the fitting
connectors read only, autonomous mode). Every call that would have been a question is written
under `Decided without asking` (night-sprint `LOG.md`, night-marathon `BRIEF.md`) and named in
the kickoff summary, so the user can stop the run and re-invoke with the setting named.

**The one wait left** is night-marathon's `review` mode, and only when the invocation itself
says `mode: review`. That is the user's choice made at invocation, not a question the skill
raises. A missing feature or repo is a failed kickoff that says what is missing, not a question.

## Async reviews, and blitz mode (1.17.0)

**Reviews stopped holding the chain.** A checkpoint review used to be a link in it: `T03 ->
REVIEW-C1 -> FIX-C1 -> T04`, so every checkpoint cost the night a finder plus a fixer of
wall-clock with no ticket building. Now a checkpoint finder is QUEUED (`schedule.sh`), reads a
detached snapshot worktree frozen at its scope's last commit, and launches nothing; T04 starts
the moment T03 ends. Findings carry `AT: <sha>` because they are acted on hours later.
`REVIEW-FINAL` waits for every finder, re-checks each finding against HEAD, carries the still-true
ones into its own manifest (`ORIGIN:`), and `FIX-FINAL` fixes the night's findings in one pass.

The cost was weighed and accepted by the user: a BLOCKER found at a checkpoint is not fixed until
the end, so later tickets may build on it and `FIX-FINAL` reworks them as well. The alternative
considered - a BLOCKER on a contract spawns an urgent fix ticket and gates its dependents - needed
gates on chain successors and a race-free way to insert a tag into a chain whose sessions rewrite
their own `.next`. It was dropped for one fix pass at the end.

`handback.sh` went with the checkpoint fixers. It existed to resume the implementer that wrote
the code for a small checkpoint fix set; under async review that implementer has already moved
on to its next ticket, and `FIX-FINAL` always launched fresh (its prompt carries the acceptance
gate). The 103M-token lesson it encoded - do not pay a fresh window per review - is kept by
having one fixer per sprint instead of one per review.

**Blitz mode is concurrency without giving up one branch and one PR.** Serial stays the default:
it is cheaper and nothing waits at night. `speed: blitz` queues every ticket with its real
blockers (`.after`), and `schedule.sh` runs the frontier up to `MAX_PARALLEL` writers. The DUP
rule - never two agents in one tree - holds by giving each ticket its own tree (`.isolate`).
Integration is `land.sh`: the ticket's own session merges the sprint branch in under
`state/land.lock` (it knows its side of any conflict), re-runs the static checks on the combined
tree, and the sprint branch only ever fast-forwards to a tree that passed. The scheduler runs from
the runner, never from a session's `advance.sh`: launching three sessions can outlast a session's
shell timeout, and a launch killed after its claim is a STRANDED tag.

## Codex reviews the whole plan, blind spots first (1.18.0, user request)

Codex used to review only the decisions the draft already listed: a pick per decision, any
missing decision, the biggest risk. That checks the questions the plan stage knew to ask. The
costly misses are the ones it did not know to ask - existing data that needs a migration, a
second consumer of the API being changed, a role that sees the screen differently, a rollout
with no flag. A reviewer handed a list of decisions grades the list; it rarely steps outside it.

**Rule.** The Codex prompt reviews the whole plan (what we build, UI, build outline, risks) and
asks for `Blind spots:` by name, with a short checklist of where they hide and an instruction to
open the code the feature touches before answering "none". The plan stage treats each blind spot
as a lead: it confirms it in the repo snapshot or the findings, cites it, and files it as a
decision (only if it passes STEP 1's filter, same cap of 5), a decided-for-you line, a build step
or a risk. Nothing confirmed is dropped silently; `## Second opinion` says where each one went.

## The PR ended in draft with red CI, and nobody was fixing it (2026-10-20, mcp-tool-modes, 1.19.0)

All four tickets landed, both reviews ran, FIX-FINAL fixed its one finding and ended DONE. The
user woke to a draft PR with a red `test-apps` lane. FIX-FINAL had not run `ci-watch.sh`: the
owner's global instructions say no session may launch a CI watcher, and an instruction file beats
a skill. The watcher lived outside the chain on purpose, so nothing noticed it never started - not
the runner, not the conductor - and the only session allowed to take the PR out of draft was the
one that never existed.

**Rule.** The PR ends ready for review: FIX-FINAL (or REVIEW-FINAL on the SKIP route) runs
`gh pr ready` once the night's fixes are pushed. CI is a ticket on the chain, `CI` (and `CI2`
after a FIX-TEST), rendered from `ci-prompt.md`: it waits for the checks with `accept.sh`, fixes
what is red, and writes its status like any tag, so the runner launches it, revives it, and does
not end the sprint before it has run. `ci-watch.sh` is gone. Ready before green is deliberate:
some repos run their full test lanes only on a ready PR. An owner who forbids sessions that wait
on CI must carve the `CI` ticket out of that rule in their own instructions; the skill does not
override them.

## One feature, three repos, one PR (2026-10-31, machina evals through io-server, 1.20.0)

A feature touched shapes-machina, shapes-platform and shapes-internal: 16 tickets, each tagged
with its repo in the title, with blocking edges across all three. The sprint could make one
branch and one PR, so it was launched with routing written by hand into every prompt. That left
one `CI` ticket watching one PR, one `FIX-FINAL` for three trees, one `ACCEPTANCE.verdict`, and
no place for "merge platform before internal". Each PR needed links to the others and its own
"Manual steps after merge", and nothing wrote them.

**Rule.** `MULTI_REPO=1` and `REPOS=<key> ...` in `facts.env`, one `repos/<key>.env` per repo,
and `state/<TAG>.repo` per tag. The decisions behind it:

- **Per-repo facts live only in the repo files**, and bootstrap refuses one in `facts.env`. Two
  copies of a worktree path is how a session ends up in the wrong tree.
- **A continuation inherits its ticket's repo** through `repos.sh`, by stripping `c<n>`. A relay
  that had to copy `.repo` would be one more file a session can forget at 30% used.
- **The scripts take the repo from the tag, not from an argument**, so `launch.sh`, `revive.sh`,
  `land.sh` and the runner need no new calling convention. With no `.repo` they read the
  sprint's own files, which keeps a single-repo sprint on exactly the old path.
- **Single-repo prompts are byte-identical.** Every multi-repo line in a template is inside a
  `{{#MULTI_REPO}}` block, which bootstrap drops, so a single-repo sprint renders what 1.19.0
  rendered. This was checked by resolving every template against origin/main in both speeds;
  `tests/multi-repo.sh` asserts no multi-repo text survives in a single-repo workspace.
- **Each repo lands under its own lock** (`land-<key>.lock`): repos share no branch, so a landing
  in one must not wait on a landing in another.
- **`REVIEW-FINAL-<key>` waits on every repo's tickets**, not only its own. The bugs of a
  cross-repo feature sit at the contract, and a reviewer that started before the other side was
  finished would review half of it.
- **The tails of different repos run side by side**, even in a serial sprint. Each is alone in
  its own tree, so the rule that matters - never two writers in one tree - still holds, and
  three serial tails would triple the end of the night for nothing.
- **`FIX-TEST` queues `CI2-<key>` itself**, only for the repos it pushed to. Queued at kickoff,
  a `CI2` whose `FIX-TEST` never ran stays pending for ever and the runner calls it STRANDED.
- **The keys file is `REPO_KEYS`, not `REPOS`**: on a case-insensitive disk (every Mac this
  runs on) `REPOS` and the `repos/` directory are the same name, and bootstrap crashed on it.
- **Keys have no hyphen.** The runner finds a tag's sessions by name prefix plus `-`, so a key
  `shapes` beside `shapes-internal` would make `CI-shapes` claim `CI-shapes-internal`'s sessions
  and raise a false DUP.
- **One new BLOCKED case for the CI ticket**: a lane red only because a sibling PR is not merged
  and deployed yet. It is BLOCKED only when the plan's merge order says so; otherwise the
  dependency is a bug in this repo's change.

## CI became an async ticket (2026-11-09, side-chat-rotem-fixes, 1.22.0)

The chain was `FIX-FINAL -> CI -> TEST` and `FIX-TEST -> CI2`, so the tester waited for CI to
go green, and the morning report waited on `ACCEPTANCE.verdict`. In side-chat-rotem-fixes
(shapes-platform PR #3557) the user asked for the demo, found `TEST` stuck behind the `CI` tag,
and had the conductor launch `TEST` by hand beside it. The user's rule: never wait for CI
sessions - CI runs async. But they still wanted a CI session that fixes red checks, run, revived
and closed by the runner like any other.

**Rule.** A new kind of tag, the **async** tag (`state/<TAG>.async`). `CI` is one: queued at
kickoff with `.waits` = `FIX-FINAL` and a `.snapshot` tree of its own, so the scheduler starts it
the moment `FIX-FINAL` ends, beside `TEST`. Nothing waits for it. `FIX-FINAL` hands straight to
`TEST`; `FIX-TEST` ends the blocking chain and queues `CI2` only if it pushed. When only async
tags are left the runner says `CHAIN-DONE` and the conductor writes the morning report then; the
runner keeps reviving the CI ticket, closes its session when it ends, and only then says
`SWEEP 0`, at which the conductor adds the final CI line.

The decisions behind it:

- **Queued, not chained.** The chain is for what others must wait on. A queued tag is launched,
  revived and closed by the same runner, and the runner does not exit while one is owed, so the
  1.19.0 failure (a watcher outside the runner that nobody noticed was missing) cannot recur.
- **Its own tree.** `TEST` boots the stack from the shared worktree and `FIX-TEST` edits it. A CI
  fix landing there mid-test would change the code under a running stack. `.snapshot` already
  gave finders a detached tree; the CI ticket takes the same one, syncs it to `origin/<BRANCH>`
  every loop, and `accept.sh` checks ITS head (`"$PWD"`), not the shared tree's.
- **Two writers on one branch, so no force and only local rebases.** The CI ticket and
  `FIX-TEST` can both push. Each syncs first; a push rejected because the other moved the branch
  rebases only its own unpushed commits; a rebase conflict means the CI ticket drops its commit
  and reads CI again on FIX-TEST's head. The CI ticket also leaves alone a lane FIX-TEST is
  fixing right now.
- **No writer slot.** A serial sprint's cap is 1, and `TEST` holds it. Counted as a writer, the CI
  ticket would wait for `TEST` - the exact wait this removes. Async tags work in their own tree,
  so `schedule.sh` exempts them as it exempts finders. A relay copies `.async` to the
  continuation, or `CIc2` would take a slot and hold the report.
- **`CHAIN-DONE` is durable.** The runner's seen-file is emptied on every restart; a
  `state/.chain-done` marker keeps a restarted runner from asking for a second report.
- **`CI2` is still its own tag**, queued by `FIX-TEST` with `.waits` = `FIX-TEST CI`, so two CI
  tickets never push side by side. If `CI` is still running when FIX-TEST pushes, it sees the new
  head on its next loop and `CI2` only confirms it.
- **Multi-repo `TEST` waits SOFTLY on every `FIX-FINAL-<key>`** (`.waits`), never on `CI-<key>`.
  A `FIX-FINAL-<key>` routed SKIP ends `SKIPPED`, and a hard dependency would skip the tester.

## Dev stacks died between sessions (2026-11-18, shapes-ai-chat-flow-parity, 1.25.0)

The tester was told "leave the stack UP for your successor", and the successor found
ERR_CONNECTION_REFUSED. FOLLOWUPS logged the merge-3909 stack stopped at 14:00Z and 15:12Z;
the baseline stack died twice the same day. Two killers, both by design:

- **The runner.** A stack booted from a session's Bash tool is in that session's process tree.
  `close.sh` stops every finished session (`claude stop`, then SIGTERM and SIGKILL) and `revive.sh`
  stops a stalled one. The 14:00Z stop came one second after `close T08 removed`.
- **Reclaim**, the launchd memory reaper. It reads `CLAUDE_CODE_SESSION_ID` from each process's
  environment. Once that session ended, an idle stack with no browser attached was an "orphan",
  and at memory pressure "warning" - where a sprint machine (36 GB, swap full) sits most of the
  night - it was stopped: `orphaned: session ended; no outside connections` at 12:04Z and 14:09Z.

**Rule.** Every stack is started through `keep-stack.sh`: its own session and process group,
reparented to launchd at once, without the session's ids, and with `RECLAIM_KEEP=1`, which reclaim
honours by never stopping the group automatically (dreamteamapp/reclaim). No session stops a kept
stack; the user wants them up after the sprint and stops them with `keep-stack.sh stop`, the
Reclaim page, or by hand. The launcher also resets SIGINT: a background child of a non-interactive
shell inherits it ignored, and dev.sh cleans up on SIGINT.

## The night ended without anyone asking what to change (2026-11-19, user request, 1.26.0)

Every morning report named the night's incidents - a relay from the ceiling, a lint lane CI found
red that the local gate passed, a reviewer catching the same mistake in three tickets - and none
of them changed anything: the user had to run `/retro` by hand, in a fresh session that had not
seen the night. So the sprint now ends with an async `RETRO` ticket.

- **Async and last.** It soft-waits on `FIX-FINAL`, `CI` and `TEST`, and `TEST` / `FIX-TEST`
  append `FIX-TEST` / `CI2` to its `.waits` before their own status, so it starts only when
  nothing else is left and never races a repair. Nothing waits for it, so the report is not held.
- **It acts, but never on the sprint branch.** The sprint PR is reviewed as it stands. Retro fixes
  change the environment (AGENTS.md pointers, lint rules, CI jobs, the plugin's own templates),
  so they go on `night-sprint-retro/<slug>` off the base, in a draft PR the user can drop. The
  user's global files are proposals only: they steer every session on the machine.
- **The slash command is the prompt's first line.** A prompt that starts with
  `/amit-mizrachi:retro` expands it. The prompt also names the file to read if it did not expand.
  (Until 1.38.6 `retro` had `disable-model-invocation: true`, which also hid it from the
  conductor's skill list, so a conductor that checked the list turned a working retro off.)
- **`retro-digest.sh` reads the transcripts.** One implementer's transcript can pass 10 MB; three
  read whole fill the retro's window before it finds anything.

## A follow-up sprint rebuilt a healthy stack, and four landings stayed on the laptop (2026-11-19, side-chat-open-builder-2, 1.27.0)

A blitz follow-up sprint of seven tickets ran on the same branches as the night before, with that
night's dev stack still up and serving the shared worktree. What cost the time, from the
transcripts:

- **The verify ticket rebuilt the stack twice.** Its ticket, written by the conductor, said
  "restart the stack". It killed a healthy stack, booted it again (about 14 minutes), and later
  rebooted it a second time when a health check was slow on the overloaded machine. The changes
  were io-client code that Vite would have hot-reloaded in seconds. The ticket ran 118 minutes;
  the same kind of walk took 33 (T11) and 36 (TEST, the night before). Now: kickoff records the
  stack that is already up (PLAN.md `Stacks already up`, including one an earlier sprint left),
  and every implementer and tester prompt says to reuse it - pull in place, hot reload, restart
  one service at most, full reboot only after three minutes of a failing health URL.
- **Measurements ran beside builds.** The baseline (T11) recorded animations while four tickets
  ran pnpm, jest and Vite; the verify ran at load 80-110 with 42 GB of swap. Every timing was
  inflated. Now: `.solo` - a measuring or stack-walking tag starts only when no writer runs, and
  nothing new starts beside it.
- **An empty status meant two things.** The conductor "re-queued" T13 by truncating its status.
  schedule.sh read empty as not ended and launched it; watch.sh read it as ended and closed the
  session 4 seconds later. Now both read empty as no outcome, and `requeue.sh` is the one way back.
- **Four tickets landed only locally.** The i18n bot pushed to the sprint branch; every later
  `land.sh publish` push was rejected and exited 6 "the next landing pushes it", which the next
  landing could not do either. Now `merge` takes in what the remote gained first, and `publish`
  retries a rejected push once after taking it in.
- **A stale shared-tree edit blocked a landing.** The night before, FIX-FINAL left one doc line
  uncommitted in the shared tree; T08 carried the same line and could not fast-forward. Now
  `land.sh` drops an uncommitted copy only when it is byte-identical to what lands, and the fix
  and test prompts end with a clean tree.
- **The PR was merged mid-sprint.** The user squash-merged the platform PR while the final review
  ran; only that review noticed, and five fixes landed on a merged branch. Now the runner raises
  `PR-MERGED` once, and the conductor carries the rest to a follow-up PR off the base.

## Retro commits ride the open PR (2026-12-08, user request, 1.38.0)

Each night opened a new draft retro PR, even while the sprint PR was still open in the same repo
(machina #1404 beside the open #1400). The user asked for fewer PRs: one open PR per repo
collects the retro commits. Per repo the retro picks, first match wins: the sprint PR while it is
open (extra commits pushed with `HEAD:<branch>` in a call of its own, never force), else an open
`night-sprint-retro/*` PR from an earlier night, else a new draft PR off the base. The sprint PR's
body is left alone; the retro's one comment on it carries the rows. This replaces "never on the
sprint branch" below: the retro runs after CI and FIX-TEST have ended, so nothing races it, and a
push starts CI again, so case-1 commits stay docs and config that pass the format/lint gate.

## One session per run (2026-12-08)

The user still closed 2-4 sessions by hand after every sprint and marathon. `close.sh` removes
every ticket session, but it closes TAGS, and three kinds of session have no tag:

- **A relayed conductor.** Each relay through `next-prompt` left the old conductor listed (a
  sprint that relays once ends as `conductor` + `conductor2`).
- **A handed-on marathon phase.** "Finished conductors are never closed" kept the research
  conductor and every earlier BUILD phase listed beside the last one.
- **The marathon launcher.** The session the user typed `/night-marathon` into launches the first
  phase and stops, and stayed listed all night.

The decisions behind `retire.sh` (first drafted in PR #35 for 1.25.0, never merged, ported here):

- **Record on the way out, remove from outside.** A session that runs `claude rm` on itself kills
  the turn that is launching its successor. The leaving session only writes its id to
  `state/conductors.retired`; the runner removes it on a later sweep, once `turn_ended` says the
  turn closed. The stall window is the same 25 minutes `close.sh` uses for a hung last turn.
- **The successor sweeps too.** The last relay of a night often happens after the runner has
  exited (`SWEEP 0`), so a runner-only sweep would leave exactly one stale conductor. The arriving
  conductor runs the same script, which skips its own id.
- **The runner clears its inherited session id.** `runner.sh start` runs inside a conductor, so
  the detached runner carries that conductor's `CLAUDE_CODE_SESSION_ID`; `retire.sh` never removes
  its caller, so without clearing it the runner would skip exactly the conductor that started it.
- **A phase conductor records in the phase workspace.** The phase runner lives all run long, so
  it is the one that sweeps. The retire line carries the phase's session file, and the sweep waits
  until it no longer holds the old id: removed before the successor repoints that file, the old
  conductor reads as a death and is revived - two conductors on one run.
- **A phase that handed on is closed; the last one never is.** Each phase conductor writes its
  report to `REPORT.md` before `DONE`, so its final message is not the only copy. `do_close` in a
  phase chain needs `DONE`, a `.next`, and the successor's `.session`. A `BLOCKED` phase and the
  last phase keep their rows: that message is the one the user opens in the morning. The last
  BUILD report names every PR of the run, since it is the only row left.
- **Interactive sessions are never removed.** `claude rm` only removes background sessions, and an
  interactive conductor or launcher is the user's own terminal.
- **A bot commit stranded two serial tickets (2026-12-08, decks-via-genui-shapes-ui).** The i18n
  bot pushed a locale commit to the sprint branch after T06. The serial implementer and
  continuation prompts said "never rebase, never merge", so T06c2 left three commits unpushed and
  T07 ended `BLOCKED`; the auto-mode classifier also refused `git pull --rebase` the prompt had not
  named. The conductor merged by hand. FIX-FINAL hit the same bot commit and got through only
  because its prompt names `git pull --rebase`. Now the serial implementer, continuation and plan
  texts name that one rebase of a session's own unpushed commits, as the fix prompts already did.

## An implementer runs its own new test files (2026-12-10)

The implementer used to run no test at all ("not one test file"). Four nights in a row
(decks-via-genui BUILD-A and BUILD-B, slack-teams-agent-errors-telemetry,
genui-performance-review-form) tickets committed new tests that could never pass: a runner test
without its `@vitest-environment jsdom` directive, an expectation the reader cannot produce, stale
expectations. Review found them (REVIEW-FINAL-platform F11, F12; REVIEW-C1 F6) and FIX-FINAL fixed
them. The user's own rule also says to run the few test files that cover the change, by path.

Now the implementer runs only the test files it created or edited, by path. That is one file or
two per ticket, not the suite, so the cost the "Tests run once" trade avoided stays avoided. Every
other test is still CI's.
