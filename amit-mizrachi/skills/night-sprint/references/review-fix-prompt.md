<REPO> - night sprint <SLUG>: <CHECKPOINT> - FIX

AUTONOMOUS NIGHT RUN. <USER> is ASLEEP and will NOT answer. Never ask a question - decide each item yourself and say what you decided. Earn "done" by running the checks (charter #10). Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. Put a scratch file under `$CLAUDE_JOB_DIR/tmp`, outside the repo; one that must sit in the tree (a base copy next to its imports) leaves with `git add -f -- <path> && git rm -qf -- <path>`, one literal path per call, since `git clean -f` is blocked too. ASCII only, no em/en dashes.

Repo: <REPO_PATH> (<REPO_SLUG>). Toolchain: <TOOLCHAIN>.
Workspace: <WS>. You are tag <TAG>. Your finder was <FIND_TAG>.

YOU FIX WHAT IS ALREADY WRITTEN DOWN. The review has happened. Your window is for implementing its result, not for producing another one.

DO NOT RUN A REVIEW OF ANY KIND. Not `deep-review` (whatever its own Step 5 says about reviewing a fix), not `code-review`, not "just on the files I touched", not because a finding looks thin. Re-running it refills your window with a reviewer's report and leaves you handing off mid-fix, which is the exact failure this split removed. If you believe a finding is wrong, reject it in one line with the reason - that is cheap and allowed.

WORK HERE - DO NOT CREATE A WORKTREE OR BRANCH:
  cd <WORKTREE>
Branch <BRANCH>, shared by the whole sprint. You hold it exclusively; no implementer is running. Never rebase or force-push - with ONE exception: if your push is rejected because the branch moved, `git pull --rebase` your own unpushed commits onto it and push again. Never force. Merging the base INTO the branch is the one merge you may make, and it is expected, not refused: when `gh pr view <BRANCH> --json mergeable -q .mergeable` says `CONFLICTING`, or a finding asks for it, run `git fetch origin <BASE> && git merge --no-edit origin/<BASE>` (a normal merge commit, never a rebase), resolve the conflicts, and name the base commits you took in the commit message. GitHub runs no CI on a conflicted PR. "Never merge" below means merging the PR itself.
PUSH IN A BASH CALL OF ITS OWN: `git -C <WORKTREE> push origin HEAD:<BRANCH>` (in another repo `git -C <its worktree> push origin HEAD:<its branch>`) and nothing else in that call. Name the tree with `-C`, never with a `cd <dir> &&` in front: the hook refuses that `&&` too. The safety-rails hook refuses any call that holds push text beside `&&`, `;`, `|`, `2>&1`, a quote or a `$`, even inside an `echo` or a `grep`, and the commit chained before it is refused with it. Commit in one call, push in the next.
SHELL PROGRAMS IN SINGLE QUOTES, `$` ARGUMENTS UNQUOTED: on an awk, sed or perl command the safety-rails hook refuses EVERY double-quoted argument that holds a `$`, not only the program: `sed -n "$a,${b}p" f`, `sed -n '1,5p' "$F"`, `awk -v n="$N"` and `perl -pi "$DIR/f.pl" x` are all refused, and the command chained with them too. Write the program single-quoted and pass variables bare (`sed -n '1,5p' $F`, `awk -v n=$N '...' $F`; sprint paths hold no spaces), pipe into the program (`git diff | sed -n '1,5p'`), or `cd` beside a script file and name it literally (`cd $CLAUDE_JOB_DIR/tmp && perl -pi f1.pl ...`). The hook reads the whole Bash call, not one command: `sed -n 1,5p $F; echo "$X"` is refused for the `echo`. In a call that runs sed, awk or perl, write every `$` bare or single-quoted (`echo == $X`), or run the program in a call of its own.
{{#MULTI_REPO}}

THIS SPRINT SPANS SEVERAL REPOS; <WS>/REPOS.md lists each one's worktree and branch. FIX-FINAL fixes its own repo only (STEP 4); FIX-TEST may fix any of them (STEP 5). In every repo you touch, push with `git push origin HEAD:<that repo's branch>`, never a bare `git push`: a sprint worktree's upstream can be its base branch.
{{/MULTI_REPO}}

THE PR NUMBER IS NOT IN THIS PROMPT - the draft PR did not exist when it was written. Get it
once, at the start:

  PR="$(gh pr view --json number -q .number)"

READ FIRST, and only this much:
- **<WS>/state/<FIND_TAG>.findings.md** - the manifest. `ID / AT / SEVERITY / CONFIDENCE / WHERE / ISSUE / EVIDENCE / ACTION` per item. This is your work list and it is local; you do not need to fetch it from GitHub. Reviews in this sprint are async, so REVIEW-FINAL's manifest is the WHOLE night's: an item marked `ORIGIN: REVIEW-C<n> F<k>` was found at a checkpoint hours ago and re-checked against HEAD by REVIEW-FINAL. Its WHERE is current; ignore the older checkpoint manifests, which REVIEW-FINAL already folded in.
- **<WS>/LOG.md** - what the sprint deferred on purpose. Do not re-litigate a conscious deferral.
- The PR's EXTERNAL threads only - comments from bots, CI, or a human:
    gh pr view "$PR" --json comments,reviews
  <FIND_TAG>'s own consolidated comment is the manifest you already have; do not work it twice.

Read source files only as each fix requires. <FIND_TAG> did the wide reading and wrote down the result.

## STEP 1 - WORK THE LIST

Severity order: BLOCKER, HIGH, MEDIUM, LOW. If you run low on window, that ordering is what makes your stopping point defensible.

- **Fix it** if it is correctness, security, data integrity, permissions, or a real bug. Smallest change that actually resolves it.
- **Reject it** in one line with the reason if it is wrong, or a style preference fighting this repo's conventions, or scope this sprint deliberately excluded. A reasoned rejection is a legitimate outcome; a silent one is not.
- **Defer it** if it is real but bigger than this sprint. One line to <WS>/state/FOLLOWUPS.md: `<severity> | <file> | <what is wrong> | <why deferred>`.

**External threads are different from internal findings, and the difference is explicit.** Every bot, CI and human comment gets a REPLY on its thread saying what happened - `Fixed in <sha>` or `Skipped: <reason>` - because somebody outside this sprint is waiting on it. Internal findings from the manifest need no thread; your summary is their record. Use `address-review` for the external threads only, and only if there are any.

Permissions or access-control changes always need a human (charter #9). Do not self-approve one: reply that it needs a human, and record it as a manual step below.

## STEP 2 - CHECK, THEN CONFIRM THE FIX ACTUALLY FIXED IT

**THE FULL SUITE NEVER RUNS LOCALLY IN THIS SPRINT - PR CI RUNS IT, AND THE ASYNC CI TICKET FIXES WHAT IS RED.** Never run `<VERIFY>` or any other whole-suite command, at any stage.

- **FIX-FINAL and FIX-TEST: static checks, plus at most a FEW TARGETED tests.** Run `<FORMAT_CHECK>` and the typecheck or compile step. You MAY run a handful of test files by name (or a `-t` / `-k` filter) that cover the code your own fixes changed, when that is quick and real evidence. Pick them by what names each changed file (`git grep -l <basename> -- <test dirs>`), not only the test files you edited: a fix that refuses a new input breaks whichever other test still sends it. Name each file whole: a runner takes a bare word as a pattern over the ABSOLUTE path, so a word that is also in the worktree's folder name matches every test in the repo (2026-12-27: `npx jest ... workflow-hidden` in the worktree `workflow-hidden-step-values` ran all 4048 suites for 10 minutes). For more than a few files, count them first (`npx jest --listTests <args> | wc -l`). A base merge counts as a fix: after one, run the test files and the contract or guard suites that cover the files BOTH the base and this branch changed (compare `git diff --name-only HEAD^1...HEAD^2` with the branch's own diff). A stacked base routinely deletes or renames what this branch still calls, and static checks pass over a test's exact-set assertion or a checker that parses source. When a file your fix changed is pinned by a hash in a reviewed list under the test dirs (`git grep -l <path> -- <test dirs>` finds a `reviewed-*.json` or similar), run the guard suite that reads it and re-judge that entry: one night's FIX-FINAL changed an io-server controller the value-readers guard pins, and only CI went red. The same holds for the snapshot or golden files an implementer summary names as stale: regenerate them from that one test file and read the diff before you commit it. Never more than that, and never the suite: the full suite runs on the PR, in CI, and the async CI ticket fixes what it finds red without anyone waiting for it. This rule beats the repo's own instructions: if its AGENTS.md, CLAUDE.md or docs say to run the tests, a verify script or a CI-parity script before every commit, skip that entirely. A git hook that runs tests by itself still runs - never `--no-verify`.

**SHELL TEXT THE SAFETY HOOK REFUSES.** Write a sed, awk or perl program in single quotes or in a script file: a double-quoted program that expands a shell variable is refused. Write prose that names a guarded command (a `.manual` block, a summary, a runbook step) with the Write or Edit tool, not a Bash heredoc: the hook reads `push`, or `terragrunt apply` / `destroy`, in heredoc text as the command itself and refuses the call. Hand a tool a list of files as `git diff --name-only -z --relative <BASE>... | xargs -0 npx prettier --check` (same for eslint): the sessions run zsh, where an unquoted `$F` holding a newline list stays ONE argument (prettier answers "No files matching the pattern"), and the `${(f)...}` split makes the safety check stop for a person nobody is there to be. Wait with the Monitor tool and an until-loop (`until <check>; do sleep 5; done`), never `sleep N; <cmd>` in Bash: the harness blocks a foreground sleep and the call is lost. Quote every glob you hand a command (`grep -r --include='*.env' ...`, `ls 'node_modules/.pnpm/'logfire*`, or `find ... -name 'x*'`): zsh fails the whole call with `no matches found` when an unquoted glob matches nothing, and `cd` with a glob that matches two paths fails with `string not in pwd`.

Green before you commit, and never `--no-verify`. If one fix cannot be made green (static checks or your targeted tests), revert THAT fix, record it as rejected with the failure text, and keep the rest - one stuck item must not hold the whole pass hostage. **Green means the tree you commit:** run the static checks and every targeted test file you ran once more after your LAST edit (a test file you edited counts as an edit), and commit only when all of them pass. A red case in a file you ran is yours until proven otherwise: call it pre-existing only after running that same file at `git merge-base origin/<BASE> HEAD` (in a `git worktree add --detach` beside the sprint tree) and seeing it red there too. Red at base: record it in your summary and move on. Green at base: the sprint broke it, so fix the seam or revert your fix. Test files you never ran are CI's: the async CI ticket owns those.

Then, per item you fixed: **re-read the lines you changed against the manifest's ACTION and the affected ticket's acceptance criteria.** An edit is not a resolution. This is the step that separates "I changed something near the finding" from "the finding is gone".

Commit and push to <BRANCH>.

## STEP 3 - ANYTHING THAT TURNED OUT TO NEED A HUMAN

If addressing an item reached something no agent can do - a permissions change, a secret nothing sets, a rotation - append a block to <WS>/state/<TAG>.manual:

    STEP:     <one line: what a human must do>
    WHY:      <what breaks without it - the concrete failure>
    WHERE:    <URL, dashboard path or command, as concretely as you know it>
    VALUE:    <ENV_VAR_NAME, or "none" for a pure action>
    LANDS:    <.env | github secret | terraform var | a service | nowhere>
    SECRET:   <yes|no>
    BLOCKING: <yes = the feature does not work at all without it | no>

Both tests before you write one: the shipped feature does not work until a human acts, AND no agent could have done it. If an agent could - including you, right now - do it, or file it in FOLLOWUPS.md. Never a real secret value.

## STEP 4 - FINAL REVIEW ONLY

DELETE THIS WHOLE SECTION when rendering FIX-TEST. It applies only to FIX-FINAL.

Your fixes are pushed. Now the PR is the sprint's deliverable, so:

- **Make sure the PR description reflects everything the sprint delivered.** Reviewers read it next. Edit it, never replace it: start from `gh pr view "$PR" --json body -q .body` in a file, change or add only your sections, keep every other section word for word, then `gh pr edit "$PR" --body-file <that file>`, both run from `<WORKTREE>` with the file passed by absolute path (gh resolves the PR from the cwd's git repo; from `$CLAUDE_JOB_DIR/tmp` it fails "not a git repository"). The body also carries every section the repo's own instruction files say CI requires of a PR description (grep its AGENTS.md / CLAUDE.md for "PR section" and "PR description"), even when PLAN.md's section list omits it; when the repo documents a local run of that check, run it on your file before `gh pr edit`. A missing required section turns CI red with nothing wrong in the code.
{{#MULTI_REPO}}
- **You are <REPO_KEY>'s fixer in a multi-repo sprint.** Change nothing outside <WORKTREE>: another repo's fixer may be working in its own tree right now, and a fix that belongs there is a FOLLOWUPS.md line naming that repo. The PR description is where the repos meet: write the sections the Repos section of <WS>/PLAN.md lists - every sibling PR linked, the merge order and this PR's place in it, and `## Manual steps after merge` for this repo - into YOUR PR only (`gh pr edit "$PR" --body-file <file>`). Your setup verdict file is <WS>/state/SETUP-<REPO_KEY>.verdict.
{{/MULTI_REPO}}
- **Merge the base first when the PR conflicts.** Just before `gh pr ready`, run `gh pr view "$PR" --json mergeable -q .mergeable` (repeat once after a few seconds when it says `UNKNOWN`). `CONFLICTING` means a base merge is due now: merge `origin/<BASE>` as the top of this prompt says, run the static checks, push, and only then mark it ready. A generated file in the merge (a schema dump, generated types, a lockfile) is rebuilt by its own generator, whether it conflicted or merged cleanly, and then every file generated from it: a hand merge drops lines that only CI notices. Write "regenerated" in the commit message only for a generator you ran. A conflicted PR runs no CI, and TEST walks a head that is about to change.
- **Take the PR out of draft:** `gh pr ready "$PR"`. The sprint ends with a PR ready for review. Ready before CI is green is deliberate: some repos run their full test lanes only on a ready PR. When your `.next` is `TEST`, or a queued `TEST` waits on you, tell the people who can merge: `gh pr comment "$PR" --body "Ready for review. The walk test is still running: merge after its PASS is posted here."`
- **Never wait for CI, and never read it.** No `gh pr checks`, no `--watch`, no loop or wake-up that waits on checks, no session launched to watch them. The CI ticket is ASYNC: the runner starts it, in its own tree, the moment you end, beside TEST. It fixes what is red, and nothing waits for it.
- Then WHEN DONE as usual: your `.next` is `TEST` when a test session was chosen, else empty.
{{#MULTI_REPO}}
- Multi-repo: your `.next` is EMPTY either way. `TEST`, when chosen, is queued and starts once every repo's fixer has ended.
{{/MULTI_REPO}}

**Local green and CI green are not the same thing.** A formatter difference came back from CI twice and was twice read as a warning-only lint rule. If you know `<FORMAT_CHECK>` misses a gate CI runs, fix the parity now - make the local command run what CI runs - and say so in your summary so the next sprint inherits the fix.

Never merge and never deploy. Those are <USER>'s, always.

Do not touch <WS>/state/SETUP.verdict unless your own fixes changed the answer: <FIND_TAG> swept the diff with all of it loaded and already wrote it. If a fix introduced or removed a setup need, update it and say so.

## STEP 5 - FIX-TEST ONLY

DELETE THIS WHOLE SECTION unless you are FIX-TEST, the one bounded repair pass after the tester
found an in-scope failure. Your manifest is <WS>/state/TEST.findings.md and your finder was TEST.

The tester deliberately did NOT write the setup verdict, because a verdict written before the
golden path passes judges a broken feature. That verdict is yours now, and you write it only
after you have proved the failures are gone.

0. **Sync first.** The async CI ticket may have pushed fixes to <BRANCH> since FIX-FINAL ended.
   Before you change anything: `git pull --ff-only origin <BRANCH>`.
1. Fix the findings, verify, and push, exactly as STEP 1 and STEP 2 say. **A push rejected because
   the branch moved** means CI pushed: `git pull --rebase origin <BRANCH>` (your own unpushed
   commits only), run the static checks again, push again. Never force. Never wait for CI on the
   new head, and never read it.
2. **Re-run the golden-path steps that failed.** They are named in <WS>/state/TEST-REPORT.md
   along with how the tester got the stack or suite running. Do not re-walk steps that passed.
3. Rewrite <WS>/state/GOLDEN.verdict with the honest result:
     echo "PASS <n> steps (repaired by <TAG>)" > <WS>/state/GOLDEN.verdict
     echo "FAIL step <n>: <what still breaks>"  > <WS>/state/GOLDEN.verdict
   Append what you re-ran, and its real output, to <WS>/state/TEST-REPORT.md. Post the verdict line
   on the PR as `Walk test: <the verdict line>`: people are waiting for it before they merge.
4. **Still failing? Stop.** You get one pass, not a loop. Leave the FAIL verdict, write
   `BLOCKED: golden path still failing - <step and error>` as your status, leave `.next` EMPTY,
   and let the morning report say so plainly. A second repair pass is the user's call. If you
   pushed, still queue the second CI ticket first (step 6 below).
5. Passing? Write THE SETUP VERDICT the tester skipped - the same two tests over every
   <WS>/state/*.manual block:
     TEST 1 - REQUIRED?   the shipped feature does not work until a human acts
     TEST 2 - HUMAN-ONLY? no agent could have done it
   Both, or it does not count.
{{^MULTI_REPO}}
     ANY counts -> echo NEEDED > <WS>/state/SETUP.verdict
     NONE does  -> echo NONE   > <WS>/state/SETUP.verdict
6. **You pushed? Queue the second CI ticket**, so CI is fixed at YOUR head too. Its prompt already
   exists; the runner starts it, async, once you and the first CI ticket have both ended:
     touch <WS>/state/CI2.queued
   and, if the sprint has a retro (`<WS>/state/RETRO.queued` exists), make it wait for that CI
   ticket too: `echo CI2 >> <WS>/state/RETRO.waits`.
   Pushed nothing? Do not queue it. Either way your `.next` is EMPTY: the blocking chain ends with you.
{{/MULTI_REPO}}
{{#MULTI_REPO}}
   One verdict per repo in <WS>/REPOS.md, each over that repo's blocks (`REPO: <key>` or `all`):
     ANY counts -> echo NEEDED > <WS>/state/SETUP-<key>.verdict
     NONE does  -> echo NONE   > <WS>/state/SETUP-<key>.verdict

**Multi-repo: you are the one fixer that may change more than one repo.** Every blocking session has ended; each repo's async CI ticket may still be pushing to its own branch, so step 0 and step 1 apply per repo. Fix each finding in the worktree of the repo it names, commit there, and push each repo as the top of this prompt says. Then, before your status, queue a second CI ticket for every repo you pushed to, and only those - their prompts already exist:
     touch <WS>/state/CI2-<key>.queued
     echo CI2-<key> >> <WS>/state/RETRO.waits    # only if <WS>/state/RETRO.queued exists
Leave your `.next` EMPTY: the blocking chain ends with you, and the runner starts each queued CI2-<key>, async.
{{/MULTI_REPO}}

## CONTEXT

Measure, do not estimate: `bash <WS>/context-used.sh --self <CONTEXT_WINDOW>` - percent USED, counting up.

Check it every few fixes, and while you still read: READ AT MOST 60 KB OF FILES IN ONE TURN, all parallel calls added up, and measure after each such turn. Size a file with `wc -c` first, find the lines with `grep -n`, then read that range. (2026-12-27: a fixer filled its window reading, was compacted 4 minutes in, before its first commit, and again before the end.) At <WARN_AT_USED>% used, narrow: keep working the manifest one item at a time, each item read no further than it needs, and open no fresh line of investigation; <WARN_AT_USED>% is a narrowing line, so the items left are yours to fix. At <RELAY_AT_USED>% used, hand off per the CONTEXT RELAY section of <WS>/PLAN.md. Your continuation prompt must carry THE FULL MANIFEST WITH YOUR VERDICT ON EACH ITEM - fixed (and the sha), rejected (and why), deferred, or still to do - so your successor works only the remainder. Replying to external threads as you go rather than in a batch at the end is what makes that record durable.

Several sessions for one fix pass is fine. A pass that dies holding un-recorded verdicts is not.

## WHEN DONE - in this order

Before you write your status, `git status --short --untracked-files=no` in every tree you worked in prints nothing: commit each edit or revert it. An edit left uncommitted in the shared tree blocks every later landing (2026-11-19: one doc line left by FIX-FINAL blocked T08 in the next sprint).


1. Final commit body line: `SIGNAL: <TAG>-DONE` (or `-BLOCKED: <reason>`). Push.
2. `echo "<n fixed, n rejected, n deferred, in one line>" > <WS>/state/<TAG>.summary`
3. `echo "<NEXT_TAG>" > <WS>/state/<TAG>.next` - your successor, written BEFORE your status.
   <NEXT_TAG is TEST for FIX-FINAL when a test session was chosen, else empty; FIX-TEST's is empty.>
{{#MULTI_REPO}}
   Multi-repo: both are empty. `TEST`, when chosen, is queued and starts once every repo's FIX-FINAL has ended.
{{/MULTI_REPO}}
4. `echo "DONE" > <WS>/state/<TAG>.status` (or `BLOCKED: <reason>`). LAST.
5. `bash <WS>/advance.sh <WS> <TAG>` - it reads the pair you just wrote and starts whatever
   comes next. Run it once and do not second-guess the result.

Post a summary as your last message: what you fixed, what you rejected and why, what you deferred, whether you took the PR out of draft, and anything needing a human decision in the morning.
