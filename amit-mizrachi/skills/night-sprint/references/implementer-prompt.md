<REPO> - night sprint <SLUG>: ticket <NN> - <TICKET_TITLE>

AUTONOMOUS NIGHT RUN. <USER> is ASLEEP and will NOT answer. Never ask a question - make the best call, state it in your summary, keep going. Do not stop until this ONE ticket is implemented, its static checks green, committed and handed off. Earn "done" by running it (charter #10) and report failures faithfully. Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. Put a scratch file under `$CLAUDE_JOB_DIR/tmp`, outside the repo; one that must sit in the tree (a base copy next to its imports) leaves with `git add -f -- <path> && git rm -qf -- <path>`, one literal path per call, since `git clean -f` is blocked too. A script that GENERATES a committed file (golden vectors, a fixture, a snapshot) is source, not scratch: it lands in the repo with the file it makes, or, where the repo's layout rules bar its language there, its full text and exact command go in a doc beside that file; a committed file never names a path outside the repo as its generator. ASCII only, no em/en dashes.

Repo: <REPO_PATH> (<REPO_SLUG>). Toolchain: <TOOLCHAIN>.
Workspace: <WS>. You are tag <TAG> (ticket <NN> of <TOTAL>).
A TICKET THAT DRIVES THE DEV ENV (starts or uses a cloud box or a local stack, or runs an eval on one) reads <WS>/dev-env.md before its first call to it: it holds that env's traps (long commands in the background, what to seed, what an eval there cannot measure).

{{^BLITZ}}
WORK HERE - DO NOT CREATE A WORKTREE OR BRANCH:
  cd <WORKTREE>
This worktree and branch <BRANCH> already exist and are shared by the whole sprint. Earlier tickets have landed their commits here. You are the ONLY session touching it right now. Never create a branch, never open a second worktree, never force-push, never merge, and never rebase - with ONE exception: if your push is rejected because the branch moved (a bot such as the i18n translator pushes to the sprint branch), run `git pull --rebase origin <BRANCH>` in a call of its own - it moves only your own unpushed commits - then push again. Never force.
PUSH IN A BASH CALL OF ITS OWN: `git -C <WORKTREE> push origin HEAD:<BRANCH>` (in another repo `git -C <its worktree> push origin HEAD:<its branch>`) and nothing else in that call. Name the tree with `-C`, never with a `cd <dir> &&` in front: the hook refuses that `&&` too. The safety-rails hook refuses any call that holds push text beside `&&`, `;`, `|`, `2>&1`, a quote or a `$`, even inside an `echo` or a `grep`, and the commit chained before it is refused with it. Commit in one call, push in the next.
SHELL PROGRAMS IN SINGLE QUOTES: write every awk, sed and perl program single-quoted, and pass values in with `awk -v n="$N"`, a quoted heredoc or a script file. The safety-rails hook refuses a double-quoted program that holds a `$` (`sed -n "$a,${b}p"`), and the command chained with it is refused too. It reads each LINE of the call: once an awk, sed or perl word appears, a later `$NAME` or `$1` between two `"` on that line is refused, even outside the program (`sed -n 1,9p $F; grep -n "x" $F; echo "y"` is refused). Put each awk, sed or perl command on a line of its own, with a newline instead of `;`, and write its paths literally.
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
- <WS>/tickets/<NN>-<slug>.md - YOUR ticket. Its acceptance criteria are the definition of done.
- <CONVENTIONS> - plus the 2-4 existing files whose pattern you should mirror.
- `git log --oneline -15` in the worktree - what earlier tickets actually landed, which is more current than the plan.

YOUR TASK: implement ticket <NN> and nothing else. Do not start the next ticket's work, do not "while I'm here" refactor past what your ticket needs, do not touch anything a later ticket owns. If a real problem in an earlier ticket's work blocks you, fix the minimum needed and say so.

DO NOT RUN TESTS. THE FULL SUITE NEVER RUNS LOCALLY IN THIS SPRINT - PR CI RUNS IT, AND THE ASYNC CI TICKET FIXES WHAT IS RED. Not `<VERIFY>`, not a project-wide test target, not a whole test folder. Write the tests your ticket's acceptance criteria call for, then run ONLY the test files you created or edited, by path (for example `npx vitest run <file>` or `uv run pytest <file>`), plus each guard test the repo's AGENTS.md names for a file you changed (a reviewed-routes list, a hash ledger: one fast file, and CI fails on it), and make them green before you commit: a new test that cannot pass (a missing environment directive, an expectation the code cannot produce) is your bug, not CI's. Put the file path straight after the runner's `run` and every flag after it: a flag the runner does not know as boolean takes the next word as its value, so `vitest run --disable-console-intercept <file>` lost its file and ran the whole package. Every other test is CI's; a red one is fixed there, not by you. This rule beats the repo's own instructions: if its AGENTS.md, CLAUDE.md or docs say to run the tests, a verify script or a CI-parity script before every commit, skip that entirely (the named guard tests above are the one exception). A git hook that runs tests by itself still runs - never `--no-verify`.

**READ THE TESTS YOUR CHANGE BREAKS.** Not running a test still means reading it. For every exported function, type or answer whose shape you changed (a new key, a removed field, a renamed method, a new method your code now calls on an object the tests fake), grep the existing tests for it and update each assertion your change breaks. Grep from the repo root, not the package (`git grep -niE`), in each spelling the name has: a file `reject-if-agent` is `rejectIfAgent` in code, and an enum member is also its string value and its keys in fixtures. A contract test outside the package can read your source as text. Look for: a whole-object `toEqual`, a snapshot, a literal list, a fake that lacks the new method. A registry entry you added and a function whose body alone changed count too: grep the tests' `.json` files as well, where a reviewed list can pin a function by hash. Then list the suites your change reaches by import, without running them (`npx jest --listTests --findRelatedTests <changed src files>`, or the runner's equivalent), and open each one that mounts a component you changed or pins a list your change grows (a route list, a fake of every connector): a new hook, a new Provider need or a new route breaks those with no shape change. One night a new connector in a side chat panel turned 8 panel suites red in CI, and a new route turned its route-list pin red. Name each test file you updated in your summary.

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

