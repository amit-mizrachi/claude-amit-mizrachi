# Dev envs - where the TEST session runs the app

A **dev env** is the place the sprint's code runs so the tester can walk it: a cloud box, a stack on
this laptop, a preview deploy, anything that serves the branch. The sprint picks ONE per night. The
tester never hard-codes one: it reads `<WS>/dev-env.md`, the doc of the chosen env, and follows it.

## Built-in envs

| Name | Doc | Fits |
|---|---|---|
| `cloud-box` | `cloud-box.md` | Shapes repos (shapes-platform, shapes-machina). **The default for every sprint**, eval tests included (cases only in an open PR too). Nothing boots on this laptop, and the box stays up for the morning. Its preflight falls back to `local-stack` when no sprint repo is one a box runs. |
| `local-stack` | `local-stack.md` | Any repo whose stack boots on this laptop. Picked by an instruction-file line, or as the `cloud-box` fallback. |
| `none` | - | No app to walk. The TEST session still runs its other checks and still publishes its report Artifact, without a recording. |

## How the sprint picks one (kickoff step 1, first match wins)

1. the invocation: `env: <name | path to a doc>`;
2. the user's own instruction files: `~/AGENTS.md`, `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`;
3. the repo's `AGENTS.md`, then `CLAUDE.md`, at the root of `REPO_PATH` (multi-repo: each repo in
   `REPOS` order; the first one with a line sets the env for the whole sprint);
4. the default: `cloud-box`. Its preflight falls back to `local-stack` when no sprint repo's origin
   is `dreamteamapp/shapes-platform` or `dreamteamapp/shapes-machina`.

The line in an instruction file reads, for example:

    night-sprint dev env: local-stack
    night-sprint dev env: ~/dev-envs/my-preview.md

Find it with `grep -n -i -E 'night[- ]?sprint' <file>` and read around each hit; only a line about
the night-sprint dev env counts. A name is a built-in; a path is a custom env doc (below).

**Preflight the pick, then fall back down the chain.** Each doc's `Preflight` section says how to
check it in under a minute. A failed preflight falls back to `local-stack`, then to `none`, and is
logged under `## Decided without asking` in LOG.md, with the human step that fixes it in the morning
report's "What needs a human". Write the result into `facts.env` as `DEV_ENV=<name or absolute
path>` and into PLAN.md's `Dev env` row: the env, why it was picked, the branch(es) it serves, and
what it does NOT cover (a repo the env cannot run is "not covered", never a PASS).

## The contract - what every env doc has

A custom env doc is a Markdown file with these sections, in this order. The tester follows them
literally, so each one names commands and tools, not ideas.

| Section | What it says |
|---|---|
| `## Covers` | which repos and branches the env runs, and what it cannot run |
| `## Preflight` | one check the conductor runs at kickoff (a tool is connected, a command exists) and the fallback when it fails |
| `## Start it, or reuse it` | how to find one already up for this branch and reuse it, else start one; where its id or name is written (`<WS>/state/ENV.id`) |
| `## The app` | the base URL, how to sign in (roles, where the password comes from, never a secret value), and any headers `walk-capture.sh` needs |
| `## After a push` | how to bring it up to date in place (pull, reinstall and package build when the pull needs them, a check that every server rebuilt), never a full rebuild |
| `## Walk it` | the tools to explore the app and find selectors, and how to run `walk-capture.sh` against it |
| `## Leave it up` | how it stays up for the user after the sprint, and the `## Env left up` block to write to `<WS>/state/ENV.md` |
| `## When it will not come up` | what to record, and when to fall back |

Two rules hold for every env:

- **Leave it up.** No session stops, sleeps or tears down the env. The user uses it in the morning
  and stops it themselves.
- **The block in `<WS>/state/ENV.md` is sent as it stands.** The conductor pastes it into the
  morning report and the Slack DM. It needs no thinking to use: the link, the sign-in, the id, how to
  stop it. Never a secret value.
