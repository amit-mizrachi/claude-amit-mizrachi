# Dev env: cloud-box - a Shapes cloud dev box

A Shapes cloud dev box is the whole Shapes app (io-client, io-server, its own Postgres and seed data)
running in Cloudflare, checked out at one pushed **shapes-platform** branch, and optionally one pushed
**shapes-machina** branch. Nothing boots on this laptop, nothing competes with the sprint's builds, and
the box stays up after the sprint so the user can open it in the morning. Source: shapes-machina
`apps/cloud-dev-env` (README) and `docs/runbooks/cloud-dev-env-preview.md`.

## Covers

- The **shapes-platform** branch you name (`branch`). A sprint with no platform branch uses `main`.
- A **shapes-machina** branch through `machina_branch`. Without it the box talks to the shared
  **internal** Machina, so a machina change is "not covered by the box" until it is deployed there.
  If the box fails on start with `machina_fetch_failed ... 403`, the box service cannot read
  shapes-machina yet: start it again without `machina_branch`, and write the machina side as "not
  covered" with that error.
- **The machina coverage rule.** A machina PASS needs all three, read from `cloud_box_status`:
  1. `machina_state: ready`.
  2. `machina_commit` is 40 hex and equals the machina branch head (`git ls-remote origin
     refs/heads/<branch>`), or the commit you pushed last before the start.
  3. One side-chat turn that calls a tool and gets the tool's result back. A plain text answer is not
     proof: the model can answer without machina's tools. Drive it through the io-server API on the
     box's preview port with a seeded login, one login per user (the GraphQL `login` is rate-limited).
  Write `Machina: <branch> @ <machina_commit>` in TEST-REPORT.md and in the block below. When one of
  the three is missing, the machina part is FAIL or UNKNOWN, with the missing one named.
- **The in-box machina is not the internal estate:** no skill bodies (its local R2 is empty), no
  machina-control (a spec, skill or toolkit write answers 500), models only through the box's
  OpenRouter route (no Workers AI, no browser tools; model lists, speech and transcription fail). Say
  so in the report; a FAIL there is a box limit, not the sprint's bug.
- **Evals.** A box has no eval DUT yet. `<WS>/EVAL` `none` (the default): no eval. `approved`: write
  `EVAL: NO DUT` in TEST-REPORT.md and run no eval. Never start an eval run against a box.
- Any other repo is not covered. Say so in the report, never as a PASS.
- Every branch must be pushed. The sprint's draft PR exists from `T01`, so it is.

## Preflight

`claude mcp list 2>/dev/null | grep '^cloud-boxes:'` must say `Connected`. Missing or
`Needs authentication` -> fall back to `local-stack`, and put this in "What needs a human": sign in to
the cloud-boxes MCP (`claude mcp add --scope user --transport http cloud-boxes
https://api-dev.shapes.services/mcp` if it is missing, then `/mcp` > cloud-boxes > Authenticate).

## Start it, or reuse it

The tools are the `cloud-boxes` MCP (`cloud_box_*`). They act as the user, so the box is theirs and shows
on their Boxes page in Machina Studio.

1. Look for the box first: `<WS>/state/ENV.id` (an earlier TEST or a relay), then `cloud_box_list` for
   a box on this branch. Use it if its state is `ready` or `asleep` (`cloud_box_start` with
   `if_exists: "use"` wakes it).
2. Else `cloud_box_start` with `branch: <the platform sprint branch, or main>`, `machina_branch: <MACHINA BRANCH
   from your prompt>` only when it is not `none`, `if_exists: "use"`, `name: "night-sprint <slug>"`
   and `sleep_after_hours: 6` (the maximum). Nobody can answer the "you already have a box" question
   tonight, so `if_exists: "use"` is the answer. Write the id at once: `echo <id> > <WS>/state/ENV.id`.
3. Poll `cloud_box_status` every 60 seconds until `ready`: about 4 to 6 minutes, up to 25 on a fresh
   image snapshot. `failed`: read `cloud_box_logs`, record the error, and go to "When it will not
   come up".

## The app

- URL: `https://<id>-dev.shapes.services`. Cloudflare Access guards it; `walk-capture.sh` loads the box
  browser's service token itself (AWS SM `shapes-machina/internal/box-browser-access`, read with
  `BOX_AWS_PROFILE`, else `AWS_PROFILE`, else `shapes-readonly`; held in the process only). Exit 3
  means it could not read the token: record a manual step, and walk the box with `cloud_box_browser`
  screenshots instead, published the same way (no video).
- Sign in: the seeded logins `super-admin|admin|manager|employee@shapes.co`. The password is the
  committed preview value `PREVIEW_LOGIN_PASSWORD` in shapes-platform
  `.github/workflows/preview-deploy.yml`; `walk-capture.sh` reads it (set `PLATFORM_TREE` to the
  platform worktree to skip the GitHub read).

## After a push

After FIX-TEST pushes, update the box in place: `cloud_box_exec` `git pull --ff-only origin <branch>`.
Vite hot-reloads the client; restart one server only when PLAN.md says it does not reload.

## Walk it

- **Explore** with `cloud_box_browser`: `["login", "admin"]`, `["open", "/path"]`, `["snapshot", "-i"]` for
  element refs, `["click", "@e3"]`, `["screenshot"]`. Use it to find the selectors the recording needs
  and to check a step by eye. Its images reach you only; they are not files.
- **Record** with `bash <WS>/walk-capture.sh https://<id>-dev.shapes.services ...` (the RECORDING section
  of your prompt).
- `cloud_box_exec` runs a shell command in the box (targeted tests, `psql` on the box's own database, a
  seed). `cloud_box_logs` is the app's preview log.

## Leave it up

Never call `cloud_box_stop`. At the end, set the longest idle timer: `cloud_box_rename` with `id` and
`sleep_after_hours: 6`. A box asleep after that keeps its data, and opening its link wakes it in about a
minute.

Then write this block, filled in, to `<WS>/state/ENV.md` and as the `## Env left up` section of
TEST-REPORT.md:

```
## Env left up - cloud box
Open:      https://<id>-dev.shapes.services
           (Cloudflare Access asks for your @shapes.co Google account first)
Sign in:   super-admin@shapes.co | admin@shapes.co | manager@shapes.co | employee@shapes.co
Password:  <the PREVIEW_LOGIN_PASSWORD value from shapes-platform .github/workflows/preview-deploy.yml>
Box:       <id> - "<name>" - branch <branch> [+ machina <machina_branch>] - <state>
Machina:   <machina_branch> @ <machina_commit>   (or "shared internal" without machina_branch)
Recording: <the Artifact link from state/TEST.artifact>
Sleeps:    after 6 idle hours, data kept; opening the link wakes it
Stop it:   ask Claude "cloud_box_stop <id>", or the Boxes page in Machina Studio
```

The password is a committed test value the preview deploy already posts to Slack, so it goes in the
block as plain text. The Access token never does.

## When it will not come up

- The `cloud_box_*` tools are not in your tool list, or they answer 401: the MCP is not signed in.
  Record a manual step (`STEP: sign in to the cloud-boxes MCP: run /mcp in Claude Code, pick
  cloud-boxes, Authenticate`), then fall back.
- The box ends `failed`, or is not `ready` after 25 minutes: record the state and the last
  `cloud_box_logs` lines, and on a machina box `machina_error`. `boot_machina_unhealthy`: the in-box
  machina did not answer `/health`.
- Fall back to `local-stack` (`<WS>/dev-envs/local-stack.md`) only when PLAN.md names a boot command.
  Else write `UNKNOWN cloud box: <why>` to GOLDEN.verdict and test what you can without the app.
