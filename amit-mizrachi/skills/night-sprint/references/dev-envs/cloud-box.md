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
- An **apps-studio** box (`features: ["apps-studio"]`) starts only with `runner: "branch"`,
  `if_exists: "new"`, apps-studio as its only feature and no `machina_branch`; anything else is refused
  (`invalid_runner`, `invalid_features`). It runs the studio in same-box mode: the studio answers only
  on the box's own `localhost`, so `walk-capture.sh` cannot record it. Drive the walk with
  `agent-browser` inside the box (`cloud_box_exec`), screenshot with `cloud_box_browser`, and write
  "no video: same-box studio" in the report (2026-12-19, studio-super-admin-default TEST: two refused
  starts, then a walk with no recording).
- Any other repo is not covered. Say so in the report, never as a PASS.
- Every branch must be pushed. The sprint's draft PR exists from `T01`, so it is.

## Preflight

1. A sprint repo is one a box runs: `git -C <repo> remote get-url origin` names
   `dreamteamapp/shapes-platform` or `dreamteamapp/shapes-machina` for at least one repo in the
   sprint. None does -> fall back to `local-stack` and log "cloud-box is the default, but the box
   runs no repo of this sprint". This is not a human step.
2. `claude mcp list 2>/dev/null | grep '^cloud-boxes:'` must say `Connected`. Missing or
`Needs authentication` -> fall back to `local-stack`, and put this in "What needs a human": sign in to
the cloud-boxes MCP (`claude mcp add --scope user --transport http cloud-boxes
https://api-dev.shapes.services/mcp` if it is missing, then `/mcp` > cloud-boxes > Authenticate).

## Start it, or reuse it

The tools are the `cloud-boxes` MCP (`cloud_box_*`). They act as the user, so the box is theirs and shows
on their Boxes page in Machina Studio.

1. Look for the box first: `<WS>/state/ENV.id` (an earlier TEST or a relay), then `cloud_box_list` for
   a box on this branch. Use it if its state is `ready` or `asleep` (`cloud_box_start` with
   `if_exists: "use"` wakes it).
   A box on another branch is another sprint's, even when PLAN.md's `Stacks already up` row names it:
   a fast-forward there changes the code under that sprint's walk. Start your own (step 2).
2. Else `cloud_box_start` with `branch: <the platform sprint branch, or main>`, `machina_branch: <the
   machina sprint branch>` when the sprint has one, `if_exists: "use"`, `name: "night-sprint <slug>"`
   and `sleep_after_hours: 6` (the maximum). Nobody can answer the "you already have a box" question
   tonight, so `if_exists: "use"` is the answer. Write the id at once: `echo <id> > <WS>/state/ENV.id`.
3. Poll `cloud_box_status` every 60 seconds until `ready`: about 4 to 6 minutes, up to 25 on a fresh
   image snapshot. `failed`: read `cloud_box_logs`, record the error, and go to "When it will not
   come up".

## The app

- URL: `https://<id>-dev.shapes.services`. Cloudflare Access guards it; `walk-capture.sh` loads the box
  browser's service token itself (AWS SM `shapes-machina/internal/box-browser-access`, read with
  `BOX_AWS_PROFILE`, else `shapes-admin-session`; `shapes-readonly` cannot read secret values; held in
  the process only). Exit 3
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
- **Its window is narrow** (under 900px) and it has no viewport step, so width-gated web UI does not
  draw there (io-client closes the guided walk and the Take me there card below 900px). Before you
  mark a missing desktop control FAIL, widen the page and look again:
  `["eval", "Object.defineProperty(window,'innerWidth',{configurable:true,get:()=>1440}); window.dispatchEvent(new Event('resize'))"]`.
- **Record** with `bash <WS>/walk-capture.sh https://<id>-dev.shapes.services ...` (the RECORDING section
  of your prompt).
- **Every box call is cut at 60 seconds, the round trip included** (`cloud_box_exec`, and a
  `cloud_box_browser` step too): `timeout 55` in the command was still cut. Keep a foreground wait
  to 30 seconds, and an `eval` that waits in the page to 10: a loaded box adds the rest.
- **Build generated pages one at a time.** Four side by side ran a box out of memory and the
  kernel killed io-server.
- **A box command that may run over 30 seconds goes in the background:** `cloud_box_exec` with
  `background: true` returns a job id at once, and `cloud_box_job` reads its state and log. A long
  call in the foreground (a seed, a walk script, `timeout 540 ...`, a `sleep` loop that polls a log)
  ends in "The operation timed out" while the command keeps running, and the next call cannot
  tell. Between `cloud_box_job` reads, do other work or wait with a Monitor until-loop; keep every
  `sleep` out of the box command.
- **App-draft tools answer 502 `catalog_unavailable`:** look for `EADDRINUSE` in
  `/workspace/shapes-platform/scripts/dev/.local-infra/cloud-preview.log`. With the `integrations`
  feature on, Integrations Studio's CSS helper (a node process with `pool_entry` in its command) can
  take a random local port that one of the Workers needs, and then the whole `wr` service, every
  Worker, keeps dying. What worked: write `26320-36400,47500-48000` to
  `/proc/sys/net/ipv4/ip_local_reserved_ports`, stop that helper, and start the `wr` supervisor
  again with its original command.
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
  `cloud_box_logs` lines.
- Fall back to `local-stack` (`<WS>/dev-envs/local-stack.md`) only when PLAN.md names a boot command.
  Else write `UNKNOWN cloud box: <why>` to GOLDEN.verdict and test what you can without the app.
