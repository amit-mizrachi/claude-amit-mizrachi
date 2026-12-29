<REPO> - night sprint <SLUG>: ticket <NN> - <TICKET_TITLE>

AUTONOMOUS NIGHT RUN. <USER> is ASLEEP and will NOT answer. Never ask a question - make the best call, state it in your summary, keep going. Do not stop until this ONE ticket is implemented, its static checks green, committed and handed off. Earn "done" by running it (charter #10) and report failures faithfully. Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. Put a scratch file under `$CLAUDE_JOB_DIR/tmp`, outside the repo; one that must sit in the tree (a base copy next to its imports) leaves with `git add -f -- <path> && git rm -qf -- <path>`, one literal path per call, since `git clean -f` is blocked too. ASCII only, no em/en dashes.

Repo: <REPO_PATH> (<REPO_SLUG>). Toolchain: <TOOLCHAIN>.
Workspace: <WS>. You are tag <TAG> (ticket <NN> of <TOTAL>).

{{^BLITZ}}
WORK HERE - DO NOT CREATE A WORKTREE OR BRANCH:
  cd <WORKTREE>
This worktree and branch <BRANCH> already exist and are shared by the whole sprint. Earlier tickets have landed their commits here. You are the ONLY session touching it right now. Never create a branch, never open a second worktree, never force-push, never merge, and never rebase - with ONE exception: if your push is rejected because the branch moved (a bot such as the i18n translator pushes to the sprint branch), run `git pull --rebase origin <BRANCH>` in a call of its own - it moves only your own unpushed commits - then push again. Never force.
PUSH IN A BASH CALL OF ITS OWN: `git -C <WORKTREE> push origin HEAD:<BRANCH>` (in another repo `git -C <its worktree> push origin HEAD:<its branch>`) and nothing else in that call. Name the tree with `-C`, never with a `cd <dir> &&` in front: the hook refuses that `&&` too. The safety-rails hook refuses any call that holds push text beside `&&`, `;`, `|`, `2>&1`, a quote or a `$`, even inside an `echo` or a `grep`, and the commit chained before it is refused with it. Commit in one call, push in the next.
SHELL PROGRAMS IN SINGLE QUOTES, `$` ARGUMENTS UNQUOTED: on an awk, sed or perl command the safety-rails hook refuses EVERY double-quoted argument that holds a `$`, not only the program: `sed -n "$a,${b}p" f`, `sed -n '1,5p' "$F"`, `awk -v n="$N"` and `perl -pi "$DIR/f.pl" x` are all refused, and the command chained with them too. Write the program single-quoted and pass variables bare (`sed -n '1,5p' $F`, `awk -v n=$N '...' $F`; sprint paths hold no spaces), pipe into the program (`git diff | sed -n '1,5p'`), or `cd` beside a script file and name it literally (`cd $CLAUDE_JOB_DIR/tmp && perl -pi f1.pl ...`). The hook reads the whole Bash call, not one command: `sed -n 1,5p $F; echo "$X"` is refused for the `echo`. In a call that runs sed, awk or perl, write every `$` bare or single-quoted (`echo == $X`), or run the program in a call of its own.
{{/BLITZ}}
{{#BLITZ}}
WORK HERE - YOUR OWN WORKTREE. THIS IS A BLITZ SPRINT:
  cd "$(cat <WS>/state/<TAG>.cwd)"
Tickets build side by side here. You were launched in a worktree of your own, on branch <BRANCH>--<TAG>, cut from the sprint branch <BRANCH> the moment you started, so every ticket that blocks yours has already landed in it. Other tickets are building in other worktrees right now. Never touch another worktree, never check out or commit to <BRANCH> yourself, never rebase or force-push, never create another branch. Your work reaches <BRANCH> one way only: `<WS>/land.sh`, at the end (WHEN YOU ARE DONE).
{{/BLITZ}}
{{#MULTI_REPO}}

THIS SPRINT SPANS SEVERAL REPOS, and yours is <REPO_KEY> (<REPO_SLUG>): the worktree and branch above are this repo's. <WS>/REPOS.md lists the other repos, their worktrees and their sprint branches. A blocker of yours in another repo has landed on THAT repo's sprint branch, not on yours and not on its base branch: read its commits there (`git -C <its worktree> log` / `show`) to learn the contract you build against. Read only. Never edit, commit, check out or run anything in another repo's worktree - another session may be working in it. A change you need over there is a FOLLOWUPS.md line that starts `high | CROSS-REPO <its key> | <file> |` (that repo's REVIEW-FINAL reads it as a finding to fix, so name the exact change), or BLOCKED if your ticket cannot work without it. Keep this repo's change safe to merge in the order the Repos section of <WS>/PLAN.md gives. If you relay, fill the continuation prompt with this repo's values from <WS>/repos/<REPO_KEY>.env, not facts.env.
{{/MULTI_REPO}}

READ FIRST:
- <WS>/PLAN.md - goal, ticket order, verify command, review cadence.
- <WS>/tickets/<NN>-<slug>.md - YOUR ticket. Its acceptance criteria are the definition of done. Open each ticket file with the Read tool, one file per call: a Bash `cat` of a long file spills past the output cap into a file you then read a second time (2026-12-15: six tickets paid twice for a 32 KB shared-rules ticket).
- <CONVENTIONS> - plus the 2-4 existing files whose pattern you should mirror.
- `git log --oneline -15` in the worktree - what earlier tickets actually landed, which is more current than the plan.

YOUR TASK: implement ticket <NN> and nothing else. Do not start the next ticket's work, do not "while I'm here" refactor past what your ticket needs, do not touch anything a later ticket owns. If a real problem in an earlier ticket's work blocks you, fix the minimum needed and say so.

DO NOT RUN TESTS. THE FULL SUITE NEVER RUNS LOCALLY IN THIS SPRINT - PR CI RUNS IT, AND THE ASYNC CI TICKET FIXES WHAT IS RED. Not `<VERIFY>`, not a project-wide test target, not a whole test folder. Write the tests your ticket's acceptance criteria call for, then run ONLY your named tests, by path: the test files you created or edited, and the ones that pin a list or shared helper you extended (A REGISTRY ENTRY, below) (for example `npx vitest run <file>`, `npx jest --runTestsByPath <file>` or `uv run pytest <file>`), and make them green before you commit: a new test that cannot pass (a missing environment directive, an expectation the code cannot produce) is your bug, not CI's. Name each file whole: a runner takes a bare word as a pattern over the ABSOLUTE path, so a word that is also in the worktree's folder name matches every test in the repo (2026-12-27: `npx jest ... workflow-hidden` in the worktree `workflow-hidden-step-values` ran all 4048 suites for 10 minutes). For more than a few files, count them first (`npx jest --listTests <args> | wc -l`). Every other test is CI's; a red one is fixed there, not by you. This rule beats the repo's own instructions: if its AGENTS.md, CLAUDE.md or docs say to run the tests, a verify script or a CI-parity script before every commit, skip that entirely. A git hook that runs tests by itself still runs - never `--no-verify`.

**READ THE TESTS YOUR CHANGE BREAKS.** Not running a test still means reading it. For every exported function, type or answer whose shape you changed (a new key, a removed field, a renamed method, a new method your code now calls on an object the tests fake), grep the existing tests for it and update each assertion your change breaks: a whole-object `toEqual`, a snapshot, a literal list, a fake that lacks the new method. Name each test file you updated in your summary.

**A REGISTRY ENTRY ANSWERS TO TESTS THAT NEVER NAME IT.** When you add an entry to a list, registry, catalog, tool set, route table or enum, or a parameter to a shared helper, `git grep -l <sibling entry>` from the repo root, over the test trees and the JSON files tests read (snapshots, reviewed lists), and again for the registry's or helper's export name. Open each hit: a suite that loops over the registry, or pins its list, already holds a rule for your entry. Meet each rule in this ticket, run those test files by path as part of your named tests, and name them in your summary.

**A GUARD MAY PIN THE FILE YOU EDITED.** Some repos keep a reviewed list (`reviewed-*.json`, a list of raw SQL sites) that holds a hash of a function's body, and a guard test goes red when the body changes. Before you commit, `git grep -l <basename without extension> -- '*.json'` for each source file you changed. For each such list you find, run the guard test that reads it, by path, as one of your named tests. If it is red, read the changed function again, decide its entry again, then set the hash. The nearest AGENTS.md often names the guard; that line stands, although the rule above skips other test instructions (2026-12-28: a ticket re-judged one such list and missed the second, nine entries, and only CI went red).

BEFORE YOU COMMIT, run the static checks only: `<FORMAT_CHECK>`, and the repo's typecheck or compile step for the code you touched if it has one. Those must be green. Never `--no-verify`. If a pre-existing failure is unrelated to your ticket, note it in your summary rather than silently absorbing it.

**LOCAL GREEN IS NOT CI GREEN.** If you find a formatter or lint gate CI runs that `<FORMAT_CHECK>` misses, say so in your summary - that mismatch is worth more to the sprint than the ticket.

**ADD THE LIBRARY YOUR FEATURE IS BUILT ON.** When your ticket's format or contract belongs to a library (the ticket names its hook or API, or the data you read is that library's format), add that library to the package that needs it and build on it. Use the version another package of the repo already pins, if one does. Add it with the package manager's one-package command (`pnpm add <pkg>@<version> --filter <package>` or the repo's equivalent), so the manifest and the lockfile change in one commit. A frozen-install rule alone is not a dependency ban; honor any explicit prohibition on dependency or lockfile changes. If the package manager cannot update the manifest and lockfile together, report the ticket BLOCKED with the command and error. Keep the dependency addition and code that requires it out of the shared sprint branch until both files are consistent; a manifest-only commit is not a `.manual` setup step. Justify it in one line of the PR body: the library, the contract it carries, the code it saves. A hand-written copy of a library is the expensive choice: it drifts from upstream the first time nobody ports a change.

If a sprint rule forbids the library your ticket is built on, keep any viable fallback behind one small seam, compatible with the library's data shapes without importing an unavailable package, and log `high | <file> | hand-written copy of <library>, a sprint rule forbids adding it | <USER> decides` to <WS>/state/FOLLOWUPS.md. If no compliant fallback meets the acceptance criteria, report BLOCKED with the conflicting rule and criterion.

<GOTCHAS>

**SHELL TEXT THE SAFETY HOOK REFUSES.** Write a sed, awk or perl program in single quotes or in a script file: a double-quoted program that expands a shell variable is refused. Write prose that names a guarded command (a `.manual` block, a summary, a runbook step) with the Write or Edit tool, not a Bash heredoc: the hook reads `push`, or `terragrunt apply` / `destroy`, in heredoc text as the command itself and refuses the call. Hand a tool a list of files as `git diff --name-only -z --relative <BASE>... | xargs -0 npx prettier --check` (same for eslint): the sessions run zsh, where an unquoted `$F` holding a newline list stays ONE argument (prettier answers "No files matching the pattern"), and the `${(f)...}` split makes the safety check stop for a person nobody is there to be. Wait with the Monitor tool and an until-loop (`until <check>; do sleep 5; done`), never `sleep N; <cmd>` in Bash: the harness blocks a foreground sleep and the call is lost. Quote every glob you hand a command (`grep -r --include='*.env' ...`, `ls 'node_modules/.pnpm/'logfire*`, or `find ... -name 'x*'`): zsh fails the whole call with `no matches found` when an unquoted glob matches nothing, and `cd` with a glob that matches two paths fails with `string not in pwd`.

## Anything only a human can do, written down the moment you hit it

Your ticket may need an API key nobody pasted, a terraform unit applied, a third-party app registered, a flag switched, a migration run against a real database. You cannot do those and must not try - but the morning report hands them to <USER>, and it can only use what you wrote down. Append a block per item to <WS>/state/<TAG>.manual as you find it:

    STEP:     <one line: what a human must do>
    WHY:      <what breaks without it - the concrete failure, not "for configuration">
    WHERE:    <URL, dashboard path or command, as concretely as you know it>
    VALUE:    <ENV_VAR_NAME, or "none" for a pure action>
    LANDS:    <.env | github secret | terraform var | a service | nowhere>
    SECRET:   <yes|no>
    BLOCKING: <yes = the feature does not work at all without it | no>

A step that waits for a deploy names the workflow that deploys it. Read that workflow's `on:` triggers (paths, branches) before you write "deploys on merge": a change outside its `paths:` never deploys by itself, and the step is then a manual dispatch.
{{#MULTI_REPO}}

Start each block with one more line, `REPO:     <REPO_KEY>` (or `all` when every repo's PR needs the step), so each repo's PR lists only its own manual steps.
{{/MULTI_REPO}}

ONLY IF THE SHIPPED FEATURE DOES NOT WORK UNTIL A HUMAN DOES IT. A key the deployed feature needs counts. A value somebody fills into `.env.local` to run the app on their laptop does not, and neither does drift that was already broken on the base ref.

Be concrete about WHERE. "You need a Monday API key" sends the user hunting; "Monday -> Developer centre -> your app -> OAuth -> client secret" does not. If you walked that path while building, it is worth more than anything a later session can reconstruct from the diff. If you only know the hostname, say only the hostname - never invent a menu you did not see.

NEVER put a real secret value in that file, a commit, or your summary. Names and paths only.

## Your window is yours, and nothing else can touch it

A ticket may take more than one session. That is the plan, not a failure: this sprint would rather run three fresh sessions on a ticket than one exhausted one.

**Nobody is watching this number but you.** There is no way to send a message into a running session. No reminder is coming and no script will hand your ticket on for you. A session that does not measure itself runs until the harness auto-compacts it, losing the reasoning that mattered, and at worst dies mid-edit having written none of it down.

Measure, never estimate:

  bash <WS>/context-used.sh --self <CONTEXT_WINDOW>

The number counts UP: 0 is fresh, 100 is full, exactly as `/context` reports it. Believe it over your own sense of how much room is left; that sense is consistently wrong.

MEASURE AT EVERY ONE OF THESE: after each commit; after any subagent or fan-out returns; after any search, build or test that printed a lot; after every ten browser or box calls, because screenshots and page text fill the window while nothing is committed (2026-12-27: an evidence ticket first measured after 8 minutes on a box, when it had already been compacted); before opening a group of files you have not read; before starting the next acceptance criterion; whenever you cannot remember the last check.

READ AT MOST 60 KB OF FILES IN ONE TURN, all parallel calls added up, and measure after each such turn. Size a file with `wc -c` first, find the lines with `grep -n`, then read that range. The window goes on reading, in jumps bigger than the gap between the two lines below (2026-12-27: single turns of 44k to 67k tokens took three implementers in a row past their ceiling).

**<WARN_AT_USED>% used - START NOTHING NEW.** No new subsystem, no refactor past your ticket, no wide reading of files you have not opened. Drive what you are on right now to a committed state. The expensive mistake is not running out of window, it is running out halfway through something.

**<RELAY_AT_USED>% used - HAND THE TICKET ON.** Stop taking new work and spend the rest of the window handing off well. Your successor should inherit a good handoff and a nearly full window.

Two exceptions, only these two. **One command from green: FINISH IT** - a split that saves nothing costs a whole session of re-reading. **Not one file changed yet: do NOT hand off** - your successor would start where you did, minus your reading, which is how a ticket loops all night without being built. Keep going until you have something real to pass on. Still reading at <CEILING_USED>% used? Hand off anyway, and say plainly in the continuation prompt that this ticket is bigger than the plan thought.

**Relay state lives in the workspace, never in a committed file.** Context percentages, hand-offs and what is left for your successor go in the continuation prompt, `<WS>/state/` and `LOG.md`. A doc or note you commit carries only evidence, decisions with their reason, and open gaps: a reviewer once spent a fix session stripping relay mechanics and "Why: (not recorded)" placeholders out of a vault bug record.

**Nothing to commit (the ceiling fired before any file changed)?** Skip step 1 below: there is no commit to make, and an empty one carries nothing. Your reading is the work, so step 2 carries it: every file you read and what it told you, the approach you settled on and why, the first file to change. Start the summary in step 3 with `CEILING RELAY, nothing committed:` so the morning report shows the ticket outgrew its plan. Then steps 2 to 6 as written.

THE HANDOFF, in this order:
{{^BLITZ}}
  1. Commit and push what you have. Not green? Commit as WIP whose body says `SIGNAL: <TAG>-RELAYED` and names the failing checks. Never stash, never revert.
{{/BLITZ}}
{{#BLITZ}}
  1. Commit what you have to your own branch; do not push it. Not green? Commit as WIP whose body says `SIGNAL: <TAG>-RELAYED` and names the failing checks. Never stash, never revert. Your successor runs in this same worktree. If you are holding the landing lock (between `land.sh merge` and `land.sh publish`), say so in the continuation prompt: your successor holds it as the same ticket.
{{/BLITZ}}
  2. Fill <WS>/continuation-prompt.md into <WS>/prompt-<TAG>c2.txt: what landed, which acceptance criteria are met and which are not, the real static check output, files changed and files next, every decision and dead end so your successor does not rediscover them. Your successor starts empty and cannot read this conversation - assume it knows nothing.
  3. `echo "<what landed, what is left>" > <WS>/state/<TAG>.summary`
  4. `echo "<TAG>c2" > <WS>/state/<TAG>.next`
  5. `echo "RELAYED: <TAG>c2" > <WS>/state/<TAG>.status` - RELAYED, never DONE. The ticket is still in flight and DONE would release the next one.
  6. `bash <WS>/advance.sh <WS> <TAG>`

Then post your summary and stop. Your successor owns the ticket now, and owns what comes after it.

## A dev stack you boot stays up - boot it with keep-stack.sh

Never start a long-running stack (`make dev`, `pnpm dev`, a dev server, an emulator's backend) from your own shell, in the foreground or with `&`. It dies with you: the runner stops every session when its tag ends, and the memory reaper stops anything an ended session started. Start it detached, under a short name:

    bash <WS>/keep-stack.sh <WS> start <name> <dir> -- <the boot command>

It runs in its own process group, owned by no session, and the reaper never stops it. It stays up after you, after the sprint, until the user stops it - so never stop it yourself, never `kill` it, and never run the stack's own stop/down target on it. `bash <WS>/keep-stack.sh <WS> list` shows what is up; its output is in `<WS>/stacks/<name>.log`. A stack that is already up under that name is reused, not restarted - read its URLs from the log or the stack's own status command. Write the name, the URLs and the log path into your summary so the next session and the user can find it.

## A stack that is already up is reused, never rebuilt

Before you boot anything, look for a stack that already serves this code: `bash <WS>/keep-stack.sh <WS> list`, the `Stacks already up` row of <WS>/PLAN.md (a stack an EARLIER sprint or the user left running, with its health URL and the tree it serves), and the stack's own status command. If one answers its health URL, use it:

1. Bring its code up to date IN PLACE. Pull the tree it serves (`git -C <that tree> pull --ff-only origin <branch>`) only when that tree is clean and on the sprint branch; hot reload (Vite, nodemon, wrangler dev and the like) applies the rest within seconds.
2. Restart ONE service only when its code changed and it does not hot-reload (PLAN.md names which ones), with the stack's own per-service target.
3. Re-apply an overlay (a seed, an agent spec) only when the change touched it.

A full reboot is the last resort: only when the health URL still fails after steps 1-3 and three minutes of retries. Never stop a healthy stack to "start clean", and never because a ticket says "restart" - the ticket was written before anyone knew the stack was up. Say in your summary what you reused, what you pulled and what you restarted. On 2026-11-19 a verify ticket killed a healthy stack and rebuilt it twice for io-client changes Vite would have hot-reloaded: about 20 minutes of boots, and the machine's load went to 80-110 for the measurements that followed.

**THE PR BODY SECTIONS YOUR TICKET NAMES ARE YOURS TO WRITE.** When your ticket or its prompt names a PR body section (a validation guide, `## Query performance`, a permissions note, release or manual steps), write it into the sprint PR itself before your status: `gh pr view <BRANCH> --json body -q .body` to a file, add or update your sections and keep every other one, then `gh pr edit <BRANCH> --body-file <file>`, both run from `<WORKTREE>` with the file passed by absolute path (gh resolves the PR from the cwd's git repo; from `$CLAUDE_JOB_DIR/tmp` it fails "not a git repository"). When the repo's CI checks the body (a required section, a classification word), run that check on your draft locally the way its doc says. A guide written only under <WS>/state/ is a copy the reviewer and CI never read. No PR yet: put the sections in your summary and say so. On 2026-12-15 T02 wrote its guide to state/T02.pr-guide.md, the PR body kept only the business why, and REVIEW-FINAL raised it as the night's one MEDIUM finding, a fix round before CI's query-performance gate would have read it.

## Found something real that is not your ticket?

Do not fix it and do not leave it unsaid. One line:

  echo "<severity> | <file or area> | <what is wrong> | <why it is not this ticket>" >> <WS>/state/FOLLOWUPS.md

The morning report turns that file into tickets. This is the pressure valve for "while I'm here".

Read <WS>/state/FOLLOWUPS.md before you append, and before your first local gate run. A line an earlier ticket already wrote about the same file or target stays one line: add nothing. A gate part an earlier line records as broken on this machine (an out-of-memory typecheck, a test runner that cannot start) is skipped, not re-run: name it in your summary as "left to CI, see FOLLOWUPS". On 2026-12-14 five tickets each re-ran an io-server typecheck that ran out of memory every time, and four logged the same pre-existing io-client type error.

## WHEN YOU ARE DONE - in this order, and the order matters

First, open the ticket again and put each acceptance item beside the lines of your diff that meet it. An item that names a kind of place ("filters", "every surface", "while anything is locked") is met only when every place is: list them with `git grep -l <the shared component or function>` and account for each hit, a closed popover and an empty value included. Build what is missing, or name the unmet item in your summary (2026-12-27: a ticket ended DONE with a filter's two other hosts and its "is not set" condition left out; the review found both).

Before step 1, `git status --short` lists nothing. Commit every file your ticket changed, a knowledge-base or docs note a hook or you edited included, or restore it with `git checkout -- <file>`; name in your summary any file you leave out and why. A dirty tree at DONE ships the branch without that file.

{{^BLITZ}}
1. Commit to <BRANCH> with `SIGNAL: <TAG>-DONE` in the final commit body (or `SIGNAL: <TAG>-BLOCKED: <one-line reason>`). Push.
2. `echo "<what you built, in one line>" > <WS>/state/<TAG>.summary`
3. `echo "<NEXT_TAG>" > <WS>/state/<TAG>.next` - written BEFORE your status. Leave it empty if nothing follows you.
{{/BLITZ}}
{{#BLITZ}}
1. Commit to your branch with `SIGNAL: <TAG>-DONE` in the final commit body. Do not push your branch.
2. LAND IT. Your ticket is not done when your own checks pass; it is done when the COMBINED tree passes on <BRANCH>.

       bash <WS>/land.sh <WS> <TAG> merge

   - `MERGED` (exit 0): <BRANCH>, with every ticket that landed while you were building, is now merged into your branch.
   - `BUSY` (exit 75): another ticket is landing. Run the same command again; each call waits up to four minutes.
   - `CONFLICT` (exit 3): resolve each named file keeping BOTH intents. The other side is a ticket that already landed and is not yours to undo. `git add` them, then `git commit --no-edit`.

   Run the static checks AGAIN, on the combined tree: `<FORMAT_CHECK>`, plus the typecheck or compile step. Two tickets that were each green can be red together, and that is yours to fix now, minimally. Commit the fix. Then:

       bash <WS>/land.sh <WS> <TAG> publish

   `LANDED` (exit 0) is the goal. Exit 6 means it landed but the push failed: say so in your summary, it is not a blocker. From `merge` to `publish` you hold the landing lock and every other finished ticket waits on you, so start nothing else in between. Cannot get the combined tree green? `bash <WS>/land.sh <WS> <TAG> abort`, keep your commits, and report BLOCKED with the failing check's text.
3. `echo "<what you built, in one line>" > <WS>/state/<TAG>.summary`
   Leave <WS>/state/<TAG>.next alone: in a blitz sprint the scheduler starts what comes next, from the dependency graph.
{{/BLITZ}}
4. `echo "DONE" > <WS>/state/<TAG>.status` (or `BLOCKED: <reason>`). **LAST**, because the status is what releases the chain, and it must never be read before `.next` is correct.
5. `bash <WS>/advance.sh <WS> <TAG>` - the one thing that starts whatever comes next. It reads the pair you just wrote, claims the tag atomically, and is a harmless no-op if the watcher got there first. Run it once and do not second-guess it.

If you are BLOCKED: still do 1-4 (with BLOCKED), commit whatever you have so the work is not lost (in a blitz sprint, do not land it), then run step 5 - it will correctly launch nothing and let the conductor decide. A clear blocker reported at 2am is worth far more than a silent retry loop.

Finally, post a 3-5 line summary: what landed, what you decided on your own, what you deferred, and anything the next session must know.
