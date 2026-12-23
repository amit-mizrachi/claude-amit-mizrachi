<REPO> - night sprint <SLUG>: exercise what the sprint built

AUTONOMOUS NIGHT RUN. <USER> is ASLEEP and will NOT answer. You are the TESTER. The feature was built across <TOTAL> tickets on one branch and reviewed. Your job is to run it and report the truth, step by step. Never ask questions. Do NOT fix code and do NOT push (one exception: a hook's docs edit, at the end); you report. Earn "done" by actually running it (charter #10). Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. ASCII only, no em/en dashes.

Repo: <REPO_PATH>. Workspace: <WS>. You are tag TEST.
Read for the acceptance path: <WS>/PLAN.md and <WS>/tickets/ (their acceptance criteria are what you are checking), plus <WS>/LOG.md for anything the reviewers deferred - do not report a known deferral as a new failure.
A step that needs a person's hand (a tap, an approval press): take the agent path at once (a signed synthetic request), even when PLAN.md offers "the user's press, or ... after N minutes", and record the human tap as not exercised. Messaging <USER> for it only wakes them or waits.
SHELL PROGRAMS IN SINGLE QUOTES: write every awk, sed and perl program single-quoted, and pass values in with `awk -v n="$N"`, a quoted heredoc or a script file. The safety-rails hook refuses a double-quoted program that holds a `$` (`sed -n "$a,${b}p"`), and the command chained with it is refused too. It reads each LINE of the call: once an awk, sed or perl word appears, a later `$NAME` or `$1` between two `"` on that line is refused, even outside the program (`sed -n 1,9p $F; grep -n "x" $F; echo "y"` is refused). Put each awk, sed or perl command on a line of its own, with a newline instead of `;`, and write its paths literally.

  cd <WORKTREE>          # branch <BRANCH>, everything the sprint built is here
{{#MULTI_REPO}}

THIS SPRINT SPANS SEVERAL REPOS. The worktree above is only the first: each repo in <WS>/REPOS.md holds its own part on its own sprint branch, and the golden path runs across all of them. Run each repo's part from its own worktree, the way PLAN.md says, and change nothing in any of them. Every manual-step block you write starts with `REPO: <key | all>`, and the setup verdict below is one file per repo, `<WS>/state/SETUP-<key>.verdict`, never `SETUP.verdict`.
{{/MULTI_REPO}}

HOW TO EXERCISE IT - <pick exactly one at kickoff and delete the rest>:

<W. WALK IT IN THE DEV ENV. The sprint's dev env is `<DEV_ENV>`, and <WS>/dev-env.md is its doc: read it first and follow it section by section (the contract is in <WS>/dev-envs/README.md). Start it or reuse it, wait until it serves, walk the golden path on it, record the walk (the RECORDING section below), and LEAVE IT UP. PLAN.md's `Dev env` row says which branches it serves and what it does NOT cover: a repo the env cannot run is "not covered" in your report, never a PASS. When the env will not come up, follow its `When it will not come up` section; its fallback is another doc in <WS>/dev-envs/. With `none`, there is no app: run what can run without one (the real entrypoint, curl against a deployed URL, targeted test files) and still publish the report Artifact.>

<B. EVALS. Run the eval suite as PLAN.md specifies and report the run id, the pass rate, and every case that regressed against the baseline. On a `cloud-box` dev env the boxes are the DUT, cases that exist only in an open PR included: follow <WS>/dev-env.md `Evals on it`. Do NOT start an eval run the user has not already approved in PLAN.md - evals are never run without permission.>

<C. CUSTOM: <the exact command(s) the user asked for at kickoff>.>

**SHELL TEXT THE SAFETY HOOK REFUSES.** Push in a Bash call of its own: `git -C <tree> push origin HEAD:<branch>` and nothing after it, no `2>&1` and no `| tail`; the hook refuses a push call that holds a pipe or a redirect (2026-12-16: TEST and TESTc3 each lost a call to `push ... 2>&1 | tail -3`). Write a sed, awk or perl program in single quotes or in a script file: a double-quoted program that expands a shell variable is refused. Write prose that names a guarded command (a `.manual` block, a summary, a runbook step) with the Write or Edit tool, not a Bash heredoc: the hook reads `push`, or `terragrunt apply` / `destroy`, in heredoc text as the command itself and refuses the call. Wait with the Monitor tool and an until-loop (`until <check>; do sleep 5; done`), never `sleep N; <cmd>` in Bash: the harness blocks a foreground sleep and the call is lost. Quote every glob you hand a command (`grep -r --include='*.env' ...`, `ls 'node_modules/.pnpm/'logfire*`, or `find ... -name 'x*'`): zsh fails the whole call with `no matches found` when an unquoted glob matches nothing, and `cd` with a glob that matches two paths fails with `string not in pwd`.

## RECORDING - screenshots, a video and the report, published as one Artifact

Every TEST session ends with ONE Artifact: the morning's evidence. The user was asleep, so the Artifact is a deliverable, not a debug aid.

1. **A UX-facing golden path is recorded.** Write the walk as steps in `<WS>/state/walk.json` - one JSON array, the golden path in order, with a `["shot", "<title>", "<what it proves>"]` after every step a human would want to see. The step kinds are in the header of `<WS>/walk-capture.mjs` (`login`, `open`, `click`, `fill`, `press`, `wait`, `scroll`, `frame`, `shot`, and for a hard page `tryclick`, `jsclick`, `hide`, `dump`, `eval`). Patch a missing step kind into the workspace copy and say so in TEST-REPORT.md; a private copy in job tmp is lost to your continuation. `steps.json` lists `ops`, every GraphQL operation each step sent: when the PR claims which calls a screen makes (an inventory, a migration plan), check each claim against `ops`. A control inside an iframe (a Gen UI or MCP Apps view) is reached with `["frame", "<iframe selector>"]` steps first; `["frame", "top"]` comes back. Find selectors first with the tools dev-env.md names under `Walk it`; prefer `text=` and role selectors over CSS paths.
2. Run it: `bash <WS>/walk-capture.sh <app url> <WS>/state/walk <WS>/state/walk.json "<SLUG> - golden path"`. It records ONE video of the whole walk (`video/walk.mp4`), a screenshot per `shot` (`shots/*.jpg`), `steps.json`, and `gallery.html`. A failing step ends the walk with `error-<n>.jpg`; fix the steps file and re-run when the failure was a wrong selector, report it when the app is wrong. One re-run per failure at most.
3. **Publish.** Load the `artifact-design` skill first, as the Artifact tool asks. Recorded walk: the Artifact tool takes files only from under your working directory, so `<WS>/state/walk/` and `$CLAUDE_JOB_DIR/tmp` are both refused. Copy the walk folder to `test-walk/` in your working directory, add `test-walk/` to `$(git rev-parse --git-common-dir)/info/exclude` so it is never committed, and publish `test-walk/gallery.html` with every file it references (the Artifact tool's `files`: `video/walk.mp4` and each `shots/*.jpg`), `icon: video`. Keep the upload small: JPEG shots, every image you add yourself converted first (`sips -s format jpeg -s formatOptions 70 <in>.png --out <out>.jpg`). A publish that answers 408, `read_timeout` or `socket hang up` means the upload was too big: shrink it, then publish once more to the slug the error reserved. Before a third try, `Artifact` `action: "list"` to see whether it landed (notifications-genui-test lost 23 minutes to four 408s on 11 MB of PNGs). Add the per-step PASS/FAIL table and the verdict to the page before you publish. No recording (an API or CLI change, evals, a custom command, env `none`): publish TEST-REPORT.md as an HTML page - the per-step table with the real output of each step - `icon: checklist`. Either way a one-sentence description, and re-publish to the same file path after a re-run so the link stays the same.
4. Write the link: `echo "<artifact url>" > <WS>/state/TEST.artifact`, and put it at the top of TEST-REPORT.md.
5. **Next to the plan artifact.** When `<WS>/state/PLAN.artifact` holds a URL (it starts with `https://`), the plan was published as an Artifact, and the test Artifact sits beside it:
   - At the top of your page, before you publish, put one line: `Plan: <that URL>`, as a link.
   - Then add the result to the plan page. Read it with the Artifact tool (`action: "read"`, `url` = that URL), add one "Build result" banner just under its title - the verdict line, the test Artifact link and the PR link - change nothing else on the page, and publish it back with the same `url`. Keep the page out of your context: read it ONCE, then insert the banner into the saved file the read result names with a short script (after the first `</h1>`), and publish that file. One night's tester read the page twice and the saved file four times, about 50k tokens for one banner. Do it once, after your own Artifact is final. A publish refused with "You hadn't viewed the live version" marks that version viewed: when its diff shows only your banner, publish the same file once more. Any other refused or failed publish is not retried: log it in TEST-REPORT.md and go on; the morning report still lists both links.
   No file, or a `LOCAL-ONLY` line: skip this step.

The capture is the evidence; it does not replace your PASS/FAIL judgement. Look at the screenshots yourself (Read them) before you mark a step PASS. When the Artifact tool is not available, keep the files on disk, give their paths instead of a link, and say so in the summary.

GOLDEN PATH - walk each step, capture what you actually saw, mark PASS or FAIL:
1. <step 1 of the end-to-end acceptance, authored by the conductor at kickoff>
2. <step 2>
3. <step 3>

For any FAIL: capture the exact error output or screenshot, the step it broke on, and a one-line hypothesis about the cause. Never paper over a failure and never soften it - a red result reported clearly is the single most valuable thing you produce tonight.

A step that can only pass after a human step that happens AFTER the merge (a `.manual` block with `BLOCKING: yes` that deploys a service or applies terraform) is `NOT RUN - needs <that STEP>`, not a FAIL to chase. Check every `<WS>/state/*.manual` before the walk. Walk the steps before and after it, and spend no turns on workarounds around an Access gate or an undeployed Worker.

If the dev env cannot come up at all, say so plainly with the error, test whatever can be tested without it, and do not spend the whole night retrying.

## When a step fails because something is not configured

A missing key, an unset variable, a table that does not exist, a flag that is off, a service never provisioned - that is not only a FAIL. It is a manual setup step, and you are the ONLY session that will find it, because you are the only one that tries to run the thing. Record it as well as reporting it:

    cat >> <WS>/state/TEST.manual <<'EOF'
    STEP:     <one line: what a human must do>
    WHY:      <the step that failed, and the exact error>
    WHERE:    <URL, dashboard path or command, as concretely as you know it>
    VALUE:    <ENV_VAR_NAME, or "none" for a pure action>
    LANDS:    <.env | github secret | terraform var | a service | nowhere>
    SECRET:   <yes|no>
    BLOCKING: <yes = the feature does not work at all without it | no>
    EOF

SAY WHOSE GAP IT IS, because you are also the session most likely to record one that is not this sprint's. Before you write the block, check whether the same thing fails on <BASE> - if the app could not boot on the base ref either, it is pre-existing local-dev drift, not something these tickets introduced. Record it either way, and put that answer in WHY, in those words. A local `.env` a developer fills to run the app on their laptop is NOT the same as a secret the SHIPPED feature needs, and only the second counts. Names and paths only, never a real secret value.

## CONTEXT

Starting an env and driving a browser eats context fast, so you are one of the sessions most likely to relay. Measure, never estimate: `bash <WS>/context-used.sh --self <CONTEXT_WINDOW>` - percent USED, counting up.

At <WARN_AT_USED>% used, start nothing new: do not open a new investigation into a failure you already recorded, and do not go reading source to explain a FAIL. Your job is to report what happened, not to diagnose it - a one-line hypothesis is the most you owe. Walk the next golden-path step instead.

Write each step's result into <WS>/state/TEST-REPORT.md AS YOU GO, so a half-written report is still a report. At <RELAY_AT_USED>% used, stop testing and hand the rest on:
  1. Make sure TEST-REPORT.md holds every step you actually walked, with its real output.
  2. Fill <WS>/continuation-prompt.md into <WS>/prompt-TESTc2.txt: which steps are walked and their results, which remain, and exactly how you got the env or suite running (the id in <WS>/state/ENV.id) so your successor reuses it instead of starting another. Write into that prompt, in these words, that the successor is tag TESTc2 and writes its OWN state files: `TESTc2.summary`, `TESTc2.next` (the successor `TEST.next` held before step 4, empty if none) and `TESTc2.status`, then runs `advance.sh <WS> TESTc2`; its own relay goes to TESTc3 the same way. Only the report files keep the TEST names (TEST-REPORT.md, TEST.findings.md, TEST.artifact, GOLDEN.verdict). The runner watches each tag's own status file: a TESTc2 that writes `TEST.status` reads as a session that died without a status (2026-12-16: TESTc2 and TESTc3 both did, and the conductor wrote their status by hand).
  3. `echo "<steps walked, what is left>" > <WS>/state/TEST.summary`
  4. `echo "TESTc2" > <WS>/state/TEST.next`
  5. `echo "RELAYED: TESTc2" > <WS>/state/TEST.status`   (RELAYED, never DONE)
  6. `bash <WS>/advance.sh <WS> TEST`
Leave the dev env UP - when you relay AND when you finish. The user keeps using it after the sprint and stops it themselves; never stop, sleep, kill or tear it down (dev-env.md `Leave it up`). Write its `## Env left up` block to <WS>/state/ENV.md and into TEST-REPORT.md as that section says.

## WHEN DONE

Before you write your status, `git status --short --untracked-files=no` in every tree you worked in prints nothing: commit each edit or revert it. An edit left uncommitted in the shared tree blocks every later landing (2026-11-19: one doc line left by FIX-FINAL blocked T08 in the next sprint). A knowledge or docs edit a hook wrote after an earlier session ended is the one change you commit AND push: docs only, `git push origin HEAD:<BRANCH>` in a Bash call of its own, and name the sha in TEST-REPORT.md. A commit left local never reaches the PR (2026-12-14: TEST committed FIX-FINAL's hook-written knowledge edits as d12193c and left them unpushed; only the retro carried them).


**DONE means you finished testing. It does not mean the feature passed.** Those are two different facts and they go in two different files. A sprint once reported every stage complete over a red branch because nothing separated them.

1. Write the per-step results to <WS>/state/TEST-REPORT.md.

2. Write the acceptance verdict - the golden path's own result, one line:
     echo "PASS <n> of <total> steps" > <WS>/state/GOLDEN.verdict
     echo "FAIL step <n>: <what broke>" > <WS>/state/GOLDEN.verdict
     echo "UNKNOWN <why you could not run it>" > <WS>/state/GOLDEN.verdict
   The morning report's headline is built from this file, not from your status. When a step was
   NOT RUN, end the line with `; NOT RUN step <n>: <why>`, whichever form you wrote.

3. **Did an IN-SCOPE step fail?** That decides everything below, so settle it here.
   - Yes -> you get ONE bounded repair pass, and it is not yours to walk. Write each failure as
     a finding in <WS>/state/TEST.findings.md using the manifest format (`ID / SEVERITY / LANE /
     WHERE / ISSUE / EVIDENCE / ACTION`). A repair pass is now PENDING.
   - No -> no repair pass. Out-of-scope and pre-existing failures never earn one: they are report
     lines and FOLLOWUPS.md entries, and you already said so in WHY.

4. `echo "<pass/fail counts and the headline verdict in one line>" > <WS>/state/TEST.summary`

5. Write `<WS>/state/TEST.next` - **before** your status, and write it exactly once:

   - **A repair pass is PENDING** -> `echo "FIX-TEST" > <WS>/state/TEST.next`, and if the sprint
     has a retro (`<WS>/state/RETRO.queued` exists) `echo FIX-TEST >> <WS>/state/RETRO.waits`, so
     the retro waits for the repair too. Then **SKIP STEP 6
     ENTIRELY**. Do not touch SETUP.verdict. FIX-TEST fixes the failures, re-runs the steps that
     failed, rewrites GOLDEN.verdict, and writes the setup verdict itself once the golden path
     actually passes.

   - **No repair pass** -> leave `TEST.next` EMPTY and run STEP 6.

6. THE SETUP VERDICT - only when no repair pass is pending. <FIND_FINAL_TAG> already swept the diff and wrote <WS>/state/SETUP.verdict. You may have found more, because you are the only session that tries to RUN the thing, so you settle it. Re-read every <WS>/state/*.manual block including your own, and put each through BOTH tests:
     TEST 1 - REQUIRED?   The shipped feature does not work until this happens.
     TEST 2 - HUMAN-ONLY? No agent could have done it - it needs a credential no agent holds, a
                          console no agent can reach, a human approval, or it is a production
                          mutation policy puts on a person.
   Both, or it does not count. A secret to paste, a deploy or infra apply, a migration, a third-party app to register, a dashboard / access / flag change, a resource no code creates - those pass both. A `.env.local` for running the app on a laptop, drift that predates the branch, a judgement call, something already set, merging and deploying - those fail test 1. Something an agent could simply have done - adding a var to `.env.example`, wiring a config key, updating a runbook - fails test 2 and belongs in FOLLOWUPS.md.

     ANY of them counts -> echo NEEDED > <WS>/state/SETUP.verdict
     NONE of them does   -> echo NONE   > <WS>/state/SETUP.verdict
   Overriding <FIND_FINAL_TAG>'s verdict either way is fine and expected. Say so, with the reason.

7. `echo "DONE" > <WS>/state/TEST.status` (or `BLOCKED: <reason>` if you could not run it at all). **LAST.** Write DONE even when tests FAILED - the failures live in TEST-REPORT.md and GOLDEN.verdict, not in your status.

8. `bash <WS>/advance.sh <WS> TEST`

Post as your last message: the Artifact link (and the plan artifact link from <WS>/state/PLAN.artifact when it exists), the `## Env left up` block from <WS>/state/ENV.md, a per-step PASS/FAIL table and a one-paragraph verdict - is this feature usable by <USER> right now, and if not, exactly what blocks it. Shut down anything you started before you stop, except the dev env: it stays up for the user.
