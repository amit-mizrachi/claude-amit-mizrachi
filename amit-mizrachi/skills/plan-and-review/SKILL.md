---
name: plan-and-review
description: Write a design plan and an implementation plan, harden each with Codex review rounds (Astra 6.2 by default), then present both as one readable page before anything is built. Use when the user says "plan and review", "plan then codex review", "plan -> review -> impl plan", or wants plans a night sprint (or a human) will build from after approval.
---

# Plan and review

Two plans, each _hardened_ by an outside reviewer, then one readable page. Nothing is built here; the output is
what a night sprint (or a human) builds from.

Defaults, unless the invocation says otherwise: reviewer **Codex via the codex-bridge MCP, model `gpt-6.2-astra`,
effort `high`, sandbox `read-only`**, **max 3 rounds per plan**, one review at a time. Workspace
`~/.claude/night-sprint/<slug>/`, outside every repo: plans are local artifacts, never committed.

## Steps

1. **Ground it in code.** Read the code the change touches, on the branch it will base on (`git show <sha>:<path>`
   when that branch is not checked out). Every claim about "what exists" carries a `file` and function name.
   Done when: each change in the plan names the files and call sites it touches.

2. **Write `PLAN.md` (design).** Business why (plain, 2-3 sentences, what it does NOT solve), what exists
   (verified), the changes, items that need a human reviewer (permissions, access control, infra), out of scope,
   open questions, verification. Ticket, base branch, PR count, flag or no flag: from the invocation.

3. **Best-practices sweep on `PLAN.md`.** Before any review round, judge every backend and data choice twice:
   against the repo's own patterns (read its `AGENTS.md` / `CLAUDE.md`: layering, ORM over raw SQL, who owns the
   database, soft deletes, tenant scoping, permissions composed from existing rules, side effects in named
   workflow steps, deploy order, query performance, data residency and retention) and against common industry
   practice for that kind of work (webhooks: signing, replay window, idempotency, size/type limits; outbound
   calls: timeouts, retry classes, idempotency keys, SSRF, token caching, secret storage; files: real-type
   check, caps, streaming, retention, versioned-bucket expiry; jobs: final vs retryable errors).
   Write a `## Best-practices sweep` table: choice / verdict (Good, Acceptable for v1 with its limit, Change) /
   the pattern to copy with a real repo path. Every "Change" goes into the design before step 4.
   Done when: every new route, table, file path, outbound call and permission in the plan has a row.

4. **Review rounds on `PLAN.md`.** `codex_start` with the defaults. Open the prompt with: "This is a direct deep
   review of a plan. Do not edit any file." Give the plan path, the pinned commit and key paths; ask for findings
   ranked Critical / Important / Minor with file:line evidence, a fix, confidence 0-100 (drop under 60), answers
   to the open questions, a check of the best-practices sweep (missing rows, wrong verdicts), and a final
   verdict line "ready" or "needs another round". Poll with `codex_check` (`wait_seconds`).
   Then for each finding: verify it against the code yourself, apply the confirmed ones by re-thinking the
   design (shared root cause first, never per-finding patches), record rejected ones with the reason. Bump the
   plan version and keep a `## Review log` (round, finding, fixed / rejected + why, `codex resume <id>`).
   Next round: `codex_reply` on the same session ("re-review v<n>: only the changes and whether each fix holds").
   Done when: the verdict is "ready", or 3 rounds ran (then list what is still open).

5. **Write `IMPLEMENTATION.md`.** Per change: files to edit or add, order (migration, server, service, client,
   docs), tests per file, commands to verify (targeted tests with low parallelism, lint, typecheck), the UI
   check and where its screenshots go, deploy order, PR body sections. Carry the sweep's "Change" rows into
   concrete steps, and name the error classes (final vs retry), timeouts, caps and retention each new path uses.
   Done when: a fresh session could build it without reading this conversation.

6. **Review rounds on `IMPLEMENTATION.md`.** Same as step 4, new Codex session, same max rounds, same log.

7. **Present it readable.** One HTML page beside the plans (`<slug>.html`), plain words, short main lines with
   grey sub-bullets for detail: the why, what exists / extended / new, decisions (each with its why), the
   best-practices sweep (Change and Acceptable-for-v1 rows only), what the reviews changed (one line per fix),
   still open, what needs a human. Open it locally; publish it only when the user asks. In chat: 5-8 lines,
   the open decisions in bold, every `codex resume <id>` line.

## Rules

- Decide and log; ask only for decisions that change the design. Permission, access-control and infra items
  always go to a human.
- A finding is a claim until the code confirms it.
- Plans and pages stay outside the repo until a PR carries what belongs in its docs.
- Without codex-bridge, run each round as one `deep-review` subagent on the plan and say so in the review log.
