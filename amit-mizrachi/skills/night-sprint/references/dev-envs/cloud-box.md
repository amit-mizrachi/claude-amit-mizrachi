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
- **Machina now lives in shapes-platform `machina/`, and a box does not serve it.** shapes-machina is
  archived, yet every box boots Machina from `/workspace/shapes-machina` at that archived main
  (`machina/apps/cloud-dev-env/src/image-constants.ts` `MACHINA_REPO`), `machina_estate: production`
  included. So a platform branch's `machina/production` change (a toolkit, a skill, an agent spec) is
  NOT on the box. Before the first step that needs it, overlay each changed file and re-prepare, as
  one background `cloud_box_exec`, then check the new text is in the rendered `kv.json`:
  copy `/workspace/shapes-platform/machina/<path>` over `/workspace/shapes-machina/<path>`; find the
  Machina supervisor (`box-supervise.sh`) pid `S`; `kill -STOP $S`; stop its children's process
  groups; from `/workspace/shapes-platform/scripts/dev` run `env $(tr '\0' '\n' < /proc/$S/environ |
  grep -E '^(MACHINA_|CLOUD_)') AWS_MOCK_URL=http://127.0.0.1:5000 MACHINA_SHAPES_DB=dreamteam_io_db
  MACHINA_SHAPES_DB_HOST=127.0.0.1 MACHINA_SHAPES_DB_PORT=5432 bash host-scripts/machina-worker.sh
  prepare shapes-platform <port in /proc/$S/cmdline>`; `kill -CONT $S`. Write the overlay into the report. Without it the
  walk tests the old text (agent-new-select-option TEST: found it only after booting, spent its window
  on the overlay and relayed before step 1).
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
   Log the result in LOG.md `Decided without asking` as `<profile> expires <time>` or `<profile>
   expiry unknown, refresh asked in the kickoff message`, never as `valid`: an answering
   `get-caller-identity` says nothing about the morning. On 2026-12-15 the log said `valid` with no
   `expiration` saved, the profile expired 1.5 hours in, and the eval ticket waited 5 hours.

## Start it, or reuse it

The tools are the `cloud-boxes` MCP (`cloud_box_*`). They act as the user, so the box is theirs and shows
on their Boxes page in Machina Studio.

1. Look for the box first: `<WS>/state/ENV.id` (an earlier TEST or a relay), then `cloud_box_list` for
   a box on this branch. Use it if its state is `ready` or `asleep` (`cloud_box_start` with
   `if_exists: "use"` wakes it). A reused box serves what it last built, not the sprint heads: bring
   it up to date with "After a push" before the first step.
2. Else `cloud_box_start` with `branch: <the platform sprint branch, or main>`, `machina_branch: <the
   machina sprint branch>` when the sprint has one, `if_exists: "use"`, `name: "night-sprint <slug>"`
   and `sleep_after_hours: 6` (the maximum). Add `features: ["slack"]` when a PLAN.md golden-path
   step sends, previews or receives on Slack: without it the box holds no Slack app, the account has
   no Slack connection, and every Slack step ends NOT RUN (notifications-genui-test: steps 5, 9 and
   10). PLAN.md's safety rule still decides who a Slack send may reach. Nobody can answer the "you
   already have a box" question tonight, so `if_exists: "use"` is the answer. Write the id at once: `echo <id> > <WS>/state/ENV.id`.
   A box exports no telemetry: `cloud_box_start` has no `WITH_TELEMETRY` switch. Prove a golden
   step that checks spans or `agent.*` records from the box's own service log (`cloud_box_exec`, a
   `grep` over the preview log). A record that only the OTel exporter sends stays `NOT RUN
   (partial)`: name the record and the Coralogix query for a check after deploy in that row
   (machina-webhook-channel: step 11, `agent.webhook.delivery`).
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
   `pnpm install --frozen-lockfile --offline`. When it fails with `ERR_PNPM_NO_OFFLINE_TARBALL`
   (the box store predates a new package), run `pnpm install --frozen-lockfile` online, then touch
   one source file of each Worker that the install changed, so it rebuilds against the new
   `node_modules` (the pull-time rebuild ran before the install; 2026-12-18 T01c2).
3. In shapes-platform, build every workspace package under `packages/` the pull changed, with its
   dependants: `pnpm --filter "<package name>..." run build`.
