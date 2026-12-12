---
name: fable-astra-review
description: "Review code with two independent reviewers side by side, each running deep-review: one Fable subagent (the latest Fable model) and Astra 6.3 (Codex gpt-6.3-astra at xhigh effort through codex-bridge). Wait for both reports, then address all findings: merge them, verify each against the code, fix the confirmed ones, and re-review the fixes once with both reviewers. Use when the user runs /fable-astra-review, optionally naming a PR number, a branch, or nothing (uncommitted work and the current branch)."
disable-model-invocation: true
argument-hint: "[PR number | branch | nothing for the current work]"
---

# fable-astra-review

`deep-review` with two reviewers instead of one Opus: a **Fable** subagent and **Astra 6.3** (Codex), both reading the same diff, neither seeing the other's report. Then this session acts on what both find. One fix pass and one re-review of the fixes. This session does the fixing; the reviewers only read.

Claude Code only. It needs the `Agent` tool, access to a Fable model, and the codex-bridge MCP (it ships in this plugin).

## Step 1 - Pin the target in this session

Resolve exactly what gets reviewed **before** starting any reviewer, using `amit-mizrachi:deep-review` Step 1 (read that skill's `SKILL.md`):

- **Nothing named**: uncommitted work is snapshotted into an unreferenced commit, otherwise `HEAD`. Base is the merge-base with `origin/<default branch>` (fetch first).
- **A PR number**: `gh pr view <n> --json baseRefOid,headRefOid,headRefName,body,url`, and use exactly its base and head. If the local checkout is not on the PR's head, check it out into a new worktree (`git worktree add <dir> <headRefName>`) instead of switching branches under the user.
- **A branch**: its head, against the merge-base with the default branch.

Record `REPO` (absolute path), `BASE_SHA`, `HEAD_SHA`, and the intent, quoted verbatim per deep-review Step 2 (PR body, ticket text or plan; "none given" if there is none). If base equals head, say there is nothing to review and stop.

## Step 2 - Start both reviewers in parallel and wait

Both reviewers get the same fixed inputs and the same review prompt. Never give either one the other's report or earlier findings: that anchors it.

The prompt for both (fill in the values):

```
You are the reviewer for one code review. Load the `amit-mizrachi:deep-review` skill and follow it, with these fixed inputs:

- Repo: {REPO}
- BASE_SHA: {BASE_SHA}
- HEAD_SHA: {HEAD_SHA}
- Description: {ONE_LINE_WHAT_CHANGED}
- Requirements (verbatim): {INTENT}

Steps 1 and 2 are already done: use the values above and do not recompute them.
For Step 3, YOU are the single reviewer. Fill in `references/reviewer-prompt.md` and do the review yourself in this session, as the skill's Codex path describes. Do not spawn any Agent, workflow or fork.
You are read-only: no edits, commits, pushes, posted comments or network calls other than `git fetch`.
Return the Step 4 report as your final message: the verdict, the counts by severity, every finding with confidence >= 50 (file:line, what is wrong, why it matters, the fix, severity, confidence), the permission or access-control items, and the "Declined to judge" list.
```

Start both in the **same message**, so they run at the same time:

1. **Fable** - one `Agent` call:
   - `subagent_type: general-purpose`
   - `model: fable` (resolves to the latest Fable model; `claude-fable-5-2` at the time of writing)
   - `effort: high`
   - `description: "Fable deep-review"`
   - `prompt`: the block above.
2. **Astra 6.3** - first `codex_status` (codex-bridge) to check Codex is installed and logged in. Then one `codex_start`:
   - `model: gpt-6.3-astra`
   - `effort: xhigh`
   - `sandbox: read-only`
   - `cwd`: `REPO`
   - `prompt`: the block above. If Codex cannot load the skill by name, add the absolute path of this plugin's `skills/deep-review/SKILL.md` to the prompt.

   Show the user the `codex resume <session_id>` line at once.

Then **wait** for both. Tell the user both are running and roughly how long they may take (a large diff can take 30+ minutes; xhigh Astra is often the slower one). Poll Astra with `codex_check` at a slow pace; the Fable subagent sends its own completion notification. Do not review the diff yourself in the meantime, and do not start a third reviewer.

**When a reviewer is unavailable:**

- Fable fails because the model is unavailable, or Astra fails (Codex not installed or not logged in, or the run fails twice): tell the user which one and why, and go on with the other reviewer's report. Say in the report that only one reviewer ran.
- Both fail: stop and report it. Do not fall back to another model silently; offer `/amit-mizrachi:deep-review` (Opus) instead.

## Step 3 - Address both reviews

Follow deep-review Step 5, in this session:

1. **Merge the two reports** into one list. Two findings are the same when they point at the same code and describe the same defect; keep one row, note "both", and keep the higher severity. Tag every other row "Fable" or "Astra". A finding both reviewers raised is stronger evidence, but it still needs verification.
2. **Verify every finding** against the code at `HEAD_SHA`. Mark each as confirmed, partly or wrong, with a one-line reason. Either reviewer can be wrong, so never fix on its say-so alone. When the two reviewers contradict each other, decide from the code and say why.
3. **Fix the confirmed ones**, and the confirmed part of a "partly". Use the smallest change that resolves the finding, in severity order. Do not fix anything that touches permissions, access control or visibility rules: list it for a human.
4. **Check**: run the repo's formatter or lint check, its typecheck, and the tests that cover the changed code (by file name or filter). Run the full suite only when the repo's own instructions require it. If a fix cannot be made green, revert that fix and record it as not fixed, with the failure.
5. **Land the fixes in the right place**:
   - Uncommitted work: leave the fixes uncommitted in the working tree, next to the user's work.
   - A branch or PR: commit with a message that names the findings, then push to the same branch. Never force-push, never use `--no-verify`, and never push to the default branch.

## Step 4 - Re-review the fixes once

If Step 3 changed any code, run Step 2 again on the fix diff only, with both reviewers (the same ones that ran in round 1): `BASE_SHA` is the commit before the fixes (for uncommitted work, the earlier snapshot) and `HEAD_SHA` is a fresh snapshot or the new head. Start fresh sessions; do not continue the round-1 Codex session or subagent. Address their confirmed findings the same way. Do **not** go round a third time: report anything still open instead.

## Step 5 - Report

- Each reviewer's verdict and counts by severity, and the `codex resume <session_id>` lines.
- A table with one row per merged finding: severity, confidence, file:line, found by (Fable / Astra / both), verdict (confirmed / partly / wrong), outcome (fixed in `<sha>` / fixed, uncommitted / not fixed: reason / needs a human).
- What the re-review found.
- The checks you ran and their results.
- Anything for a human: permission changes, fixes that could not be made green, and a reviewer that did not run.

## Never

- Never run more than these two reviewers per round, or more than two rounds.
- Never show one reviewer the other's report.
- Never post PR comments from this skill. To answer reviewers on GitHub, use `/amit-mizrachi:address-review`.
- Never write a code-review attestation (see deep-review "Never").
