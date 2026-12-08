# Dev env: local-stack - the repo's stack on this laptop

The repo's own dev stack, booted on this machine from the sprint worktree, and kept up past the sprint
by `keep-stack.sh`.

## Covers

Whatever the repo's boot command runs, from the sprint worktree(s). A multi-repo sprint covers each
repo PLAN.md names a boot command for; any other repo is "not covered".

## Preflight

The conductor finds the repo's dev-environment skill and its boot command and writes both into PLAN.md
(`How to boot the stack`). It also looks for a stack that is already up: `keep-stack.sh list` in this
workspace AND in any earlier sprint's workspace on the same branch, plus a stack the user left running
(its health URL answers), and writes it into PLAN.md's `Stacks already up` row - name, health URL, the
tree it serves, log, stop command, and the services that do NOT hot-reload. No boot command found and
no stack up -> fall back to `none` and log it.

## Start it, or reuse it

Reuse first. If `bash <WS>/keep-stack.sh <WS> list` or PLAN.md's `Stacks already up` row shows one that
answers its health URL, use it (see "After a push"). Else boot it the way PLAN.md says, and ALWAYS
through `bash <WS>/keep-stack.sh <WS> start <name> <dir> -- <boot command>`, never from your own shell: a
stack your shell starts dies when your session is closed or the memory reaper finds it. Write the name:
`echo <name> > <WS>/state/ENV.id`.

Wait for it to serve before testing: a stack still coming up looks identical to a broken one, so retry
for a few minutes before concluding it is down.

## The app

The URL and sign-in come from the dev-environment skill or PLAN.md. A login the walk needs goes to
`walk-capture.sh` as `WALK_LOGIN_PASSWORD` in the process environment, never in a file.

## After a push

1. Bring its code up to date IN PLACE. Pull the tree it serves (`git -C <that tree> pull --ff-only origin
   <branch>`) only when that tree is clean and on the sprint branch; hot reload (Vite, nodemon, wrangler
   dev and the like) applies the rest within seconds.
2. Restart ONE service only when its code changed and it does not hot-reload (PLAN.md names which), with
   the stack's own per-service target.
3. Re-apply an overlay (a seed, an agent spec) only when the change touched it.

A full reboot is the last resort: only when the health URL still fails after steps 1-3 and three minutes
of retries. Never stop a healthy stack to "start clean", and never because a ticket says "restart". On
2026-11-19 a verify ticket killed a healthy stack and rebuilt it twice for io-client changes Vite would
have hot-reloaded: about 20 minutes of boots, and the machine's load went to 80-110.

## Walk it

Read the page and the source to find selectors; prefer `text=` and role selectors. Record with
`bash <WS>/walk-capture.sh <local URL> ...` (the RECORDING section of your prompt). An API or CLI change
is exercised with curl or the real entrypoint, and its output goes into the report Artifact.

## Leave it up

Never stop, kill or tear down a kept stack, and never run the stack's own down target. Write this
block to `<WS>/state/ENV.md` and as the `## Env left up` section of TEST-REPORT.md, one entry per
stack from `keep-stack.sh <WS> list`:

```
## Env left up - local stack
Open:      <URL(s)>
Sign in:   <logins, and where the password lives - never the value unless it is a committed test value>
Stack:     <name> - tree <path> - log <path>
Recording: <the Artifact link from state/TEST.artifact>
Stop it:   bash <WS>/keep-stack.sh <WS> stop <name>
```

## When it will not come up

Say so plainly with the error, check whether it also fails on the base branch (pre-existing drift is
not this sprint's), write `UNKNOWN stack: <why>` to GOLDEN.verdict, and test whatever can be tested
without it. Do not spend the night retrying.

`Error: EMFILE: too many open files, watch` is the machine's file-watch budget, shared with every
other dev stack already up; `ulimit -n` does not raise it and a reboot of this stack dies the same
way. After the first EMFILE death, run `keep-stack.sh <WS> list` and record the other stacks in WHY,
and stop booting it: switch to `cloud-box.md` when its `Preflight` passes, else test without a stack.