4. Read the tail of `/workspace/shapes-platform/scripts/dev/.local-infra/cloud-preview.log` after
   the rebuild: a `No matching export`, `Build failed` or `ERROR` line after the pull means that
   server still serves the old code. Fix the install or build first; never walk on it.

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
  An app panel (Surveys at `/apps/<n>`) can stay blank even after that; walk it with
  `walk-capture.sh` (a 1440px window) instead of a third retry.
- **The box signs you in as `super-admin@shapes.co` by itself.** A `["login", ...]` step in
  `walk-capture` then fails (the app leaves `/login` on its own). To act as another role, use the
  `Role:` control in the top bar; say in TEST-REPORT.md which role each step ran as.
- **Promo popups come back on every load** ("Meet Vibe Views", "Shapes wherever your people are",
  "Verify your time zone", "Say hi to the new Shapes AI"), and their X can close the app panel too.
  Start a walk with `["open","/home"],["wait","6000"]`, then `["hide","<popup phrase>"]` before a shot
  and `jsclick` for a control the overlay covers.
- **Your own Playwright script** (only when `walk-capture` cannot do it, such as a stubbed third-party
  script): clear both traps once per role before the first step. For the sign-in, add an init script that
  runs `sessionStorage.setItem("__boxRoleSwitcherAutoLogin","1")`; the login form then stays. For the
  popups, open `/home` and `/people`, and until 5 seconds pass with none, click the visible `Got it`
  text, or the close X, which is sometimes a bare `svg` in `.ReactModalPortal` and not a `<button>`.
  Then save `context.storageState()` and start each step from that file.
- **Record** with `bash <WS>/walk-capture.sh https://<id>-dev.shapes.services ...` (the RECORDING section
  of your prompt).
- **A box command that may run over a minute goes in the background:** `cloud_box_exec` with
  `background: true` returns a job id at once, and `cloud_box_job` reads its state and log. A long
  call in the foreground (a seed, a walk script, `timeout 540 ...`, a `sleep` loop that polls a log)
  ends in "The operation timed out" while the command keeps running, and the next call cannot
  tell. Between `cloud_box_job` reads, do other work or wait with a Monitor until-loop; keep every
  `sleep` out of the box command.
- `cloud_box_exec` runs a shell command in the box (targeted tests, `psql` on the box's own database, a
  seed). `cloud_box_logs` is the app's preview log.
- **Read source for a seed or a walk on the box**, not in the local worktree: `cloud_box_exec` with
  `sed -n` or `grep` under `/workspace/<repo>` (the box runs the same branch heads). A local read of a
  file inside a tree with its own `AGENTS.md` loads that whole agent file into your window once: one
  `sed` of an io-server file cost a box ticket about 44k tokens (io-server and io-client agent files).

### Evals on a box

Facts from one night of eval runs on boxes (2026-12-16, five sessions on one eval ticket):

- **Seed:** when `cloud_box_start` with `features: ["evals"]` fails at once with
  `seed_door_unconfigured` (the seed door answers 503), take a seed from eval-ops
  `get_seed_archive_handle` and start again with `evals_seed_url`, its sha256 and version.
- **A full bench can kill the box.** Two of three full `shapes_agent` runs (300+ cases) OOM-killed
  the box's io-server; it does not restart, and every later case ends `target_unreachable:http_502`.
  Run the bench in slices of about 60 cases (runs of 62, 38 and 28 ended clean), and read `dmesg`
  for an OOM kill before you read no-verdict cases as a regression.
- **Laptop eval-ops needs role tokens in the sprint's own checkout.** A case still in an open PR
  runs on laptop eval-ops, and its `POST /run` with `box_id` answers `box_role_mint_unconfigured`
  until the internal sprint worktree holds
  `packages/evals/tenant-auth/src/shapes_evals/tenant_auth/role_tokens.json` (git-ignored, one per
  checkout) or eval-ops starts with `EVALS_ROLE_TOKENS_JSON` / `EVALS_ROLE_TOKENS_SECRET`. When the
  plan has an eval step, put one of them in place at kickoff, while the user can approve it: at
  night the auto-mode classifier refused the copy from another checkout, and the golden eval step
  ended BLOCKED (2026-12-17).
- **Targeted turns first.** Run a hand-driven turn before the bench on that box: the baseline turn
  that waited for the bench found io-server dead and never ran.
- **What a box cannot measure:** per-model tokens and cost (`cost_harvest: no_spans`), Gen UI form
  and card cases and about 40% of the bench (`not_runnable`, tools missing on a box), and any
  provider other than the DUT agent's own. An acceptance criterion that needs one of these is unmet
  by design: write it as unmet in the ticket and the PR body when the ticket starts, and spend no
  run on it.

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
