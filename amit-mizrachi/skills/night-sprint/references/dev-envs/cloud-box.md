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
- A `machina_branch` box starts with an EMPTY local Machina CONFIG KV for anything the boot does not
  seed. Gen UI is the case that bit: no `mcp-apps/policy` key, so every form is refused and the walk
  reads like a code bug (2026-12-13, TEST-1 blocked golden steps 1-6). Before the first Gen UI step,
  seed it as shapes-machina `docs/shapes-knowledge/agents-context/framework-genui.md` (section
  "Testing Gen UI on a local stack or a cloud box") says, and write the seed into the report.
- A box boots shapes-platform **main's runner** (`scripts/dev` boot and feature scripts) over the branch.
  When the platform sprint branch changes those scripts (a new box feature, a boot step), start the box
  with `runner: "branch"`, or the box ignores the change and the step proves nothing.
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
3. The AWS profile that reads the night's secrets (`BOX_AWS_PROFILE`, else `shapes-admin-session`)
   must last until morning: `AWS_PROFILE=<profile> aws sts get-caller-identity` answers, and
   `aws configure get expiration --profile <profile>` is at least 10 hours away. Expired, under 10
   hours, or no `expiration` saved -> keep `cloud-box`, and put one line at the top of the kickoff
   message, while the user may still be there: "Refresh <profile> now: it expires <time | at an
   unknown time>; walk-capture, the local-stack fallback and local evals need it." One night it
   expired 54 minutes after kickoff, and the walk video, the fallback and two eval runs were lost.

## Start it, or reuse it

The tools are the `cloud-boxes` MCP (`cloud_box_*`). They act as the user, so the box is theirs and shows
on their Boxes page in Machina Studio.

1. Look for the box first: `<WS>/state/ENV.id` (an earlier TEST or a relay), then `cloud_box_list` for
   a box on this branch. Use it if its state is `ready` or `asleep` (`cloud_box_start` with
   `if_exists: "use"` wakes it). A reused box serves what it last built, not the sprint heads: bring
   it up to date with "After a push" before the first step.
   A box on another branch is another sprint's, even when PLAN.md's `Stacks already up` row names it:
   a fast-forward there changes the code under that sprint's walk. Start your own (step 2).
2. Else `cloud_box_start` with `branch: <the platform sprint branch, or main>`, `machina_branch: <the
   machina sprint branch>` when the sprint has one, `if_exists: "use"`, `name: "night-sprint <slug>"`
   and `sleep_after_hours: 6` (the maximum). Add `features: ["slack"]` when a PLAN.md golden-path
   step sends, previews or receives on Slack: without it the box holds no Slack app, the account has
   no Slack connection, and every Slack step ends NOT RUN (notifications-genui-test: steps 5, 9 and
   10). PLAN.md's safety rule still decides who a Slack send may reach. Nobody can answer the "you
   already have a box" question tonight, so `if_exists: "use"` is the answer. Write the id at once: `echo <id> > <WS>/state/ENV.id`.
3. Poll `cloud_box_status` every 60 seconds until `ready`: about 4 to 6 minutes, up to 25 on a fresh
   image snapshot. `failed`: read `cloud_box_logs`, record the error, and go to "When it will not
   come up".

### Gen UI on a `machina_branch` box

A box started with `machina_branch` has no `mcp-apps/policy` key in its local Machina CONFIG KV, so
every Gen UI form is refused (box log `agent.genui.refused` -> `agent.genui.review_unavailable`; the
chat says the review "isn't available right now"). When the golden path draws a Gen UI form, seed
the key from the branch before the first step, in the box:

    cd /workspace/shapes-machina && C=.wrangler/dev-api/dev-api/shapes-general-agent/wrangler.json && npx wrangler kv key put --local --persist-to .wrangler/dev-api -c $C --binding CONFIG "mcp-apps/policy" --path infra/seed/mcp-apps-policy.json && touch $C

The trap and its cause: shapes-machina `docs/shapes-knowledge/agents-context/framework-genui.md`.
Record the seed under "What the walk wrote to the box"; it is box setup, never a code finding.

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

