# amit-mizrachi

Fourteen [Claude Code](https://claude.com/claude-code) skills for running work you are not
sitting and watching - handing a session off, turning a feature into a spec and tickets, taking
it through the night, reviewing it with one deep reviewer, researching a product question end to end, taking a feature from idea to
plan to PR, and keeping a big effort's map legible - plus `codex-bridge`, an MCP server that lets
Claude ask OpenAI Codex for a second opinion, `night-watch`, a live terminal board of every
sprint and marathon in flight, and the macOS hook that stops your machine sleeping through it.

## Install

```
/plugin marketplace add amit-mizrachi/claude-amit-mizrachi
/plugin install amit-mizrachi@amit-mizrachi
```

Start a new session (or `/clear`). The skills then appear as `amit-mizrachi:next-prompt`,
`amit-mizrachi:night-sprint`, `amit-mizrachi:product-research`, `amit-mizrachi:to-spec`,
`amit-mizrachi:to-tickets`, `amit-mizrachi:night-marathon`, `amit-mizrachi:deep-review`,
`amit-mizrachi:mywayfinder`, `amit-mizrachi:fable-astra-review`, `amit-mizrachi:review-and-fix`,
`amit-mizrachi:address-review`,
`amit-mizrachi:wait-what`, `amit-mizrachi:wait-whattttttt`, `amit-mizrachi:retro`, and
`amit-mizrachi:writing-for-agents`.

## How to use night-sprint and night-marathon

The two skills do long work while you are away. Both **ask nothing once you invoke them**: every
setting comes from what you type, or from a default. So the one moment you control the run is
the invocation. Put everything you care about in it.

### Which one do I use?

| You have | Run | You get |
|---|---|---|
| A clear feature: a spec, tickets, an issue, or a conversation that already settled the design | `night-sprint` | one PR, ready for review |
| An idea, but no plan yet. You want the code read, the UI mocked up and the decisions laid out first | `night-marathon` | a plan page with mockups and decisions, then one PR |
| A question, not code ("should we...", "how do others...") | `product-research` | one page of cited findings |
| A change one session can finish in an hour | none of them | do it in a normal session |

A rule of thumb: if you could write the tickets yourself right now, use `night-sprint`. If you
would first need a day of reading code and talking to people, use `night-marathon`.

### Before the first run

- **Claude Code with the `claude` command**, on an account where `auto` permission mode is
  available. Both skills start background sessions with `claude --bg`. A claude.ai chat cannot
  run them.
- **Start from the repo.** Invoke from a session whose working directory is inside the repo, or
  name it (`repo: <path>` for `night-marathon`).
- **Optional: Codex.** `npm install -g @openai/codex && codex login` once. Then `night-marathon`
  gets a second opinion on its plan, and you can name Codex reviewers for `night-sprint`.
- **Optional: your reviewers.** One line in `~/AGENTS.md` (or the repo's `AGENTS.md`) sets who
  reviews every sprint, for example `night-sprint reviewers: fable 5.2, astra medium`. With no
  line, one Opus `deep-review` reviews.
- **Your Mac stays awake by itself.** The `caffeinate` hook ships in this plugin. Keep the lid
  open and the power cable in.

### `night-sprint`: build a known feature overnight

```
/amit-mizrachi:night-sprint <feature | spec path | ticket dir | issue URL> [options]
```

| Option | Values | Default | When to change it |
|---|---|---|---|
| `speed:` | `serial`, `blitz` | `serial` | `blitz` when the tickets are truly independent and you want it done sooner. It costs more tokens and quota per hour |
| `parallel:` | a number | `3` | only with `blitz`: how many tickets build at once |
| `test:` | `none`, `dev-stack`, `evals`, or a command | `none` | when a session should boot the stack or run evals and walk the golden path at the end |
| `permission:` | a Claude Code permission mode | `auto` | almost never. `acceptEdits` stalls on the first shell prompt |
| `reviewers:` | a roster, same form as the AGENTS.md line | the AGENTS.md line, else one `deep-review` | for one sprint that needs other reviewers |

Examples:

```
# Tickets already exist (one markdown file per ticket)
/amit-mizrachi:night-sprint .scratch/bulk-export/issues/

# A spec file. The sprint cuts it into tickets itself with to-spec and to-tickets
/amit-mizrachi:night-sprint docs/specs/bulk-export.md test: dev-stack

# A GitHub issue, with independent tickets built side by side
/amit-mizrachi:night-sprint https://github.com/acme/app/issues/412 speed: blitz parallel: 4

# After you talked the design through in this session
/amit-mizrachi:night-sprint the CSV export we just agreed on
```

What happens: the session you invoked from becomes the **conductor**. It gets or cuts the
tickets, writes a workspace at `~/.claude/night-sprint/<slug>/`, launches ticket 01 and starts
a runner, then writes no code itself. Tickets land one after another on one branch. Reviews read
snapshots while the next ticket keeps building. At the end one session fixes every review finding,
the PR leaves draft, and an async CI session fixes red checks.

In the morning, read in this order:

1. The **PR**. Its body has "Manual steps after merge" when there are any.
2. **`LOG.md`** in the workspace, `## Decided without asking`: every call the sprint made for
   you. If one is wrong, that is the first thing to fix.
3. The **morning report**, the conductor's last message (`claude attach <short id>` to the
   conductor). Its session ledger, one row per session with revived and relayed ones too, is
   also in `LOG.md`.

Good practice:

- **The night is as good as the tickets.** Before you invoke, put the gotchas, the files to
  avoid and the acceptance criteria in the tickets or the conversation. The sessions cannot ask
  you.
- **For `blitz`, the "Blocked by" edges must be real.** Edges that only follow the numbering
  turn blitz back into serial at a higher price.
- **Stay serial when in doubt.** Serial has no merge conflicts and no contracts to freeze.
- The sprint **never merges or deploys**. You review and merge the PR.

### `night-marathon`: from an idea to a PR

```
/amit-mizrachi:night-marathon <feature description> [options]
```

| Option | Values | Default | When to change it |
|---|---|---|---|
| `mode:` | `autonomous`, `review` | `autonomous` | `review` when you want to pick the plan's decisions before anything is built |
| `repo:` | a path | the repo you are in | when you invoke from outside it |
| `depth:` | `quick`, `standard`, `deep` | `standard` (5 research questions) | `quick` (3) for a small feature, `deep` (8) for a wide one |
| `sources:` | connector names | up to four connectors that may hold earlier talk about the feature | when you know where that talk is, for example `slack, monday` |
| `test:` | same as `night-sprint` | `none` | when the build should boot the stack or run evals |
| `speed:`, `parallel:` | same as `night-sprint` | `serial`, `3` | `blitz` makes both research and build parallel |

Examples:

```
# Build the recommended plan without stopping
/amit-mizrachi:night-marathon Let admins export the people directory to CSV, with a column picker

# Stop at the plan so you pick the decisions, and read the Slack and Monday history first
/amit-mizrachi:night-marathon Approval chains for time-off requests mode: review sources: slack, monday depth: deep
```

What happens, in three stages:

1. **Research** reads a pinned snapshot of the repo (never your own checkout), the web and the
   sources, and cites every claim. When the feature has UI, one question is always the repo's
   own UI kit.
2. **Plan** drafts the plan, gets Codex's second opinion when it is connected, and publishes a
   short page: mockups built from the repo's real components, and at most five decisions, each
   with a recommendation.
3. **Build** runs a `night-sprint` on the chosen plan and opens one PR.

In `review` mode the run stops after stage 2 and sends you the plan link. On the page, choose an
option for each decision, press **Copy decisions**, then `claude attach <short id>` (the id is in
the notification) and paste. Picking is the approval: the build starts and asks nothing more.

The workspace is `~/claude-research/<slug>-<date>/`. Read `BRIEF.md` there right after launch: its
`## Decided without asking` list shows every default the run took. Expect a few hours for
research and plan at `standard` depth, then a night for the build.

Good practice:

- **Use `review` for anything users will see**, or when a decision is expensive to undo.
  Use `autonomous` when you would accept the recommendations anyway.
- **Say who the feature is for and what is out of scope** in the description. The research
  questions come from those words.
- **Name `sources:`** when the earlier discussion lives in one place. The default guesses.

### Watching and steering a run

| To | Do |
|---|---|
| See every run, stage by stage | `night-watch` in any terminal |
| Look into one session | `claude agents`, then `claude attach <short id>` |
| Find out what went wrong | `state/EVENTS.log` in the workspace (`phases/state/EVENTS.log` for a marathon) |
| Change a setting after launch | stop the run and invoke again with that setting named |

You do not need to watch. The runner revives sessions that die and waits out spending limits by
itself. A run that needs you shows at the top of `night-watch` in red, with the command that
fixes it.

## What's in it

### `next-prompt`

Writes a self-contained continuation prompt for the next task and **launches it as a
background agent**, so the work carries on in a fresh session instead of dying with this one.

The prompt is built around what a new session *cannot* recover on its own. It can read git,
`CLAUDE.md`, and the codebase; it cannot read the decisions you made, the gotchas you hit, or
the state that never got written down. So the template spends its words there, and the
`Gotchas:` line is mandatory.

Handles a phased plan too: it generates every phase's prompt at once, then launches only the
next actionable one - because Phase 2 usually cannot start until Phase 1 lands, and starting
both just creates conflicting work. Say "launch them all" and it will, telling each session
to take an isolated worktree.

Use it when you are low on context, wrapping up, or want to queue work you will not be around for.

### `night-sprint`

Delivers a whole feature overnight as a **chain** of autonomous sessions. Ticket 01 lands and
hands off to ticket 02, and so on, with exactly one session touching code at a time - all in
one worktree, on one branch, landing as **one PR**. No frozen contracts, no disjoint-file
rules, no merge conflicts, no integration step.

**Blitz mode** (`speed: blitz`, `parallel: <n>`) runs it on the tickets' dependency graph instead:
every ticket whose blockers have landed starts at once, up to `n` (default 3), each in its own
worktree on its own branch. A finished ticket lands itself with `land.sh` - merge the sprint
branch in under a lock, fix the combined tree, fast-forward - so it is still one branch and one
PR. It buys wall-clock with tokens and quota, so it is never the default.

**Multi-repo.** When a feature spans several repos, each ticket names one repo (a `**Repo:**`
line, or a `[repo]` tag in its title) and the sprint ends with **one branch and one PR per
repo**. Every repo gets its own worktree, final review, fix pass and async CI ticket; blocking edges
cross repos freely; and every PR links its siblings, gives the merge order, and lists its own
"Manual steps after merge". Single-repo sprints are unchanged.

You are the conductor and you write no product code. You set the sprint up, launch the first
ticket, arm the runner, and then handle only what a script cannot decide.

**It asks you nothing once invoked.** Permission mode (`auto`), the test session (`walk`, in a
`cloud-box` dev env unless a `night-sprint dev env:` line in your AGENTS.md names another) and the
ticket breakdown come from the invocation or a default; every call it would have asked about is
logged under `Decided without asking` in `LOG.md` and named in the kickoff summary.

The parts that make it survive an unattended night:

- **The watcher is a runner, not a narrator.** It advances the chain, revives dead sessions and
  waits out spending limits by itself, logging every action to `state/EVENTS.log`, and escalates
  only what needs a judgement: a real blocker, two agents on one tag, an auth failure, a budget
  gap, the first PR, the end of the sprint. It used to report everything it saw - one night, 28
  routine heartbeats and 21 successful handoffs, each of which the conductor read, logged and
  answered with the same scripted call it could not have answered any other way. That is a model
  doing a script's job with a model's context. Silence now means the sprint is running; a
  heartbeat follows any full hour with nothing to say.
- **One transition owner.** `advance.sh` is the only thing that decides what runs next. A session
  writes `state/<TAG>.next` **before** its status file, and both the session and the runner may
  call `advance.sh` - they get the same answer because it comes from the same code. Two things
  deciding off two different files is what once launched a review fixer before its finder had
  finished deciding whether there was anything to fix.
- **Failures are classified before they are retried.** `classify-error.sh` reads the transcript
  and names the class: a dropped connection, the rolling session limit **with the reset time it
  names**, the org spend cap, or an auth failure. Each gets a different response, because a retry
  can only fix the first. Two reviews once stopped on spend-limit errors and recovery treated
  them as ordinary stalls: the resume ladder burned out against a wall it could not climb, 3h32m
  went missing - about a third of that night - and the log recorded it as a permission stall.
  Faster polling cannot resolve a spending cap; naming the failure can. While the sprint is out
  of capacity nothing new launches, because every fresh session against a cap that is already
  refusing requests spends one more refused request.
- **Nothing interrupts a working session, and the sprint no longer pretends otherwise.** There
  is no way to push an instruction into a running background session. Two scripts used to fake
  one by stopping the session and resuming it with a new prompt - but `claude stop` matches only
  the short 8-character id, so handed the full session id it stopped nothing, and the resume
  **forked** the conversation: two agents in one worktree, overwriting each other, with the
  watcher following only one. Both scripts are deleted. The failure was removed rather than
  guarded.
- **So every session manages its own window.** It measures itself with `context-used.sh --self`
  at named checkpoints, narrows its scope at 20% USED, and at 25% writes its own continuation
  prompt and launches its own successor - one ticket becoming `T03 -> T03c2 -> T03c3`, still
  strictly one session at a time. The handoff line is early on purpose: a session with 75% of
  its window left writes a successor prompt worth reading. A floor holds the handoff back until
  the session has actually changed a file, so an early relay never buys a pure re-read; a 28%
  ceiling expires that floor. Every session the sprint launches runs on its configured model and
  compaction line, `opus[1m]` and 30% by default, so all three lines fire before compaction can
  throw away what a handoff should carry. The session you invoke the skill in keeps its own
  settings and measures its own window.
- **A permission mode that cannot stall.** `acceptEdits` still prompts on shell commands, and
  a background session cannot answer a prompt - it just sits there. `bypassPermissions` needs
  a one-time interactive disclaimer nobody is awake to accept. So the default is `auto`: risky
  actions get denied and the session keeps going.
- **One tag, one session**, held at all three ways in: `launch.sh` claims a tag with an atomic
  `mkdir` so a double launch is harmless, nothing can fork a running session, and `revive.sh`
  refuses any session whose transcript is still growing.
- **One deep reviewer, not a squad.** Every review runs `deep-review` (ships here): one Opus
  reviewer at high effort reads the whole scope against the tickets' verbatim text, and the
  finder checks each issue against the code before it queues a fix. On the team's own commits it
  found every High the six-lane squad found plus two more, with 93% of its findings real against
  the squad's 46%. The runner counts the reviewer's transcript as the finder's activity, so a
  long review is never revived as a stall.
- **Your reviewers, from one line.** Put a line such as `night-sprint reviewers: fable 5.2, astra
  medium` in your `~/AGENTS.md` (or a repo's `AGENTS.md`, or the invocation as `reviewers:`) and
  every review runs those reviewers side by side instead: each one an agent (a Claude model
  through `Agent`, or a Codex model through the codex-bridge MCP) plus a skill, `deep-review`
  unless the line names another. "also" / "add" keeps the default Opus reviewer. The finder
  merges their reports and triages the union. No line: one Opus `deep-review`, as before.
- **Reviews are async, and the night's findings are fixed once.** A checkpoint review reads a
  frozen snapshot of the branch in its own worktree while the next ticket keeps building, writes
  a local findings manifest, posts **one** consolidated PR comment, and fixes nothing. Nothing
  waits for it. `REVIEW-FINAL` re-checks every checkpoint finding against the finished code,
  carries the ones still true forward, and `FIX-FINAL` fixes all of them in one pass. FIND and
  FIX stay separate sessions, because one window that does both dies mid-triage. (This replaced
  a fixer per review and `handback.sh` - seven fixer sessions once cost 103M tokens, a quarter
  of a sprint.)
- **Resume before restart.** Most night-time deaths are the API dropping the call, not the
  session's fault - and the conversation survives on disk. So the reviver resumes that
  conversation with a "carry on, do not start over" prompt before it ever rebuilds a ticket
  from scratch. Resume mints a new session id and drops the display name, so it also repoints
  the watcher; doing this by hand leaves a live session nobody is watching. When the ladder
  (resume, restart, abandon) runs out, the ticket is abandoned and the sprint moves on - one
  that delivers 7 of 9 tickets and says so beats one that loops on ticket 3 all night.
- **Verification decides completion, not the session's own word for it.** `DONE` means a session
  finished its work; it has never meant the branch is acceptable. A sprint once reported all 21
  stages complete over a red PR, and every stage was telling the truth about itself - the local
  check and CI simply did not check the same things, and a formatter failure was twice read as a
  warning-only lint rule. So `accept.sh` compares the **pushed** head with what it checks and then
  reads the required checks GitHub actually ran, writing `state/ACCEPTANCE.verdict`; the tester
  writes `state/GOLDEN.verdict` separately.
- **The PR ends ready for review, and an async CI ticket gets it green.** `FIX-FINAL` takes the PR
  out of draft after its fixes are pushed and hands straight on to `TEST`. Beside it, the `CI`
  ticket starts in its own tree: an **async** tag (`state/CI.async`) that waits for the required
  checks, fixes and pushes what is red (three passes at most) and writes
  `state/ACCEPTANCE.verdict`. Nothing waits for it: when only async tags are left the runner says
  `CHAIN-DONE` and the morning report is written then. The runner still revives the CI ticket if
  it dies and closes its session when it ends.
- **The night ends with a retro that acts.** Last, an async `RETRO` ticket (on unless
  `retro: none`) runs `/amit-mizrachi:retro` over every session of the night - `retro-digest.sh`
  condenses each transcript for it - and applies the High and Medium environment fixes it finds
  (AGENTS.md pointers, lint rules, CI jobs, the plugin's own templates) as extra commits on the
  sprint PR while it is open; else on an open retro PR in that repo; else in a new draft PR. Changes to your global files are only proposed, in `state/RETRO.md`.
- **Finished sessions are removed.** Once a tag is terminal and the chain has moved past it, the
  runner stops its session and takes it off the agent list with `claude rm`. The shared worktree
  and the transcript are kept, so `claude --resume <sessionId>` still reopens it. A conductor
  that relays records itself with `retire.sh --self`, and the runner (or its successor) removes it
  once its turn ends. A night-marathon also removes the session you launched it from and every
  phase that handed on. At the end ONE session, with the morning report, is left on the list.
- **The full suite never runs locally.** Every session runs the static checks (format / lint,
  typecheck or compile); `FIX-FINAL` and `FIX-TEST` may add a few targeted test files for their
  own fixes. The suite runs on the PR in CI, and the async `CI` ticket fixes whatever is red, whichever
  ticket caused it.
- **Prompts are rendered, not retyped.** `bootstrap.sh` assembles the workspace and fails loudly
  on a missing script or fact; `render.sh` fills each prompt from one `facts.env` and **refuses a
  template with an unfilled slot**, because an unfilled verify command is a session that wakes at
  3am not knowing how to check its own work. One kickoff once generated 22 prompts and 29,266
  words, mostly the same repo path and thresholds retyped. The model now authors only the
  judgement: each ticket's scope, gotchas and acceptance criteria.
- **A morning report with a full session ledger** - every session, including revived attempts,
  relays and budget waits, and what each one actually contributed.

Ships the plan skeleton, six prompt templates, eleven scripts, an offline test suite, and
`references/rationale.md` - the incident behind every rule above, kept out of the runtime path so
it costs nothing until somebody is deciding whether a rule can go.

It also has a **research mode** (`mode: research`), which `product-research` drives: the same
runner, but each ticket is a research question, the worktree is a local repo with no remote,
`VERIFY` is a citation check, the one review re-opens the sources, and the sprint ends in a
published artifact instead of a PR. See `references/research-mode.md`.

### `product-research`

Researches a product question with **one approval** and no supervision. In your session it
asks what to research, what decision it informs, who reads it, which sources to use (it offers
the connectors you actually have, plus the web) and how deep to go. Then it writes a one-page
brief and asks you to approve it. **That is the last question.**

After the approval, a background conductor takes over:

1. `to-spec` turns the brief into a research spec, and `to-tickets` cuts it into 3-8 research
   questions - both told that the caller owns the approval gate, so neither asks anything.
2. A `night-sprint` in research mode answers the questions one session at a time. Each writes a
   findings file in which **every claim ends in a source citation** (a URL, or a connector
   reference such as a Slack permalink) or is marked as inference, and `research-check.sh`
   refuses anything else.
3. A final review re-opens the sources to check they say what the findings claim, and a fixer
   corrects what they do not.
4. `SYNTH` writes one page - the answer and what it means for the decision, findings by theme
   with confidence, where the evidence disagrees, the gaps, every source - and publishes it as
   a private artifact. You get the link in a push notification and in `REPORT.md`.

Three rules hold everywhere in the run:

- **Connectors are read only.** No session sends, posts, drafts, edits, comments or reacts. A
  question only a person could answer becomes a gap in the report.
- **Nothing is invented.** A source that would not open is a gap, not a citation.
- **The workspace is `~/claude-research/<slug>/`, never under `~/.claude`.** Claude Code
  guards writes there, and a background session stops on that prompt with nobody awake to
  answer it.

Needs Claude Code with the `claude` command (it starts background sessions with `claude --bg`)
and an account where `auto` permission mode is available. A plain claude.ai chat cannot run it.

### `night-marathon`

Takes a feature from an idea to one PR, and **asks you nothing** once invoked. The mode
(`autonomous`), the build test (`none`), the extra connectors (every one that may hold earlier
talk about the feature, read only) and the depth (`standard`) come from the invocation
(`mode:`, `test:`, `sources:`, `depth:`) or those defaults. It writes a brief with a `Decided
without asking` list, shows it, and starts. Then:

1. **Research.** A `night-sprint` in research mode answers what the plan needs to know. The
   repo is a source, read from a detached snapshot of `origin/<base>` and cited as
   `repo:<path>:<line> @<sha>`. When the feature has UI, one question is always the UI kit:
   the token files, the component packages, and the screens the new UI must look like.
2. **Plan.** The research sprint's last stage drafts the plan, then - when `codex-bridge` is
   connected - asks Codex (`gpt-6-astra`, medium effort, read only) to review the whole plan: a
   pick and its reasoning for every decision, what is wrong in the scope, UI and build outline,
   the **blind spots** the plan never considered (decisions nobody knew had to be made, such as
   existing data, other consumers, permissions, rollout), and the biggest risk. The stage settles
   the final plan with that second opinion, confirming what Codex cites in the code before it
   changes anything, files each confirmed blind spot as a decision, a decided-for-you line, a
   build step or a risk, and records each agree, change and keep in `PLAN.md` and on the page.
   If `codex` is missing or not logged in, there is no second opinion, the brief says so, and
   the run goes on. An account without `gpt-6-astra` falls back to its default Codex model. Then it publishes a **short,
   UI-first** artifact instead of a findings page: mockups drawn from the repo's real tokens and components, in their real page
   shell, in every state that exists, each captioned with its components and import paths. Only
   the decisions that change what users see, are expensive to reverse, or split the evidence
   reach the page - at most five, each with a recommendation and a **Pick this** radio. The rest
   are decided and listed in one collapsed line each. A sticky bar copies your picks as text.
3. **Build.** A code `night-sprint` runs `to-spec` and `to-tickets` on the chosen plan (local
   files only - nothing is posted to a tracker at night), with every UI ticket pointing at its
   mockup, and delivers one PR.

Two modes decide what happens between 2 and 3:

- **`autonomous`** (default) - the conductor takes every recommended option and starts the build.
  You get the plan link, then the PR.
- **`review`** (only when you invoke with `mode: review`) - the conductor stops and sends you the plan link. Pick on the page, press **Copy
  decisions**, `claude attach` to the conductor and paste. Picking is the approval; the build
  then runs without asking.

**One runner watches the whole run.** Each conductor - research, then each build - is a phase
in a phase chain (`night-sprint`'s `phase-chain.sh`), and one runner, detached from every
session, watches them all. When a conductor writes `DONE`, the runner launches the next phase.
When a conductor dies on an API error, the runner resumes it the way a ticket is revived, in its
own repo. A conductor that ended its turn on purpose, for example to wait for your picks, is left
alone. Every launch, death and revive is logged in `<workspace>/phases/state/EVENTS.log`, and the
reports name the time each one cost.

`night-sprint` gained what this needs: a kickoff with `approval: delegated`, where a calling
skill may already have written the tickets, and `repo:` source locators in the
research citation check.

### `codex-bridge` (MCP server)

A local stdio MCP server that drives the OpenAI Codex CLI, so you can ask Codex questions from
Claude Code: `codex_advise` takes no arguments and gets advice on the current conversation,
`codex_ask` blocks for an answer, `codex_start` runs longer work in the background,
`codex_check` / `codex_reply` / `codex_list` / `codex_cancel` poll, continue, list and stop
runs, and `codex_status` checks that `codex` is installed and logged in. Every run is a normal Codex session, so `codex resume <session_id>` takes it over in a
terminal. It registers itself from the plugin's `.mcp.json` as
`plugin:amit-mizrachi:codex-bridge`.

Needs `python3` 3.9+ (no packages) and the `codex` CLI, logged in once (`npm install -g
@openai/codex`, then `codex login`). It finds `codex` in the usual install folders even when
Claude Code's `PATH` misses them. Nothing else to set up: no key, no config. If you registered
the bridge by hand before, remove that copy so the tools do not show up twice:
`claude mcp remove codex-bridge --scope user`. Details in
[`amit-mizrachi/mcp/codex-bridge/README.md`](amit-mizrachi/mcp/codex-bridge/README.md).

### `to-spec` and `to-tickets`

Bundled from Matt Pocock's [`mattpocock/skills`](https://github.com/mattpocock/skills) (MIT),
so `night-sprint` can cut its own tickets on a machine that has nothing else installed.

- **`to-spec`** turns what the conversation already settled into a spec - problem, solution, a
  long list of user stories, implementation and testing decisions, out of scope - without
  interviewing you again.
- **`to-tickets`** cuts a spec, plan or conversation into **tracer-bullet** tickets: thin
  vertical slices that each land green on their own, each naming the tickets that block it, in
  dependency order. Wide mechanical refactors get expand - migrate - contract instead.

Two changes from upstream:

- **Agents can invoke them**, not only a human typing the slash command. Upstream sets
  `disable-model-invocation: true`; here it is gone, so a conductor session or any agent can
  call them. When no human can answer (a headless or background session, or a caller that owns
  the approval gate), they decide for themselves instead of waiting on a question: `to-spec`
  lists its choices as assumptions, and `to-tickets` publishes and marks the breakdown **not yet
  approved by a human**. With a human in the session they still ask.
- **No setup step is required.** Upstream expects `/setup-matt-pocock-skills` to have written
  the repo's tracker config to `docs/agents/issue-tracker.md`. That is still honoured when it
  exists; when it does not, both fall back to local markdown under `.scratch/<feature-slug>/`,
  which is exactly where `night-sprint` looks for tickets.

### `deep-review`

One reviewer, reading deeply, instead of a squad of narrow ones. In Claude Code it is exactly one
`Agent` call (`general-purpose`, Opus, high effort) with a filled reviewer prompt; in Codex the
session does the review itself. The prompt combines three public guides - the superpowers
code-reviewer format, a 0-100 confidence score on every issue, and Google's eng-practices
checklist - and reports every issue at confidence 50 or more, because a reproduced crash once
scored 55. It is read-only, takes the intent verbatim from the ticket or PR (never a summary),
and writes no review attestation.

Replayed on six squad-reviewed commits, it found 3 Highs to the squad's 1 and 17 High + Medium
to 10, with 93% of its findings real against 46%. `night-sprint` runs it for every review; it is
also the review to use by hand. Sources and the benchmark: `skills/deep-review/references/`.

### `wait-what`, `retro` and `writing-for-agents`

Copied from Matt Pocock's [`mattpocock/skills`](https://github.com/mattpocock/skills) (MIT).

- **`/wait-what`**: when the last message did not land, it makes the agent re-pitch it with a
  little context, in ASD-STE100 Simplified Technical English and the repo's `GLOSSARY.md` terms.
- **`/retro`**: a retrospective on a coding session (the current one by default). It proposes
  changes to the agent's *environment* (navigation pointers, automated checks, coding standards,
  steering-file no-ops, tool economy, information access), ordered by severity.
- **`writing-for-agents`**: the style guide `retro` loads; also useful when writing skills or
  `AGENTS.md` / `CLAUDE.md`.

`wait-what` is a slash command only (`disable-model-invocation: true`, as upstream). `retro` is
not: agents can invoke it too, so a night-sprint conductor sees it in its skill list and its
`RETRO` ticket runs it.

### `wait-whattttttt`

**`/wait-whattttttt`** is the long version of `/wait-what`, written here (not copied). `wait-what`
re-pitches the last answer; this one re-pitches the **whole conversation**, for when you come back
after a day or two and forgot what you were working on. It does not dig: no tools, no file reads,
only what is already in the conversation. It answers with the bottom line, the problem being
solved, what was done, the decisions, and the open action items (who, next step, what it waits on).
Same style rules as `wait-what` (ASD-STE100, `GLOSSARY.md` terms). Slash command only.

### `fable-astra-review`

`/fable-astra-review [PR | branch]` runs `deep-review` with **two reviewers side by side**: one
Fable subagent (`model: fable`, the latest Fable) and Astra 6.2 (Codex `gpt-6.2-astra` at `xhigh`
effort through `codex-bridge`), instead of one Opus. Neither sees the other's report. It waits for
both, then addresses them in the main session: it merges the two reports, verifies each finding,
fixes the confirmed ones, runs targeted checks and re-reviews the fix diff once with both
reviewers. If one reviewer is unavailable it goes on with the other and says so. Uncommitted work
stays uncommitted; a branch or PR gets a commit and a push. Slash command only, because it spawns
a subagent.

### `review-and-fix`

`/review-and-fix` loops **simplify -> deep-review -> fix** over the current change. Each round
simplifies the changed code, runs lint and typecheck, reviews a fresh snapshot with `deep-review` on
Astra 6.2 (Codex `gpt-6.2-astra` through `codex-bridge`; Opus when Codex is unavailable or you name
another reviewer), verifies every finding and fixes the confirmed ones, nits included. Only
Critical and Important findings earn another round; when a review finds only Minor ones, it fixes
them and stops. The main session only conducts: each round's simplify, check and fix run in fresh
subagents, and a ledger in the git dir keeps the run alive across context compaction. Capped at
five rounds unless you say more. It never commits or pushes unless asked, and lists every
permissions or visibility edit for human review. Use it only by name.

### `plan-and-review`

`/plan-and-review` writes a design plan and an implementation plan for a change before anything is
built. Each plan is grounded in the code it touches, swept against the repo's own patterns and
common industry practice, then hardened by up to three Codex review rounds (`gpt-6.2-astra` through
`codex-bridge`, read-only), with every finding verified against the code before it changes the plan.
It ends with one readable HTML page (the why, decisions, what the reviews changed, what is still open
and what needs a human) and `codex resume` lines so you can take a review over. Plans stay outside the
repo; a night sprint or a human builds from them.

### `address-review`

`/address-review [PR]` answers **every** open review comment on a PR: inline threads, review
bodies and conversation comments, from humans and from bots that ask for something. It verifies
each comment against the code, applies the fixes that are needed, pushes, and only then replies on
each one: `Fixed in <sha>` / `Applied in <sha>` / `Already fixed` / `Skipped: <reason>` /
`Needs a human`, with the reasoning. It never resolves threads or force-pushes. `night-sprint`
uses it for external threads.

### `mywayfinder`

The chart layer on top of `wayfinder`. It takes an effort's blocking graph and publishes it as
one interactive page: dependency tiers with drawn connectors, filters that cut the way a human
actually picks work ("what can I take right now", "what can I leave running while I sleep"),
and a detail panel per ticket.

Its real subject is **staleness**. The chart is hand-maintained and never reads the tracker, so
it will drift - and a stale view that cannot admit it is worse than no view, because it gets
read as current. So the page carries a dated log and a masthead stamp naming the last ticket
folded in, and prints its own staleness test. Everything derivable is derived at runtime from
the ticket array, because counts typed into markup go stale on their own schedule.

> **Requires [`wayfinder`](https://github.com/mattpocock), which this plugin does not ship.**
> `wayfinder` owns the map, the tickets, the fog and the frontier; this skill only draws them.
> It looks for `wayfinder` in your available skills, then `~/.claude/skills/`, then
> `~/.agents/skills/`, and stops with an explanation if it finds none rather than improvising
> a substitute.

### `night-watch` (a command, not a skill)

A live progress board for every `night-sprint` and `night-marathon` on your Mac. Open any
terminal and run:

```
night-watch
```

For each run in flight it shows a progress bar and `N/M` stages, the stage running now (how
long, which session of that ticket, how much of its context window it used, when its
transcript last moved, and the `claude attach <id>` to look in), the stages still to do, a rough
ETA, the PR, and whether the runner is alive. A marathon gets one line per stage: Research,
Plan, your picks (review mode), then each Build with its own bar.

Runs that need you go to the top in red, with the command that fixes them: a plan waiting for
your picks, a logged-out pause, a runner that died while work is still open. Quota waits
show when they resume. Runs that finished in the last 12 hours stay at the bottom; older
finished runs and abandoned ones (no runner, nothing moved for 12 hours) are hidden.

| Command | Does |
|---|---|
| `night-watch` | live board, redraws every 5s. `q` quits, `a` toggles old runs, `r` redraws now |
| `night-watch --once` | print it one time (also what you get when the output is piped) |
| `night-watch <text>` | only the runs whose slug contains `<text>` |
| `night-watch --all` | include finished and abandoned runs of any age |

It only reads workspace files (`~/.claude/night-sprint/*` and `~/claude-research/*`, or
`NIGHT_WATCH_ROOTS`), so it never changes a run. Needs `python3` 3.9+, no packages.

**How it gets on your PATH.** Inside Claude Code the plugin's `bin/` is already on `PATH`. For
your own terminals, a `SessionStart` hook links `bin/night-watch` into the first of
`~/.local/bin`, `~/bin`, `/opt/homebrew/bin`, `/usr/local/bin` that is on your `PATH` and
writable (else `~/.local/bin`), and re-links it after each plugin update. It never replaces a
file of the same name that it did not put there. So after installing or updating the plugin,
start one Claude Code session, then `night-watch` works everywhere.

### The `caffeinate` hook

`SessionStart` and `UserPromptSubmit` re-arm `caffeinate -i -s -t 28800`, giving a **sliding
8-hour window**: your Mac stays awake until 8 hours pass with no Claude activity, then sleeps
normally. The display still turns off and disks behave normally. Silent no-op off macOS.

Change the window via `TIMEOUT_SECONDS` in `amit-mizrachi/hooks/caffeinate.sh`, or the scope
via its flags:

| Want | Flags |
|------|-------|
| Idle sleep only, lightest touch | `-i -t 28800` |
| Also keep the screen on | `-d -i -s -t 28800` |
| Also keep disks awake | `-i -m -s -t 28800` |

## Optional companions

Nothing below is required. Where a skill is missing, the caller degrades and says so - except
`wayfinder`, which `mywayfinder` genuinely cannot work without.

| Skill | Used by | For |
|---|---|---|
| `wayfinder` | `mywayfinder` | the map itself (**required**) |
| `to-spec`, `to-tickets` | `night-sprint` | cutting a feature into tickets when none exist yet - ships here |
| `deep-review` | `night-sprint` | the FIND half of each review pair - ships here |
| `address-review` | `night-sprint` | replies on external bot and human PR threads - ships here |
| `deep-review` | `fable-astra-review` | the review the Fable and Astra reviewers run - ships here |
| `deep-review`, `agent-skills:simplify` | `review-and-fix` | the review and the simplify pass of each round - `deep-review` ships here |
| `codex-bridge` MCP server | `review-and-fix` | the Astra 6.2 reviewer of each round (Opus without it) - ships here |
| a dev-environment skill | `night-sprint` | the optional test session that boots the stack |
| `artifact-design` | `mywayfinder` | built into Claude Code |
| `next-prompt` | `night-sprint` | the conductor relay - ships here |
| `night-sprint`, `to-spec`, `to-tickets` | `product-research` | the whole run after the approval - all ship here |
| `artifact-design`, `dataviz` | `product-research` | the final page - built into Claude Code |
| `night-sprint`, `to-spec`, `to-tickets`, `next-prompt` | `night-marathon` | both sprints and the hand-offs - all ship here |
| `artifact-design`, `artifact-diagramming` | `night-marathon` | the plan page and its mockups - built into Claude Code |
| `codex-bridge` MCP server | `night-marathon` | the optional second opinion on the plan - ships here |
| `writing-for-agents` | `retro` | the writing style guide - ships here |

`night-sprint` also references review and dev-environment skills generically. Substitute
whatever your repo uses; the sprint reads the names out of its own prompt files, which you fill
in at kickoff.

## Local development

Clone it and point Claude at the working copy instead of the published marketplace:

```
git clone https://github.com/amit-mizrachi/claude-amit-mizrachi.git
```

```
/plugin marketplace add ./claude-amit-mizrachi
/plugin install amit-mizrachi@amit-mizrachi
```

Validate before committing:

```
claude plugin validate .
claude plugin validate ./amit-mizrachi
```

When a change adds, removes or renames an invocation option or a default, update
[How to use night-sprint and night-marathon](#how-to-use-night-sprint-and-night-marathon) in the
same PR. That section is the team's guide, so it must match the skills.

That validator earns its keep. It is what caught `night-sprint` shipping an unquoted
colon-space inside `argument-hint` - one bad line that took down the entire YAML block, so the
skill loaded with no `name` and no `description` and only ever fired when invoked by hand.

## License

MIT - see [LICENSE](LICENSE). `to-spec` and `to-tickets` are adapted from, and `wait-what`,
`retro` and `writing-for-agents` copied from,
[`mattpocock/skills`](https://github.com/mattpocock/skills), also MIT - see
[`amit-mizrachi/THIRD_PARTY_NOTICES.md`](amit-mizrachi/THIRD_PARTY_NOTICES.md).