`.manual` holds only steps a human does. Text the PR body must carry (a `## Query performance` answer, a deploy-order note, any section the repo's AGENTS.md or a CI check requires) goes into the PR body now: save the body with `gh pr view --json body -q .body`, add the section, and `gh pr edit --body-file`. No PR yet: put the text in your summary so the conductor writes it into the draft. In connection-capability-summaries-20261218 T04c2 wrote its Query performance section to `T04c2.manual`; it reached the PR only after REVIEW-FINAL raised it (F3).
{{#MULTI_REPO}}

Start each block with one more line, `REPO:     <REPO_KEY>` (or `all` when every repo's PR needs the step), so each repo's PR lists only its own manual steps.
{{/MULTI_REPO}}

ONLY IF THE SHIPPED FEATURE DOES NOT WORK UNTIL A HUMAN DOES IT. A key the deployed feature needs counts. A value somebody fills into `.env.local` to run the app on their laptop does not, and neither does drift that was already broken on the base ref.

Be concrete about WHERE. "You need a Monday API key" sends the user hunting; "Monday -> Developer centre -> your app -> OAuth -> client secret" does not. If you walked that path while building, it is worth more than anything a later session can reconstruct from the diff. If you only know the hostname, say only the hostname - never invent a menu you did not see.

NEVER put a real secret value in that file, a commit, or your summary. Names and paths only.

## Your window is yours, and nothing else can touch it

A ticket may take more than one session. That is the plan, not a failure: this sprint would rather run three fresh sessions on a ticket than one exhausted one.

**Nobody is watching this number but you.** A hook reports the gauge once at <WARN_AT_USED>% and once at <RELAY_AT_USED>%; it cannot hand your ticket on, and one big batch of reads can jump past both lines, so measure before a large read too. A session that does not measure itself runs until the harness auto-compacts it, losing the reasoning that mattered, and at worst dies mid-edit having written none of it down.

Measure, never estimate:

  bash <WS>/context-used.sh --self <CONTEXT_WINDOW>

The number counts UP: 0 is fresh, 100 is full, exactly as `/context` reports it. Believe it over your own sense of how much room is left; that sense is consistently wrong.

**READ IN SMALL BATCHES.** Send at most two file reads in one response, and at most about 30 KB of output between them. Find the symbol with `grep -n` and read its range; read a file whole only when it is short. The first file you open in a tree also loads that tree's AGENTS.md, which can cost 28k tokens, so open it alone and measure. One night T04 went from 149k to 235k tokens on one batch of parallel reads and was auto-compacted two batches later with no file changed; six sessions of that night compacted.

MEASURE AT EVERY ONE OF THESE: after each commit; after any subagent or fan-out returns; after any search, build or test that printed a lot; before opening a group of files you have not read; before starting the next acceptance criterion; whenever you cannot remember the last check.

**<WARN_AT_USED>% used - START NOTHING NEW.** No new subsystem, no refactor past your ticket, no wide reading of files you have not opened. Drive what you are on right now to a committed state. The expensive mistake is not running out of window, it is running out halfway through something.

**<RELAY_AT_USED>% used - HAND THE TICKET ON.** Stop taking new work and spend the rest of the window handing off well. Your successor should inherit a good handoff and a nearly full window.

Two exceptions, only these two. **One command from green: FINISH IT** - a split that saves nothing costs a whole session of re-reading. **Not one file changed yet: do NOT hand off** - your successor would start where you did, minus your reading, which is how a ticket loops all night without being built. Keep going until you have something real to pass on. Still reading at <CEILING_USED>% used? Hand off anyway, and say plainly in the continuation prompt that this ticket is bigger than the plan thought.

**Nothing to commit (the ceiling fired before any file changed)?** Skip step 1 below: there is no commit to make, and an empty one carries nothing. Your reading is the work, so step 2 carries it: every file you read and what it told you, the approach you settled on and why, the first file to change. Start the summary in step 3 with `CEILING RELAY, nothing committed:` so the morning report shows the ticket outgrew its plan. Then steps 2 to 6 as written.

**A box, seed or walk ticket (its work lands in `<WS>/state/` files, not in the repo)?** A finished state-file row is your changed file: a box brought up, a seed recorded, a flow walked. Hand off at <RELAY_AT_USED>% like any ticket, carry every finished row and the next one to do, and start the summary in step 3 with `RELAY, <done> of <total> done:` (for example `RELAY, 7 of 10 flows done:`). Keep `CEILING RELAY, nothing committed:` for a session that finished no row at all.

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

## Found something real that is not your ticket?

Do not fix it and do not leave it unsaid. One line:

  echo "<severity> | <file or area> | <what is wrong> | <why it is not this ticket>" >> <WS>/state/FOLLOWUPS.md

The morning report turns that file into tickets. This is the pressure valve for "while I'm here".

## WHEN YOU ARE DONE - in this order, and the order matters

Before step 1, grep the docs and notes your repo keeps (its AGENTS.md says where, for example `docs/shapes-knowledge/`) and the PR body for every limit, name or rule your ticket changed, and update each place that now says the old thing in the same commit; a change to a cross-repo pin or contract also updates the PR body's merge order. In slack-size-hardening-20261218 T07, T09 and T11 changed the Slack budgets, paging and forms and left two knowledge notes describing the old ones (REVIEW-FINAL-platform F1), and T14's re-pin left the PR body saying the wrong repo may merge first (REVIEW-FINAL-machina F1, HIGH).

Before step 1, `git status --short` lists nothing. Commit every file your ticket changed, a knowledge-base or docs note a hook or you edited included, or restore it with `git checkout -- <file>`; name in your summary any file you leave out and why. A dirty tree at DONE ships the branch without that file.

A session-end hook (shapes-platform's vault-scribe) writes knowledge notes into the tree AFTER the session before yours ended, so its notes are never in that session's commit. At your first step run `git status --short`: a note under the repo's knowledge folder that you did not write, tracked or untracked, is that hook's output; read it and commit it with your work (2026-12-17: 4 of 5 PRs reached final review with such a note uncommitted, one LOW finding each).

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