After FIX-TEST pushes, or on a reused box, update the box in place. A pull alone is not enough: the
box's Workers rebuild on file change, and a rebuild that fails keeps serving the OLD code with no
error the walk can see (timesheet-chat-ux: a stale vendored `@shapesos/genui` tarball made every
Machina rebuild fail, so the agent dropped the sprint's toolkit and TEST filed a false critical).
In each repo the box runs (`/workspace/shapes-platform`, `/workspace/shapes-machina`), as one
background `cloud_box_exec`:

1. `git pull --ff-only origin <branch>`.
2. When the pull changed a lockfile, a `package.json` or a vendored tarball:
   `pnpm install --frozen-lockfile --offline`.
3. In shapes-platform, build every workspace package under `packages/` the pull changed, with its
   dependants: `pnpm --filter "<package name>..." run build`.
4. Read the tail of `/workspace/shapes-platform/scripts/dev/.local-infra/cloud-preview.log` after
   the rebuild: a `No matching export`, `Build failed` or `ERROR` line after the pull means that
   server still serves the old code. Fix the install or build first; never walk on it.
5. In shapes-platform, when the pull changed `apps/dreamteam-io-server`: compare the start time of
   the io-server process (it listens on 26320, whatever `PORT` its env file says) with the pull. An
   older process missed the pull: `touch apps/dreamteam-io-server/src/index.js`, and stop the old
   process when it hangs. Walk once the start time is later than the pull.
6. `app-draft-mcp` answers 502 or `catalog_unavailable`: its `wr` supervisor has used up its
   restarts. `kill -USR1 <supervisor pid>` starts it again.
7. Open the first page of the golden path with `cloud_box_browser` (`login`, `open`, `snapshot`) and see
   its content before you write or start a walk script. The server can answer 200 over a page that never
   draws: on a blank one, read `["errors"]` first. A `does not provide an export named ...` there is the
   client's dev server, not the feature: look at the import mapping in
   `apps/dreamteam-io-client/plugins/workspace-sources.mjs` (workflow-hidden-ui: the walk script ran for
   minutes against a blank page, and TEST relayed with 0 of 11 steps walked).

Vite hot-reloads the client; restart one server only when PLAN.md says it does not reload. A step
that behaves like the code before the sprint is checked against this list before it is filed as a
code finding.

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
- **Build generated pages, and run walk scripts, one at a time.** Four builds side by side ran a box
  out of memory and the kernel killed io-server; two Playwright walks at once made both time out.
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
- **`cloud_box_app_start` answers 403 `app-building-closed`:** app building is off for the seed
  account. Turn it on in the box, then call it again: `cd /workspace/shapes-platform && node
  scripts/dev/host-scripts/enable-account-features.mjs --account <seed account id, 7 on 2026-12-27>
  --features vibe_app_building`.
- `cloud_box_exec` runs a shell command in the box (targeted tests, `psql` on the box's own database, a
  seed). `cloud_box_logs` is the app's preview log.

### Evals on it

A box is the eval DUT for every eval test, cases that exist only in an open shapes-internal PR
included. eval-ops grades a box with `box_id`; the reference is shapes-internal
`knowledge/running/BOX_RUNS.md` (start inputs, refusal codes). The eval-ops you call decides which
cases exist:

- **Cases on shapes-internal main:** hosted eval-ops (the `eval-ops-mcp` tools). Nothing runs on
  this laptop.
- **Cases only on a branch (an open PR):** hosted eval-ops refuses them `unknown_cases` (it serves
  its built image), so run eval-ops from the sprint's shapes-internal worktree on this laptop and
  point it at the box. That eval-ops serves the worktree's cases and grades the box the same way:
  `cd <shapes-platform worktree>/scripts/dev && AWS_PROFILE=shapes-admin-session
  EVALS_OPS_REPO=<shapes-internal worktree> make evals` (in the background). It boots Docker
  dev-infra and eval-ops on `127.0.0.1:8765`, and no app: the app stack starts only on
  `provision_local_dut`, which a box run never calls. Start the run with `POST
  http://127.0.0.1:8765/run` and the `start_eval_run` fields (`{"box_id": "<id>", "cases":
  [...]}`). The profile reads the two box secrets eval-ops needs (`shapes-machina/internal/evals-box-access`,
  `shapes-evals/box-dev`, eu-west-1).

Each run gets its own evals box:

1. `get_seed_archive_handle()` on hosted eval-ops; keep `version_id`, `sha256` and `download_url`
   for the next call only (the link lives 600 s; never echo or save it).
2. `cloud_box_start` with `branch: <platform sprint branch, or main>`, `machina_branch: <machina
   sprint branch>` when the sprint has one, `features: ["evals"]`, `evals_seed_version`,
   `evals_seed_sha256`, `evals_seed_url`, and `sleep_after_hours` longer than the run. `evals`
   starts alone (`slack` and `integrations` are refused with it) and always makes a new box.
3. Wait for `ready` with `evals.state: ready` and `clock: armed`, then start the run with
   `box_id` and a `cases` list.
4. A box grades ONE run (`box_already_run`) and never pulls a push. A baseline is a second box on
   `main`; a new commit is a new box. Report the run id and its `lane` (`box:...`).

The walk box and the evals boxes are separate boxes. Leave every one up.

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
