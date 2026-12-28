#!/usr/bin/env bash
# night-sprint offline tests. No network, no `claude`, no live sprint.
#
#   bash tests/run.sh
#
# Every case here was a real night that went wrong. The two the audit of 2026-09-19 named
# are the reason the file exists:
#   - a spending cap classified as a generic api-error, so the reviver spent its whole
#     ladder against a wall and the log recorded a two-hour outage as a permission stall;
#   - `revive.sh` referencing an undefined variable on its "still working" path, which
#     under `set -u` turned the one guard against two agents in one worktree into a crash.
# Both are asserted below. A guard nobody can test offline is a guard that rots.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REF="$HERE/../references"
FIX="$HERE/fixtures"

pass=0
fail=0

ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
no() { fail=$((fail + 1)); printf '  FAIL %s\n       %s\n' "$1" "$2"; }

check() {
  local name="$1" want="$2" got="$3"
  [ "$got" = "$want" ] && ok "$name" || no "$name" "want '$want', got '$got'"
}

# bootstrap.sh and launch.sh mark the run's folders trusted in Claude Code's global config. Point
# that at a scratch file, so no test ever writes the real ~/.claude.json.
export CLAUDE_CONFIG_DIR="$(mktemp -d)"
# bootstrap.sh checks the night's AWS profile with a live STS call; the suite stays offline.
export NIGHT_SPRINT_SKIP_AWS_CHECK=1

echo "== every reference script parses =="
for f in "$REF"/*.sh; do
  if out="$(bash -n "$f" 2>&1)"; then ok "bash -n $(basename "$f")"
  else no "bash -n $(basename "$f")" "$out"; fi
done

echo
echo "== classify-error.sh names the class, not just 'an error' =="
c() { bash "$REF/classify-error.sh" "$FIX/$1"; }
check "org spend cap"                 "quota-spend"                 "$(c spend-limit.jsonl)"
check "logged out"                    "auth logged-out"             "$(c logged-out.jsonl)"
check "subscription disabled"         "auth subscription-disabled"  "$(c subscription-disabled.jsonl)"
check "dropped connection"            "transient connection-closed" "$(c connection-closed.jsonl)"
# The exact line that killed the shapes-platform build conductor on 2026-10-02.
check "lost connection"               "transient connection-lost"   "$(c connection-lost.jsonl)"
check "529 overloaded"                "transient overloaded"        "$(c overloaded.jsonl)"
check "laptop slept mid-call"         "transient host-sleep"        "$(c host-sleep.jsonl)"
check "no error at all"               "none"                        "$(c clean.jsonl)"
# The REVIEW-01 shape. Reporting the old error here would send the reviver after a session
# that is alive and working, which is precisely how two agents end up in one worktree.
check "hit the cap, then carried on"  "none"                        "$(c spend-limit-recovered.jsonl)"
# A subagent hitting the cap is not the parent dying of it.
check "sidechain error ignored"       "none"                        "$(c sidechain-only.jsonl)"

got="$(c session-limit.jsonl)"
case "$got" in
  "quota-session "*)
    epoch="${got#quota-session }"
    # 4:20pm Asia/Jerusalem, resolved against the error's own timestamp (10:00Z, so 13:00
    # local) - the next 16:20 local is the same afternoon, not tomorrow.
    local_hm="$(TZ=Asia/Jerusalem date -r "$epoch" +%H:%M 2>/dev/null \
             || TZ=Asia/Jerusalem date -d "@$epoch" +%H:%M 2>/dev/null)"
    check "session limit resolves its reset clock" "16:20" "$local_hm"
    ;;
  *) no "session limit resolves its reset clock" "want 'quota-session <epoch>', got '$got'" ;;
esac

check "5-hour limit is the session limit" "$got" "$(c hour-limit.jsonl)"

got="$(c session-limit-no-tz.jsonl)"
case "$got" in
  "quota-session "*) ok "session limit without a timezone still classifies" ;;
  *) no "session limit without a timezone still classifies" "got '$got'" ;;
esac

echo
echo "== no script reads a variable nothing defines (set -u) =="
# The regression: that branch printed ${ACTIVE_WITHIN_MIN}, a name defined nowhere. Under
# `set -u` it aborted instead of refusing, so the one check standing between the sprint and
# two agents in one worktree failed open. Assert every name on the path is defined.
for script in "$REF"/*.sh; do
  undef="$(python3 - "$script" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
# Anything that is assigned anywhere, or declared local, counts as defined. Deliberately
# generous: the bug this guards against is a name that appears ONLY inside ${...}, which no
# amount of generosity can hide.
defined = set(re.findall(r'(?<![$\w{])([A-Za-z_][A-Za-z0-9_]*)=', src))
defined |= {w for line in re.findall(r'\blocal\s+([^=\n]+)', src) for w in line.split()}
defined |= {w for line in re.findall(r'\bfor\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\b', src) for w in line.split()}
env = {"HOME", "TMPDIR", "PATH", "USER", "SHELL", "PWD", "RANDOM", "TZ", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CONFIG_DIR", "NIGHT_SPRINT_SKIP_AWS_CHECK", "BASH_SOURCE"}
used = set(re.findall(r'\$\{([A-Za-z_][A-Za-z0-9_]*)[:}\[]', src))
print(" ".join(sorted(used - defined - env)))
PY
)"
  name="$(basename "$script")"
  if [ -z "$undef" ]; then ok "no undefined \${...} names in $name"
  else no "no undefined \${...} names in $name" "undefined: $undef"; fi
done

echo
echo "== no 'local a=\$1 b=\$a' - the second assignment does not see the first =="
# This bit the revive cooldown in watch.sh: `local tag="$1" f="$STATE/.acted-$tag"` built a path
# with no tag in it, so the guard against reviving the same tag twice a minute never fired once.
# It is invisible at a glance and silent at runtime, which is exactly why it gets a test.
for script in "$REF"/*.sh; do
  hits="$(python3 - "$script" <<'PY'
import re, sys
# chr(36) rather than a literal dollar sign: bash 3.2 scans for quotes inside a heredoc that
# sits in a command substitution, and a dollar next to a double quote derails its parser.
D = chr(36)

def refers_to(value, name):
    # Match $name and ${name}, but not $namely - a shorter name must not flag a longer one.
    return re.search(re.escape(D) + r'\{?' + re.escape(name) + r'\}?(?![A-Za-z0-9_])', value)

bad = []
for n, line in enumerate(open(sys.argv[1]), 1):
    m = re.search(r'(?:^|[;{]|\bthen\b|\bdo\b)\s*local\s+([^\n;]*)', line)
    if not m:
        continue
    seen = []
    for part in m.group(1).split():
        name, eq, value = part.partition("=")
        if eq and any(refers_to(value, s) for s in seen):
            bad.append(str(n))
            break
        if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', name):
            seen.append(name)
print(" ".join(bad))
PY
)"
  name="$(basename "$script")"
  if [ -z "$hits" ]; then ok "no self-referencing single \`local\` in $name"
  else no "no self-referencing single \`local\` in $name" "lines: $hits"; fi
done

echo
echo "== advance.sh is the single transition owner =="
WS="$(mktemp -d)"
trap 'rm -rf "$WS"' EXIT
mkdir -p "$WS/state"
printf '%s\n' "$WS/wt" > "$WS/WORKTREE"
printf 'testslug\n' > "$WS/SLUG"
printf 'auto\n' > "$WS/PERMISSION_MODE"
cp "$REF/advance.sh" "$WS/"
# A fake launcher, so the test can observe exactly which tag advance.sh tried to start
# without a `claude` on the box. It keeps the one behaviour that matters: the atomic claim,
# so a second advance for the same tag is a no-op here exactly as it is in the real script.
cat > "$WS/launch.sh" <<'FAKE'
#!/usr/bin/env bash
mkdir "$1/state/claim-$2" 2>/dev/null || exit 0
printf '%s\n' "$2" >> "$1/state/.launched"
FAKE

run_advance() { bash "$WS/advance.sh" "$WS" "$1" >/dev/null 2>&1; echo "$?"; }
launched() { tr '\n' ' ' < "$WS/state/.launched" 2>/dev/null | sed 's/ $//'; }

: > "$WS/state/.launched"
printf 'T02\n' > "$WS/state/T01.next"
rc="$(run_advance T01)"
check "no status yet: launches nothing" "" "$(launched)"
check "no status yet: exits 3"          "3" "$rc"

printf 'DONE\n' > "$WS/state/T01.status"
run_advance T01 >/dev/null
check "DONE launches the wired successor" "T02" "$(launched)"

# Called again - by the watcher this time, after the session already called it. The claim
# inside launch.sh is what makes the second call harmless, so T02 must appear exactly once.
run_advance T01 >/dev/null
check "advancing twice starts the successor exactly once" "T02" "$(launched)"

: > "$WS/state/.launched"
printf 'T04\n' > "$WS/state/T03.next"
printf 'RELAYED: T03c2\n' > "$WS/state/T03.status"
run_advance T03 >/dev/null
# The bug that put two agents on one ticket: RELAYED read as DONE, so the sprint launched
# T04 on top of half of T03. The continuation tag wins over the wired successor, always.
check "RELAYED launches the continuation, never the next ticket" "T03c2" "$(launched)"

: > "$WS/state/.launched"
printf 'T06\n' > "$WS/state/T05.next"
printf 'BLOCKED: missing credential\n' > "$WS/state/T05.status"
rc="$(run_advance T05)"
check "BLOCKED launches nothing" "" "$(launched)"
check "BLOCKED exits 2 so the conductor decides" "2" "$rc"

: > "$WS/state/.launched"
printf 'SKIPPED: nothing to address\n' > "$WS/state/FIX-C1.status"
printf 'T07\n' > "$WS/state/FIX-C1.next"
run_advance FIX-C1 >/dev/null
check "a skipped stage still advances the chain" "T07" "$(launched)"

: > "$WS/state/.launched"
printf 'DONE\n' > "$WS/state/TEST.status"
: > "$WS/state/TEST.next"
rc="$(run_advance TEST)"
check "an empty successor ends the sprint quietly" "" "$(launched)"
check "end of chain exits 0"                       "0" "$rc"

: > "$WS/state/.launched"
printf 'DONE\n' > "$WS/state/T08.status"
printf 'T09\n' > "$WS/state/T08.next"
: > "$WS/state/PAUSED"
rc="$(run_advance T08)"
# Quota is the one state where launching more work is actively harmful: every new session
# burns a request against a cap that is already refusing them.
check "PAUSED blocks the launch" "" "$(launched)"
check "PAUSED exits 4"           "4" "$rc"
rm -f "$WS/state/PAUSED"

echo
echo "== render.sh fills every slot, or refuses =="
RWS="$(mktemp -d)"
cat > "$RWS/facts.env" <<'ENV'
# comments and blank lines are ignored
REPO=shapes-platform
VERIFY=pnpm nx affected -t typecheck test lint
WS=/tmp/ws
TAG=T01
TAG_SUFFIX=should-not-be-used
ENV
printf 'Repo <REPO>, check with `<VERIFY>`, tag <TAG>, ws <WS>.\n' > "$RWS/t.md"
out="$(bash "$REF/render.sh" "$RWS" "$RWS/t.md" "$RWS/out.txt" 2>&1)"; rc=$?
check "a fully filled template renders, exit 0" "0" "$rc"
check "every slot substituted" \
  'Repo shapes-platform, check with `pnpm nx affected -t typecheck test lint`, tag T01, ws /tmp/ws.' \
  "$(cat "$RWS/out.txt")"

# Longest-key-first matters: <TAG> must not eat the front of <TAG_SUFFIX>.
printf '<TAG_SUFFIX>\n' > "$RWS/t2.md"
bash "$REF/render.sh" "$RWS" "$RWS/t2.md" "$RWS/out2.txt" >/dev/null 2>&1
check "a longer key is not eaten by a shorter prefix" "should-not-be-used" "$(cat "$RWS/out2.txt")"

# The check at the end is the point. An unfilled <VERIFY> is a session that wakes at 3am not
# knowing how to check its own work, and it must not be allowed to reach that session.
printf 'Build <TICKET_TITLE> and verify with <NOT_A_FACT>.\n' > "$RWS/bad.md"
out="$(bash "$REF/render.sh" "$RWS" "$RWS/bad.md" "$RWS/bad.txt" 2>&1)"; rc=$?
check "an unfilled slot fails the render" "2" "$rc"
case "$out" in
  *NOT_A_FACT*TICKET_TITLE*|*TICKET_TITLE*NOT_A_FACT*) ok "it names every unfilled slot" ;;
  *) no "it names every unfilled slot" "got: $out" ;;
esac

# Lower-case angle brackets are prose addressed to the session, not slots.
printf 'Reply with <what is wrong> at <file>:<line>.\n' > "$RWS/prose.md"
bash "$REF/render.sh" "$RWS" "$RWS/prose.md" "$RWS/prose.txt" >/dev/null 2>&1
check "prose placeholders are left alone" "Reply with <what is wrong> at <file>:<line>." \
  "$(cat "$RWS/prose.txt")"

echo
echo "== every template's slots are fillable from the documented fact set =="
# A slot in a template that bootstrap.sh does not require and no per-tag vars file supplies is
# a slot that reaches a session unfilled. Assert the two sets line up.
python3 - "$REF" <<'PY'
import glob, os, re, sys
ref = sys.argv[1]
facts = set(re.findall(r'"([A-Z][A-Z0-9_]*)"', open(os.path.join(ref, "bootstrap.sh")).read()))
per_tag = {"TAG", "NN", "TICKET_TITLE", "GOTCHAS", "NEXT_TAG", "TOTAL", "CONVENTIONS",
           "SCOPE", "CHECKPOINT", "FIX_TAG", "FIND_TAG", "IMPL_TAG",
           "NEXT_AFTER_FIX", "FIND_FINAL_TAG", "PR", "CONT_TAG", "PREV_TAG", "SCRIPT_PATH",
           "FEATURE_TITLE"}
bad = {}
for f in sorted(glob.glob(os.path.join(ref, "*prompt*.md"))):
    slots = set(re.findall(r'<([A-Z][A-Z0-9_]*)>', open(f).read()))
    unknown = slots - facts - per_tag
    if unknown:
        bad[os.path.basename(f)] = sorted(unknown)
for k, v in bad.items():
    print("%s: %s" % (k, " ".join(v)))
PY
unknown="$(python3 - "$REF" <<'PY'
import glob, os, re, sys
ref = sys.argv[1]
facts = set(re.findall(r'"([A-Z][A-Z0-9_]*)"', open(os.path.join(ref, "bootstrap.sh")).read()))
per_tag = {"TAG", "NN", "TICKET_TITLE", "GOTCHAS", "NEXT_TAG", "TOTAL", "CONVENTIONS",
           "SCOPE", "CHECKPOINT", "FIX_TAG", "FIND_TAG", "IMPL_TAG",
           "NEXT_AFTER_FIX", "FIND_FINAL_TAG", "PR", "CONT_TAG", "PREV_TAG", "SCRIPT_PATH",
           "FEATURE_TITLE"}
out = set()
for f in glob.glob(os.path.join(ref, "*prompt*.md")):
    out |= set(re.findall(r'<([A-Z][A-Z0-9_]*)>', open(f).read())) - facts - per_tag
print(" ".join(sorted(out)))
PY
)"
if [ -z "$unknown" ]; then ok "no template slot is unknown to bootstrap.sh or the per-tag set"
else no "no template slot is unknown to bootstrap.sh or the per-tag set" "orphans: $unknown"; fi

echo
echo "== bootstrap.sh assembles a workspace or fails loudly =="
BWS="$(mktemp -d)"
out="$(bash "$REF/bootstrap.sh" "$BWS" "$REF" 2>&1)"; rc=$?
check "no facts.env: bootstrap refuses" "1" "$rc"

cat > "$BWS/facts.env" <<ENV
REPO=shapes-platform
REPO_PATH=/tmp/repo
REPO_SLUG=owner/repo
SLUG=testsprint
USER=Amit
WS=$BWS
WORKTREE=/tmp/wt
BRANCH=feat/x
BASE=origin/main
TOOLCHAIN=source ~/.nvm/nvm.sh && nvm use 22
VERIFY=pnpm nx affected -t typecheck test lint
FORMAT_CHECK=pnpm format:check
CONTEXT_WINDOW=1000000
WARN_AT_USED=20
RELAY_AT_USED=25
CEILING_USED=28
ENV
out="$(bash "$REF/bootstrap.sh" "$BWS" "$REF" 2>&1)"; rc=$?
check "with facts.env: bootstrap succeeds" "0" "$rc"
# agents.sh is sourced on the first line of four scripts. A workspace without it has a
# launcher, a reviver, a runner and a closer that all fail before doing anything.
for need in agents.sh repos.sh launch.sh advance.sh watch.sh runner.sh revive.sh classify-error.sh \
            context-used.sh schedule.sh land.sh accept.sh ci-prompt.md render.sh continuation-prompt.md \
            retro-prompt.md retro-digest.sh; do
  [ -f "$BWS/$need" ] && ok "copied $need" || no "copied $need" "absent from $BWS"
done
check "PERMISSION_MODE defaults to auto" "auto" "$(cat "$BWS/PERMISSION_MODE")"
check "CONTEXT_WINDOW derived from facts.env" "1000000" "$(cat "$BWS/CONTEXT_WINDOW")"
check "a 1M window pins the 1M model" "opus[1m]" "$(cat "$BWS/MODEL")"
check "AUTOCOMPACT_PCT defaults to 30" "30" "$(cat "$BWS/AUTOCOMPACT_PCT")"
check "VERIFY derived whole, spaces and all" "pnpm nx affected -t typecheck test lint" "$(cat "$BWS/VERIFY")"
check "FORMAT_CHECK derived" "pnpm format:check" "$(cat "$BWS/FORMAT_CHECK" 2>/dev/null)"

# The dev env is pluggable: a built-in name, a path to the user's own doc, or none. Whatever the
# pick, the tester reads ONE file, <WS>/dev-env.md, and an env nobody can resolve stops kickoff.
check "DEV_ENV defaults to none" "none" "$(cat "$BWS/DEV_ENV")"
grep -q 'Dev env: none' "$BWS/dev-env.md" && ok "no env: dev-env.md says none" || no "no env: dev-env.md says none" "got: $(head -1 "$BWS/dev-env.md" 2>/dev/null)"
for need in README.md cloud-box.md local-stack.md; do
  [ -f "$BWS/dev-envs/$need" ] && ok "copied dev-envs/$need" || no "copied dev-envs/$need" "absent"
done
[ -f "$BWS/walk-capture.sh" ] && [ -f "$BWS/walk-capture.mjs" ] && ok "copied walk-capture.sh + .mjs" || no "copied walk-capture.sh + .mjs" "absent"
DWS="$(mktemp -d)"
for pick in cloud-box local-stack; do
  { grep -v '^WS=' "$BWS/facts.env"; echo "WS=$DWS"; echo "DEV_ENV=$pick"; } > "$DWS/facts.env"
  bash "$REF/bootstrap.sh" "$DWS" "$REF" >/dev/null 2>&1
  cmp -s "$DWS/dev-env.md" "$REF/dev-envs/$pick.md" && ok "DEV_ENV=$pick becomes dev-env.md" || no "DEV_ENV=$pick becomes dev-env.md" "dev-env.md differs"
done
printf '# Dev env: my-preview\n## Covers\nthe preview\n' > "$DWS/my-env.md"
{ grep -v '^WS=' "$BWS/facts.env"; echo "WS=$DWS"; echo "DEV_ENV=$DWS/my-env.md"; } > "$DWS/facts.env"
bash "$REF/bootstrap.sh" "$DWS" "$REF" >/dev/null 2>&1
grep -q 'my-preview' "$DWS/dev-env.md" && ok "a custom env doc path becomes dev-env.md" || no "a custom env doc path becomes dev-env.md" "not copied"
{ grep -v '^WS=' "$BWS/facts.env"; echo "WS=$DWS"; echo "DEV_ENV=heroku"; } > "$DWS/facts.env"
out="$(bash "$REF/bootstrap.sh" "$DWS" "$REF" 2>&1)"; rc=$?
check "an unknown env name fails bootstrap" "1" "$rc"
{ grep -v '^WS=' "$BWS/facts.env"; echo "WS=$DWS"; echo "DEV_ENV=$DWS/missing.md"; } > "$DWS/facts.env"
out="$(bash "$REF/bootstrap.sh" "$DWS" "$REF" 2>&1)"; rc=$?
check "a missing env doc fails bootstrap" "1" "$rc"
rm -rf "$DWS"
# Every env doc follows the contract, in order, so the tester can follow any of them literally.
for doc in cloud-box local-stack; do
  got="$(awk '/^```/{f=!f; next} !f && /^## /' "$REF/dev-envs/$doc.md" | tr '\n' '|')"
  check "dev-envs/$doc.md has the contract's sections in order" \
    "## Covers|## Preflight|## Start it, or reuse it|## The app|## After a push|## Walk it|## Leave it up|## When it will not come up|" "$got"
done
grep -q 'sleep_after_hours: 12' "$REF/dev-envs/cloud-box.md" "$REF/test-prompt.md" "$REF/../SKILL.md" \
  && no "no box asks for more than the 6 idle hours cloud_box_start allows" "found sleep_after_hours: 12" \
  || ok "no box asks for more than the 6 idle hours cloud_box_start allows"
# The test session is on by default and always ends with an Artifact.
grep -q 'else \*\*`walk`\*\*' "$REF/../SKILL.md" && ok "the test session defaults to walk" || no "the test session defaults to walk" "SKILL.md default is not walk"
grep -q 'Every TEST session ends with ONE Artifact' "$REF/test-prompt.md" && ok "every TEST session publishes an Artifact" || no "every TEST session publishes an Artifact" "rule missing"
grep -q 'Run it after EVERY golden-path step' "$REF/test-prompt.md" && ok "TEST measures its context after every step" || no "TEST measures its context after every step" "rule missing"
grep -q 'Prove it with ONE control' "$REF/test-prompt.md" && ok "TEST proves a failure is the sprint's with a control" || no "TEST proves a failure is the sprint's with a control" "rule missing"
grep -q 'NOT RUN - needs <that STEP>' "$REF/test-prompt.md" && ok "a step behind a post-merge human step is NOT RUN" || no "a step behind a post-merge human step is NOT RUN" "rule missing"
grep -q "Read that workflow's \`on:\` triggers" "$REF/implementer-prompt.md" && ok "a deploy manual step names its workflow trigger" || no "a deploy manual step names its workflow trigger" "rule missing"
grep -q "Before step 1, \`git status --short\` lists nothing" "$REF/implementer-prompt.md" && ok "an implementer leaves a clean tree before DONE" || no "an implementer leaves a clean tree before DONE" "rule missing"
grep -q 'take the agent path at once' "$REF/test-prompt.md" && grep -q 'takes that path at once: the user is asleep' "$REF/../SKILL.md" && ok "a person's press is the agent path, never a DM" || no "a person's press is the agent path, never a DM" "rule missing"
# The dev env defaults to a cloud box for every sprint; only its preflight falls back.
grep -q 'the default: \*\*`cloud-box`\*\*, for every sprint' "$REF/../SKILL.md" && ok "the dev env defaults to cloud-box" || no "the dev env defaults to cloud-box" "SKILL.md default is not cloud-box"
grep -q '^4. the default: `cloud-box`.' "$REF/dev-envs/README.md" && ok "dev-envs/README.md defaults to cloud-box" || no "dev-envs/README.md defaults to cloud-box" "README default is not cloud-box"
grep -q 'runs no repo of this sprint' "$REF/dev-envs/cloud-box.md" && ok "cloud-box preflight falls back for a repo no box runs" || no "cloud-box preflight falls back for a repo no box runs" "check missing"
# The test Artifact sits next to the plan artifact.
grep -q 'state/PLAN.artifact' "$REF/test-prompt.md" && grep -q 'state/PLAN.artifact' "$REF/../SKILL.md" && grep -q 'build/state/PLAN.artifact' "$REF/../../night-marathon/references/build-prompt.md" \
  && ok "the plan artifact link reaches the tester" || no "the plan artifact link reaches the tester" "PLAN.artifact missing in a prompt"

# The full suite never runs locally. Every prompt says so, and none tells a session to run it.
for f in implementer-prompt.md continuation-prompt.md review-fix-prompt.md review-find-prompt.md; do
  grep -q 'THE FULL SUITE NEVER RUNS LOCALLY IN THIS SPRINT' "$REF/$f" \
    && ok "$f carries the no-local-suite rule" || no "$f carries the no-local-suite rule" "rule missing"
done
if grep -q '^ *<VERIFY> *$' "$REF/review-fix-prompt.md"; then
  no "FIX-FINAL does not run the full suite" "review-fix-prompt.md still has a <VERIFY> command line"
else
  ok "FIX-FINAL does not run the full suite"
fi
# The repo's own "run the tests before you commit" must not win over the sprint's rule.
for f in implementer-prompt.md continuation-prompt.md review-fix-prompt.md; do
  grep -q 'skip that entirely' "$REF/$f" \
    && ok "$f overrides a repo rule to test before commit" || no "$f overrides a repo rule to test before commit" "override missing"
done
if grep -q 'verify green' "$REF/revive.sh"; then
  no "revive does not tell a resumed session to run the suite" "revive.sh still says verify green"
else
  ok "revive does not tell a resumed session to run the suite"
fi
[ -x "$BWS/launch.sh" ] && ok "scripts are executable" || no "scripts are executable" "launch.sh not +x"

# A missing required fact must stop kickoff, not surface at 3am.
sed '/^FORMAT_CHECK=/d' "$BWS/facts.env" > "$BWS/facts.env.tmp" && mv "$BWS/facts.env.tmp" "$BWS/facts.env"
out="$(bash "$REF/bootstrap.sh" "$BWS" "$REF" 2>&1)"; rc=$?
check "a missing required fact fails bootstrap" "1" "$rc"
case "$out" in
  *FORMAT_CHECK*) ok "it names the missing fact" ;;
  *) no "it names the missing fact" "got: $out" ;;
esac


echo
echo "== the review of 2026-09-19: eight findings, each asserted =="

# --- F1 + F2: the kickoff render contract has to be satisfiable.
grep -q 'prompt-FIX-TEST.txt' "$HERE/../SKILL.md" \
  && ok "F1 kickoff renders a prompt for FIX-TEST" \
  || no "F1 kickoff renders a prompt for FIX-TEST" "launch.sh refuses a tag with no prompt file"

leak="$(grep -l '<PR>' "$REF"/*prompt*.md 2>/dev/null | tr '\n' ' ')"
# The draft PR opens only after T01 lands, so a <PR> slot can never be filled at kickoff and
# render.sh exits 2 on it. The prompts discover the number themselves instead.
if [ -z "$leak" ]; then ok "F2 no template carries an unfillable <PR> slot"
else no "F2 no template carries an unfillable <PR> slot" "still in: $leak"; fi
grep -q 'gh pr view <BRANCH> --json number' "$REF/review-find-prompt.md" \
  && ok "F2 the finder discovers the PR number at runtime" \
  || no "F2 the finder discovers the PR number at runtime" "no discovery line"

# Every slot must appear in SKILL.md's per-role table or be a fact bootstrap requires.
orphans="$(python3 - "$REF" "$HERE/../SKILL.md" <<'PY'
import glob, os, re, sys
ref, skill = sys.argv[1], sys.argv[2]
facts = set(re.findall(r'"([A-Z][A-Z0-9_]*)"', open(os.path.join(ref, "bootstrap.sh")).read()))
# Anything named in a `vars-<TAG>.env` row of the kickoff table counts as documented.
documented = set(re.findall(r'`([A-Z][A-Z0-9_]*)(?:=[^`]*)?`', open(skill).read()))
out = set()
for f in glob.glob(os.path.join(ref, "*prompt*.md")):
    out |= set(re.findall(r'<([A-Z][A-Z0-9_]*)>', open(f).read())) - facts - documented
print(" ".join(sorted(out)))
PY
)"
if [ -z "$orphans" ]; then ok "F2 every template slot is documented in the kickoff contract"
else no "F2 every template slot is documented in the kickoff contract" "undocumented: $orphans"; fi

# --- F4: the setup verdict must wait for a pending repair pass.
if grep -q 'SKIP STEP 6' "$REF/test-prompt.md" && grep -q 'only when no repair pass is pending' "$REF/test-prompt.md"; then
  ok "F4 the setup verdict is conditional on no pending repair"
else
  no "F4 the setup verdict is conditional on no pending repair" "the verdict still runs unconditionally"
fi
grep -q '## STEP 5 - FIX-TEST ONLY' "$REF/review-fix-prompt.md" \
  && ok "F4 FIX-TEST inherits the setup verdict and the golden-path re-run" \
  || no "F4 FIX-TEST inherits the setup verdict and the golden-path re-run" "no FIX-TEST section in the fixer"

# --- F5: cooldown is checked BEFORE the death marker is consumed.
order="$(python3 - "$REF/watch.sh" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
i = src.find("done|\"\")")
block = src[i:i+2000] if i >= 0 else ""
cool = block.find("recently_acted")
died = block.find('did_once "$tag:DIED"')
print("ok" if 0 <= cool < died else "bad cool=%d died=%d" % (cool, died))
PY
)"
check "F5 cooldown precedes consuming the death" "ok" "$order"

# --- F6: the acceptance gate reads the PR head, not a cached tracking ref.
# Strip comments first: accept.sh explains in prose why it no longer reads @{upstream}, and a
# grep that cannot tell code from commentary fails on its own documentation.
code="$(sed 's/[[:space:]]*#.*$//' "$REF/accept.sh")"
if printf '%s' "$code" | grep -q 'headRefOid' && ! printf '%s' "$code" | grep -q 'upstream'; then
  ok "F6 acceptance compares against the PR head, not a local tracking ref"
else
  no "F6 acceptance compares against the PR head, not a local tracking ref" "still reading a local ref"
fi
printf '%s' "$code" | grep -q 'if \[ "\$rc" = 1 \] && runs_open; then rc=8; fi' \
  && ok "F6 a deadline on a red lane with a run still open is UNKNOWN, not FAIL" \
  || no "F6 a deadline on a red lane with a run still open is UNKNOWN, not FAIL" "a stale draft-run red reads as a final FAIL"
grep -q 'AFTER="\$(pr_head)"' "$REF/accept.sh" \
  && ok "F6 the head is re-read after the wait" \
  || no "F6 the head is re-read after the wait" "a PASS could name a commit the checks never ran on"
printf '%s' "$code" | grep -q '1) runs_open && sleep 30 || break' \
  && ok "F6 a red lane waits while a run on the head is still open" \
  || no "F6 a red lane waits while a run on the head is still open" "a cancelled draft run reads as a FAIL"

# --- F7: a unique launch generation per revive, and pre-launch ids excluded.
MWS="$(mktemp -d)"
MBIN="$MWS/bin"; mkdir -p "$MBIN" "$MWS/ws/state" "$MWS/wt"
cp "$HERE/mock-claude.sh" "$MBIN/claude"; chmod +x "$MBIN/claude"
for f in agents.sh repos.sh revive.sh classify-error.sh context-used.sh launch.sh advance.sh; do
  cp "$REF/$f" "$MWS/ws/$f"
done
printf '%s\n' "$MWS/wt" > "$MWS/ws/WORKTREE"
printf 'mslug\n'        > "$MWS/ws/SLUG"
printf 'auto\n'         > "$MWS/ws/PERMISSION_MODE"
printf 'dummy\n'        > "$MWS/ws/prompt-T01.txt"
export MOCK_STATE="$MWS/mock"
mkdir -p "$MOCK_STATE"

# A finished earlier retry, already named -r1, sitting in the harness's list. This is the exact
# shape that made the second budget retry resolve the FIRST retry's session id.
cat > "$MOCK_STATE/agents.json" <<'JSON'
[{"sessionId":"OLD-R1-SID","id":"OLD-R1-S","name":"ns-mslug-T01-r1","state":"done","status":"idle","pid":null,"startedAt":10}]
JSON
printf 'OLD-SID\n' > "$MWS/ws/state/T01.session"
# Two budget waits and one budget resume already happened. Under the old arithmetic - which
# counted only `resume `/`restart ` lines - attempt was still 1 and the name still -r1.
cat > "$MWS/ws/state/T01.revivals" <<'LEDGER'
budget-blocked quota-spend OLD-SID quota-spend retry-at=1
resume-budget budget-retry OLD-SID OLD-R1-SID
budget-blocked quota-spend OLD-R1-SID quota-spend retry-at=2
LEDGER
out="$(PATH="$MBIN:$PATH" bash "$MWS/ws/revive.sh" "$MWS/ws" T01 budget-retry 2>&1)"; rc=$?
launched_name="$(awk 'END{print $1}' "$MOCK_STATE/launches" 2>/dev/null)"
recorded="$(tr -d '[:space:]' < "$MWS/ws/state/T01.session" 2>/dev/null)"
check "F7 a repeated budget retry gets a fresh launch generation" "ns-mslug-T01-r4" "$launched_name"
if [ "$recorded" != "OLD-R1-SID" ] && [ -n "$recorded" ]; then
  ok "F7 the recorded session is the new one, not the finished -r1"
else
  no "F7 the recorded session is the new one, not the finished -r1" "recorded '$recorded' (rc=$rc)"
fi

# Pre-launch exclusion, independent of the name: even with a colliding name already present,
# resolve_sid must not hand back an id that existed before the launch.
grep -q 'exclude=set(sys.argv\[2\].split())' "$REF/revive.sh" \
  && ok "F7 resolve_sid excludes pre-launch session ids" \
  || no "F7 resolve_sid excludes pre-launch session ids" "name collisions can still resolve an old session"

# --- F8: auth writes no terminal status, and auth-retry is a real recovery path.
rm -rf "$MWS/ws/state"; mkdir -p "$MWS/ws/state"
printf 'AUTH-SID\n' > "$MWS/ws/state/T01.session"
: > "$MOCK_STATE/launches"
cat > "$MOCK_STATE/agents.json" <<'JSON'
[]
JSON
# A transcript whose last breath is a logged-out error, where the classifier will find it.
PROJ="$HOME/.claude/projects/ns-test-authfix"
mkdir -p "$PROJ"
cp "$FIX/logged-out.jsonl" "$PROJ/AUTH-SID.jsonl"
out="$(PATH="$MBIN:$PATH" bash "$MWS/ws/revive.sh" "$MWS/ws" T01 api-error 2>&1)"; rc=$?
check "F8 an auth failure exits 6" "6" "$rc"
if [ ! -f "$MWS/ws/state/T01.status" ]; then
  ok "F8 auth writes NO terminal status, so the tag can still come back"
else
  no "F8 auth writes NO terminal status, so the tag can still come back" \
     "wrote '$(head -1 "$MWS/ws/state/T01.status")' - the guard at the top then blocks every recovery"
fi
[ -f "$MWS/ws/state/T01.auth-blocked" ] && ok "F8 it records an auth-blocked marker" \
  || no "F8 it records an auth-blocked marker" "nothing marks the hold"
case "$(head -1 "$MWS/ws/state/PAUSED" 2>/dev/null)" in
  auth*) ok "F8 the sprint is paused on auth" ;;
  *) no "F8 the sprint is paused on auth" "PAUSED is '$(head -1 "$MWS/ws/state/PAUSED" 2>/dev/null)'" ;;
esac

# Now the documented recovery: after /login, revive with auth-retry. It must clear the hold and
# actually resume, rather than tripping the classifier and parking the tag again.
out="$(PATH="$MBIN:$PATH" bash "$MWS/ws/revive.sh" "$MWS/ws" T01 auth-retry 2>&1)"; rc=$?
check "F8 auth-retry succeeds" "0" "$rc"
[ ! -f "$MWS/ws/state/PAUSED" ] && ok "F8 auth-retry clears the sprint-wide hold" \
  || no "F8 auth-retry clears the sprint-wide hold" "PAUSED survives"
[ ! -f "$MWS/ws/state/T01.auth-blocked" ] && ok "F8 auth-retry clears the tag marker" \
  || no "F8 auth-retry clears the tag marker" "marker survives"
if grep -q 'ns-mslug-T01' "$MOCK_STATE/launches" 2>/dev/null; then
  ok "F8 auth-retry actually resumes the conversation"
else
  no "F8 auth-retry actually resumes the conversation" "no launch recorded: $(cat "$MOCK_STATE/launches" 2>/dev/null)"
fi
rm -rf "$PROJ"

# --- F3 (async reviews): a checkpoint finder launches nothing, and FIX-FINAL is always a fresh
# session, because its rendered prompt carries the acceptance gate a resumed session would drop.
grep -q 'A CHECKPOINT review (REVIEW-C<n>) launches nothing' "$REF/review-find-prompt.md" \
  && ok "F3 a checkpoint finder launches no fixer" || no "F3 a checkpoint finder launches no fixer" "no such rule"
grep -q 'always a fresh fixer, because its rendered prompt carries the acceptance gate' "$REF/review-find-prompt.md" \
  && ok "F3 REVIEW-FINAL always launches its rendered fixer" \
  || no "F3 REVIEW-FINAL always launches its rendered fixer" "no such rule"
[ ! -e "$REF/handback.sh" ] && ok "F3 handback.sh is gone with the checkpoint fixers" \
  || no "F3 handback.sh is gone with the checkpoint fixers" "still shipped"

# --- Finished sessions are removed from the agent list, and only once their last turn has ended.
CWS="$MWS/cl"; mkdir -p "$CWS/state"
for f in agents.sh close.sh; do cp "$REF/$f" "$CWS/"; done
printf 'c1053d00-0000-4000-8000-000000000001\n' > "$CWS/state/T01.session"
: > "$MOCK_STATE/stops"; : > "$MOCK_STATE/rms"
# The real harness shape of a session that ended its turn: `state:done`, but a process still up.
row() { printf '[{"sessionId":"c1053d00-0000-4000-8000-000000000001","id":"c1053d00","name":"ns-mslug-T01","state":"done","status":"%s","pid":%s,"startedAt":1}]' "$1" "$2" > "$MOCK_STATE/agents.json"; }
cl() { PATH="$MBIN:$PATH" bash "$CWS/close.sh" "$CWS" T01 "$@" >/dev/null 2>&1; echo $?; }
stops() { wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]'; }
rms() { wc -l < "$MOCK_STATE/rms" | tr -d '[:space:]'; }
listed() { python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$MOCK_STATE/agents.json"; }
reset_close() { rm -f "$CWS/state/.closed-T01"; : > "$MOCK_STATE/stops"; : > "$MOCK_STATE/rms"; }

row idle 999999
check "close refuses a tag with no status" "3" "$(cl)"
check "close stopped nothing for a live ticket" "0" "$(stops)"
check "close removed nothing for a live ticket" "0" "$(rms)"

printf 'DONE\n' > "$CWS/state/T01.status"
row busy 999999
check "close waits while the session is still finishing its turn" "1" "$(cl)"
check "close stopped nothing mid-turn - that turn launches the successor" "0" "$(stops)"
check "close removed nothing mid-turn" "0" "$(rms)"

check "close --force removes it anyway (the runner's last pass)" "0" "$(cl --force)"
check "close stops by the SHORT id" "stop c1053d00" "$(cat "$MOCK_STATE/stops")"
check "close removes by the SHORT id" "rm c1053d00" "$(cat "$MOCK_STATE/rms")"
check "the removed session is off the agent list" "0" "$(listed)"
[ -f "$CWS/state/.closed-T01" ] && ok "close marks the tag closed" \
  || no "close marks the tag closed" "no .closed-T01"
check "close is once per tag" "0" "$(cl)"
check "a second close sends no second stop" "1" "$(stops)"
check "a second close sends no second rm" "1" "$(rms)"

reset_close
row idle 999999
check "close removes an idle finished session" "0" "$(cl)"
check "close sent exactly one rm" "1" "$(rms)"
check "the idle session is off the agent list" "0" "$(listed)"

# A stopped session is still a listed job - taking it off the list is the whole point.
reset_close
row idle null
check "close removes a session that exited but is still listed" "0" "$(cl)"
check "close sent rm to the exited session" "rm c1053d00" "$(cat "$MOCK_STATE/rms")"
check "the exited session is off the agent list" "0" "$(listed)"

reset_close
printf '[]' > "$MOCK_STATE/agents.json"
check "close of a session already off the list succeeds" "0" "$(cl)"
check "close sends no stop to a session that is off the list" "0" "$(stops)"
check "close sends no rm to a session that is off the list" "0" "$(rms)"
[ -f "$CWS/state/.closed-T01" ] && ok "close marks a session that is off the list closed" \
  || no "close marks a session that is off the list closed" "no .closed-T01"

# An rm that does not take: the row stays, so close fails and leaves the tag for the next sweep.
reset_close
row idle null
printf '1\n' > "$MOCK_STATE/rm-sticks"
check "close fails when the session stays listed after rm" "1" "$(cl)"
[ -f "$CWS/state/.closed-T01" ] && no "close leaves a still-listed tag unmarked" "marked closed" \
  || ok "close leaves a still-listed tag unmarked"
rm -f "$MOCK_STATE/rm-sticks"

# rm keeps the shared worktree only because a sprint session did not create it. The flags that
# delete a worktree anyway must never appear.
grep -n -e '--force-remove-worktree' -e '--discard-unpushed' "$REF"/*.sh >/dev/null \
  && no "no script deletes a worktree through claude rm" "found --force-remove-worktree or --discard-unpushed" \
  || ok "no script deletes a worktree through claude rm"
order="$(python3 - "$REF/watch.sh" <<'PY'
import sys
src = open(sys.argv[1]).read()
adv = src.find('do_advance "$tag"; arc=$?')
cls = src.find('do_close "$tag" || true')
force = src.find('do_close "$tag" --force')
sweep0 = src.find('say "SWEEP 0')
print("ok" if 0 <= adv < cls and 0 <= force < sweep0 else "bad adv=%d close=%d force=%d sweep0=%d" % (adv, cls, force, sweep0))
PY
)"
check "the runner closes after advancing, and force-closes before it exits" "ok" "$order"

unset MOCK_STATE
rm -rf "$MWS" "$RWS" "$BWS"

echo
echo "== model, window and compaction: resolved once, written where every reader looks =="
# 2026-12-15 review of the 1M pin: bootstrap derived CONTEXT_WINDOW into a one-value file but not
# into facts.env, so render.sh refused every ticket prompt; the phase chain never pinned a model;
# and relay 30 / ceiling 60 sat on and above the 30% compaction line. One resolver now answers all
# of it. Every configuration gets a FRESH workspace, so a stale file from an earlier run cannot
# make an assertion pass.
SF="$(mktemp -d)"; SFBIN="$SF/bin"; mkdir -p "$SFBIN" "$SF/wt" "$SF/mock"
cp "$HERE/mock-claude.sh" "$SFBIN/claude"; chmod +x "$SFBIN/claude"
code_ws() {   # code_ws [extra facts lines...] -> prints a fresh workspace with a code facts.env
  local w; w="$(mktemp -d "$SF/ws.XXXXXX")"
  printf 'REPO=r\nREPO_PATH=%s\nREPO_SLUG=o/r\nSLUG=sf\nUSER=u\nWS=%s\nWORKTREE=%s\nBRANCH=feat/x\nBASE=main\nTOOLCHAIN=none\nVERIFY=true\nFORMAT_CHECK=true\n' \
    "$SF/wt" "$w" "$SF/wt" > "$w/facts.env"
  local l; for l in "$@"; do printf '%s\n' "$l" >> "$w/facts.env"; done
  printf '%s' "$w"
}
research_ws() {
  local w; w="$(mktemp -d "$SF/ws.XXXXXX")"
  printf 'MODE=research\nSLUG=sfr\nUSER=u\nWS=%s\nWORKTREE=%s/work\nBRANCH=research/sfr\nVERIFY=bash %s/research-check.sh %s\nRESEARCH_TITLE=t\nQUESTION=q\nDECISION=d\nAUDIENCE=a\nSOURCES=Web\nTOTAL=1\n' \
    "$w" "$w" "$w" "$w" > "$w/facts.env"
  printf '%s' "$w"
}
bs() { bash "$REF/bootstrap.sh" "$1" "$REF" >/dev/null 2>&1; echo $?; }
val() { tr -d '[:space:]' < "$1/$2" 2>/dev/null; }

W="$(code_ws)"
check "defaults: a code sprint with no model, window or rungs bootstraps" "0" "$(bs "$W")"
check "defaults: MODEL" "opus[1m]" "$(val "$W" MODEL)"
check "defaults: CONTEXT_WINDOW follows the model" "1000000" "$(val "$W" CONTEXT_WINDOW)"
check "defaults: compaction at 30" "30" "$(val "$W" AUTOCOMPACT_PCT)"
check "defaults: the rungs 20 / 25 / 28, all below compaction" "20 25 28" \
  "$(val "$W" WARN_AT_USED) $(val "$W" RELAY_AT_USED) $(val "$W" CEILING_USED)"
grep -q '^CONTEXT_WINDOW=1000000$' "$W/facts.env" && ok "the derived window is appended to facts.env, where render.sh reads" \
  || no "the derived window is appended to facts.env, where render.sh reads" "$(cat "$W/facts.env")"
printf 'TAG=T01\nNN=01\nTICKET_TITLE=t\nGOTCHAS=none\nNEXT_TAG=T02\nCONVENTIONS=AGENTS.md\nTOTAL=2\n' > "$W/vars-T01.env"
bash "$W/render.sh" "$W" "$W/implementer-prompt.md" "$W/prompt-T01.txt" "$W/vars-T01.env" >/dev/null 2>&1
check "a ticket prompt renders with the window left out of facts.env" "0" "$?"
grep -q 'context-used.sh --self 1000000' "$W/prompt-T01.txt" && grep -q '25% used' "$W/prompt-T01.txt" \
  && ok "and carries the resolved window and relay line" \
  || no "and carries the resolved window and relay line" "$(grep -n 'context-used\|% used' "$W/prompt-T01.txt" | head -5)"
before="$(cat "$W/facts.env")"
check "a second bootstrap succeeds" "0" "$(bs "$W")"
check "and leaves facts.env exactly as it was" "$before" "$(cat "$W/facts.env")"
# A vars file read after facts.env may not move a session fact: it would win over the checked one.
printf 'TAG=T02\nNN=02\nTICKET_TITLE=t\nGOTCHAS=none\nNEXT_TAG=T03\nCONVENTIONS=AGENTS.md\nTOTAL=2\nCONTEXT_WINDOW=200000\n' > "$W/vars-T02.env"
out="$(bash "$W/render.sh" "$W" "$W/implementer-prompt.md" "$W/prompt-T02.txt" "$W/vars-T02.env" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && [[ "$out" == *"vars-T02.env sets CONTEXT_WINDOW"* ]] && [ ! -f "$W/prompt-T02.txt" ]; then
  ok "render.sh refuses a per-tag vars file that sets a session fact, naming file and key"
else no "render.sh refuses a per-tag vars file that sets a session fact, naming file and key" "rc=$rc: $out"; fi

W="$(research_ws)"
check "defaults: a research sprint bootstraps" "0" "$(bs "$W")"
printf 'TAG=T01\nNN=01\nTICKET_TITLE=t\nGOTCHAS=none\nNEXT_TAG=REVIEW-FINAL\nTOTAL=1\n' > "$W/vars-T01.env"
bash "$W/render.sh" "$W" "$W/research-ticket-prompt.md" "$W/prompt-T01.txt" "$W/vars-T01.env" >/dev/null 2>&1
check "a research ticket prompt renders with the window left out" "0" "$?"

W="$(code_ws CONTEXT_WINDOW=200000)"
check "legacy: only CONTEXT_WINDOW=200000 bootstraps" "0" "$(bs "$W")"
check "legacy: and means the 200k model" "opus" "$(val "$W" MODEL)"
W="$(code_ws MODEL=sonnet AUTOCOMPACT_PCT=50 WARN_AT_USED=30 RELAY_AT_USED=40 CEILING_USED=45)"
check "explicit values that keep the order win" "0" "$(bs "$W")"
check "explicit: the window follows a 200k model" "200000" "$(val "$W" CONTEXT_WINDOW)"
check "explicit: every value as given" "sonnet 50 30 40 45" \
  "$(val "$W" MODEL) $(val "$W" AUTOCOMPACT_PCT) $(val "$W" WARN_AT_USED) $(val "$W" RELAY_AT_USED) $(val "$W" CEILING_USED)"
W="$(code_ws AUTOCOMPACT_PCT=030)"
check "a zero-padded percent is accepted" "0" "$(bs "$W")"
check "and passed on normalized" "30" "$(val "$W" AUTOCOMPACT_PCT)"
grep -q '^AUTOCOMPACT_PCT=030$' "$W/facts.env" && [ "$(sed -n 's/^AUTOCOMPACT_PCT=//p' "$W/facts.env" | tail -1)" = "30" ] \
  && ok "the user's line is kept and the normalized value written after it" \
  || no "the user's line is kept and the normalized value written after it" "$(grep AUTOCOMPACT "$W/facts.env")"
# The generated block is regenerated, never read back as input: an edit to the user's line wins
# on the next run, and a window derived for the old model does not linger.
python3 - "$W/facts.env" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read().replace("AUTOCOMPACT_PCT=030\n", "AUTOCOMPACT_PCT=040\nMODEL=sonnet\n")
open(p, "w").write(s)
PY
check "after an edit, the resolver runs again" "0" \
  "$(python3 "$REF/session-facts.py" "$W/facts.env" --derive "$W" >/dev/null 2>&1; echo $?)"
check "and takes the edited percent and the new model's window" "40 sonnet 200000" \
  "$(val "$W" AUTOCOMPACT_PCT) $(val "$W" MODEL) $(val "$W" CONTEXT_WINDOW)"
check "with one generated block, at the end" "1 1" \
  "$(grep -c '^# >>> resolved' "$W/facts.env") $(tail -1 "$W/facts.env" | grep -c '^# <<< resolved')"
check "whose window is the new one" "200000" "$(sed -n 's/^CONTEXT_WINDOW=//p' "$W/facts.env" | tail -1)"
# A damaged block must not take the user's later lines with it (a conductor appends TOTAL after it).
BEG='# >>> resolved by session-facts.py - regenerated on every run, edit the lines above it'
END='# <<< resolved by session-facts.py'
for bad in "no end|SLUG=demo\n$BEG\nMODEL=opus[1m]\nTOTAL=6\nUSER=Jo" \
           "an end with no start|SLUG=demo\nTOTAL=6\n$END" \
           "a block inside a block|SLUG=demo\n$BEG\n$BEG\nMODEL=opus[1m]\n$END\n$END"; do
  label="${bad%%|*}"; body="${bad#*|}"
  F="$SF/damaged.env"; printf "$body\n" > "$F"; cp "$F" "$F.orig"
  rc="$(python3 "$REF/session-facts.py" "$F" >/dev/null 2>&1; echo $?)"
  if [ "$rc" = "1" ] && cmp -s "$F" "$F.orig"; then ok "refused: a generated block with $label, and the file is untouched"
  else no "refused: a generated block with $label, and the file is untouched" "rc=$rc: $(cat "$F")"; fi
done
for bad in "MODEL=opus CONTEXT_WINDOW=1000000|a window that disagrees with MODEL" \
           "AUTOCOMPACT_PCT=3_0|a percent that is not plain digits" \
           "RELAY_AT_USED=-1|a negative percent" \
           "AUTOCOMPACT_PCT=0|a compaction line of 0" \
           "AUTOCOMPACT_PCT=101|a compaction line over 100" \
           "CEILING_USED=30|a ceiling on the compaction line" \
           "WARN_AT_USED=26|a warn line above the relay line" \
           "RELAY_AT_USED=30|a relay line above the default ceiling" \
           'MODEL=opus"x|a model id with a quote'; do
  facts="${bad%%|*}"; label="${bad#*|}"
  # shellcheck disable=SC2086
  W="$(code_ws $facts)"
  check "refused: $label" "1" "$(bs "$W")"
  if grep -q 'resolved by session-facts' "$W/facts.env" || [ -f "$W/MODEL" ]; then
    no "refused: $label leaves facts.env and the workspace untouched" "$(cat "$W/facts.env")"
  else ok "refused: $label leaves facts.env and the workspace untouched"; fi
done

# What every session is actually started with: the --settings the mock claude received. Each
# scenario has its own mock state, every launch's exit status is asserted, and a settings check
# reads the newest record for THAT session name. A launch that failed before reaching claude used
# to pass on the previous scenario's identical record.
sfc() { local m="$1"; shift; mkdir -p "$m"; MOCK_STATE="$m" PATH="$SFBIN:$PATH" "$@"; }
settings_of() { awk -v n="$2" '$1 == n { sub(/^[^ ]+ /, ""); s = $0 } END { print s }' "$1/settings" 2>/dev/null; }
launches_of() { awk -v n="$2" '$1 == n' "$1/launches" 2>/dev/null | wc -l | tr -d ' '; }
DEFWANT='{"remoteControlAtStartup":false,"model":"opus[1m]","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"30"}}'

W="$(code_ws 'MODEL=sonnet[1m]' AUTOCOMPACT_PCT=40)"
check "a non-default model and percent bootstrap" "0" "$(bs "$W")"
WANT='{"remoteControlAtStartup":false,"model":"sonnet[1m]","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"40"}}'
M="$SF/mock-sprint"
printf 'go\n' > "$W/prompt-T01.txt"
sfc "$M" bash "$W/launch.sh" "$W" T01 >/dev/null 2>&1; check "launch: exits 0" "0" "$?"
check "launch: one new session named ns-sf-T01" "1" "$(launches_of "$M" ns-sf-T01)"
check "launch: the session starts on the pinned model and compaction line" "$WANT" "$(settings_of "$M" ns-sf-T01)"
check "agents.sh settings prints the same JSON for launches no script makes" "$WANT" "$(bash "$W/agents.sh" settings)"
check "agents.sh settings ignores an inherited WS that names another workspace" "$WANT" \
  "$(WS="$SF" bash "$W/agents.sh" settings)"
check "agents.sh settings takes the workspace as its argument" "$WANT" "$(bash "$REF/agents.sh" settings "$W")"
WB="$SF/ws-blank"; mkdir -p "$WB"; printf '\n' > "$WB/MODEL"; printf '30\n' > "$WB/AUTOCOMPACT_PCT"
check "agents.sh settings refuses a MODEL file that holds only whitespace" "1" \
  "$(bash "$REF/agents.sh" settings "$WB" >/dev/null 2>&1; echo $?)"
check "agents.sh settings refuses a workspace that does not exist" "1" \
  "$(bash "$REF/agents.sh" settings "$SF/no-such-ws" >/dev/null 2>&1; echo $?)"
printf '[]' > "$M/agents.json"; printf 'OLD-SID\n' > "$W/state/T01.session"
sfc "$M" bash "$W/revive.sh" "$W" T01 api-error >/dev/null 2>&1; check "resume: revive.sh exits 0" "0" "$?"
check "resume: the resumed session's id is the one recorded" "$(tail -1 "$M/launches" | cut -d' ' -f3)" \
  "$(tr -d '[:space:]' < "$W/state/T01.session")"
case "$(tail -1 "$M/launches" 2>/dev/null)" in
  *" OLD-SID "*) check "resume: the resumed session keeps the pinned settings" "ns-sf-T01-r1 $WANT" "$(tail -1 "$M/settings")" ;;
  *) no "resume: the resumed session keeps the pinned settings" "no resume launch: $(tail -1 "$M/launches" 2>/dev/null)" ;;
esac
printf '[]' > "$M/agents.json"
printf 'resume api-error OLD-SID X - at=%s\nresume api-error OLD-SID Y - at=%s\n' "$(date +%s)" "$(date +%s)" >> "$W/state/T01.revivals"
printf 'GONE-SID\n' > "$W/state/T01.session"
sfc "$M" bash "$W/revive.sh" "$W" T01 api-error >/dev/null 2>&1; check "restart: revive.sh exits 0" "0" "$?"
check "restart: the fresh session's id is the one recorded" "$(tail -1 "$M/launches" | cut -d' ' -f3)" \
  "$(tr -d '[:space:]' < "$W/state/T01.session")"
check "restart: a second fresh session named ns-sf-T01" "2" "$(launches_of "$M" ns-sf-T01)"
check "restart: the fresh session keeps the pinned settings" "$WANT" "$(settings_of "$M" ns-sf-T01)"

# A research sprint's ticket, on the defaults.
W="$(research_ws)"
check "a research sprint bootstraps for a launch" "0" "$(bs "$W")"
M="$SF/mock-research"
printf 'go\n' > "$W/prompt-T01.txt"
sfc "$M" bash "$W/launch.sh" "$W" T01 >/dev/null 2>&1; check "research launch: exits 0" "0" "$?"
check "research launch: one new session named ns-sfr-T01" "1" "$(launches_of "$M" ns-sfr-T01)"
check "research launch: the ticket starts on the default model and compaction line" "$DEFWANT" \
  "$(settings_of "$M" ns-sfr-T01)"

# The phase chain gets settings no other scenario uses, and its own mock, so its assertions can
# only pass on its own launch.
P="$SF/phases"; M="$SF/mock-phases"
PWANT='{"remoteControlAtStartup":false,"model":"haiku","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"35"}}'
check "phase chain: init takes the model and compaction line" "0" \
  "$(sfc "$M" bash "$REF/phase-chain.sh" init "$P" "$REF" sfp "MODEL=haiku" "AUTOCOMPACT_PCT=35" >/dev/null 2>&1; echo $?)"
check "phase chain: the window follows the model" "200000" "$(val "$P" CONTEXT_WINDOW)"
check "phase chain: add exits 0" "0" "$(sfc "$M" bash "$P/phase-chain.sh" add "$P" CONDUCTOR "$SF/wt" >/dev/null 2>&1; echo $?)"
printf 'conduct\n' > "$P/prompt-CONDUCTOR.txt"
sfc "$M" bash "$P/launch.sh" "$P" CONDUCTOR >/dev/null 2>&1; check "phase chain: the conductor launch exits 0" "0" "$?"
check "phase chain: one new session named ns-sfp-CONDUCTOR" "1" "$(launches_of "$M" ns-sfp-CONDUCTOR)"
check "phase chain: a conductor starts on the pinned settings" "$PWANT" "$(settings_of "$M" ns-sfp-CONDUCTOR)"
check "phase chain: its relay prints the same settings" "$PWANT" "$(bash "$P/agents.sh" settings)"
P2="$SF/phases-default"; sfc "$M" bash "$REF/phase-chain.sh" init "$P2" "$REF" sfp >/dev/null 2>&1
check "phase chain: init with no arguments exits 0" "0" "$?"
check "phase chain: no arguments pins the sprint defaults" "opus[1m] 1000000 30" \
  "$(val "$P2" MODEL) $(val "$P2" CONTEXT_WINDOW) $(val "$P2" AUTOCOMPACT_PCT)"
P3="$SF/phases-legacy"; sfc "$M" bash "$REF/phase-chain.sh" init "$P3" "$REF" sfp 200000 >/dev/null 2>&1
check "phase chain: init with a bare window exits 0" "0" "$?"
check "phase chain: the legacy bare window still works and means the 200k model" "opus 200000" \
  "$(val "$P3" MODEL) $(val "$P3" CONTEXT_WINDOW)"
check "phase chain: a malformed percent is refused" "1" \
  "$(sfc "$M" bash "$REF/phase-chain.sh" init "$SF/phases-bad" "$REF" sfp AUTOCOMPACT_PCT=x >/dev/null 2>&1; echo $?)"
check "phase chain: an unknown argument is refused" "1" \
  "$(sfc "$M" bash "$REF/phase-chain.sh" init "$SF/phases-bad2" "$REF" sfp bogus >/dev/null 2>&1; echo $?)"

# The kickoff line night-marathon documents, run as written under zsh, the user's shell. Unquoted,
# `MODEL=opus[1m]` is a glob there and zsh stops with "no matches found" before bash ever runs.
NMS="$HERE/../../night-marathon/SKILL.md"
if command -v zsh >/dev/null 2>&1; then
  PZ="$SF/phases-zsh"
  cmd="$(python3 - "$NMS" "$REF" "$PZ" <<'PY'
import sys
src, ref, pz = sys.argv[1:4]
lines = open(src).read().splitlines()
i = next(n for n, l in enumerate(lines) if "phase-chain.sh init <WS>/phases" in l)
cmd = ""
while True:
    part = lines[i].strip()
    cont = part.endswith("\\")
    cmd += part.rstrip("\\").strip() + " "
    i += 1
    if not cont:
        break
for k, v in {"<NS>/references": ref, "<WS>/phases": pz, "<SLUG>": "sfz", "<MODEL>": "opus[1m]",
             "<CONTEXT_WINDOW>": "1000000", "<AUTOCOMPACT_PCT>": "30", "<WARN_AT_USED>": "20",
             "<RELAY_AT_USED>": "25", "<CEILING_USED>": "28"}.items():
    cmd = cmd.replace(k, v)
print(cmd.strip())
PY
)"
  check "zsh: the documented phase-chain init runs as written" "0" "$(zsh -f -c "$cmd" >/dev/null 2>&1; echo $?)"
  check "zsh: and pins the documented model and window" "opus[1m] 1000000" "$(val "$PZ" MODEL) $(val "$PZ" CONTEXT_WINDOW)"
  check "zsh: the unquoted form this guards against does fail" "1" \
    "$(zsh -f -c 'echo MODEL=opus[1m]' >/dev/null 2>&1; echo $?)"
else
  echo "  skip zsh smoke test - zsh is not installed"
fi

# A configuration the user set survives every hop of a marathon: the research facts, the phase
# chain the kickoff builds from the resolver's output, and the build prompt that starts the build
# sprint. The kickoffs used to tell the launcher to leave these values out.
NMD2="$HERE/../../night-marathon"; PRS="$HERE/../../product-research/SKILL.md"
grep -q 'only when the invocation sets them' "$NMD2/SKILL.md" \
  && ok "night-marathon keeps the thresholds the invocation sets" || no "night-marathon keeps the thresholds the invocation sets" "absent"
grep -q 'only when the user set them' "$PRS" \
  && ok "product-research keeps the thresholds the user sets" || no "product-research keeps the thresholds the user sets" "absent"
R="$(research_ws)"
printf 'MODEL=sonnet\nAUTOCOMPACT_PCT=40\nWARN_AT_USED=25\nRELAY_AT_USED=30\nCEILING_USED=35\n' >> "$R/facts.env"
CUSTOM="MODEL=sonnet CONTEXT_WINDOW=200000 AUTOCOMPACT_PCT=40 WARN_AT_USED=25 RELAY_AT_USED=30 CEILING_USED=35"
out="$(python3 "$REF/session-facts.py" "$R/facts.env" --derive "$R")"; rc=$?
check "custom: the research kickoff resolves the user's values" "0 $CUSTOM" "$rc $(printf '%s' "$out" | tr '\n' ' ' | sed 's/ $//')"
read -r -a CARGS <<< "$(printf '%s' "$out" | tr '\n' ' ')"
PCU="$SF/phases-custom"
sfc "$SF/mock-custom" bash "$REF/phase-chain.sh" init "$PCU" "$REF" sfc "${CARGS[@]}" >/dev/null 2>&1
check "custom: the phase chain takes the resolver's six lines" "0" "$?"
check "custom: and holds them" "sonnet 200000 40 25 30 35" \
  "$(val "$PCU" MODEL) $(val "$PCU" CONTEXT_WINDOW) $(val "$PCU" AUTOCOMPACT_PCT) $(val "$PCU" WARN_AT_USED) $(val "$PCU" RELAY_AT_USED) $(val "$PCU" CEILING_USED)"
check "custom: a conductor relay prints them" \
  '{"remoteControlAtStartup":false,"model":"sonnet","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"40"}}' "$(bash "$PCU/agents.sh" settings)"
python3 - "$NMD2/references/build-prompt.md" "$R/facts.env" "$R/vars-BUILD.env" <<'PY'
import re, sys
tpl, facts, out = sys.argv[1:4]
have = {l.split("=", 1)[0] for l in open(facts) if re.match(r"[A-Z][A-Z0-9_]*=", l)}
slots = sorted(set(re.findall(r"<([A-Z][A-Z0-9_]*)>", open(tpl).read())) - have)
open(out, "w").write("".join("%s=x\n" % s for s in slots))
PY
bash "$REF/render.sh" "$R" "$NMD2/references/build-prompt.md" "$R/prompt-BUILD.txt" "$R/vars-BUILD.env" >/dev/null 2>&1
check "custom: the build prompt renders from the research facts" "0" "$?"
grep -q 'Write `MODEL=sonnet`, `CONTEXT_WINDOW=200000`, `AUTOCOMPACT_PCT=40`, `WARN_AT_USED=25`, `RELAY_AT_USED=30` and `CEILING_USED=35` into the build sprint' "$R/prompt-BUILD.txt" \
  && ok "custom: and hands the build sprint the user's values" \
  || no "custom: and hands the build sprint the user's values" "$(grep -n 'Session facts' "$R/prompt-BUILD.txt")"

# The product-research launch line, run as written: it must not start a conductor when the
# settings cannot be resolved, and must start one on them when they can.
LAUNCH="$(grep -m1 'agents.sh settings <WS>)" && cd <WS> && claude --bg' "$PRS" | sed 's/^ *//')"
[ -n "$LAUNCH" ] && ok "product-research resolves the settings before it launches" \
  || no "product-research resolves the settings before it launches" "no guarded launch line"
plaunch() {   # plaunch <ws> -> runs the documented line against <ws> with a mock claude; prints rc
  local l="${LAUNCH//<NS>\/references/$REF}"; l="${l//<WS>/$1}"; l="${l//<SLUG>/prx}"
  ( MOCK_STATE="$SF/mock-pr" PATH="$SFBIN:$PATH" bash -c "$l" >/dev/null 2>&1; echo $? )
}
mkdir -p "$SF/mock-pr" "$SF/pr-unresolved"; printf 'go\n' > "$SF/pr-unresolved/prompt-CONDUCTOR.txt"
check "product-research: an unresolved workspace fails the launch" "1" "$(plaunch "$SF/pr-unresolved")"
check "product-research: and starts no conductor" "0" "$(launches_of "$SF/mock-pr" ns-prx-CONDUCTOR)"
printf 'go\n' > "$R/prompt-CONDUCTOR.txt"
check "product-research: a resolved workspace launches" "0" "$(plaunch "$R")"
check "product-research: on the resolved settings" \
  '{"remoteControlAtStartup":false,"model":"sonnet","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"40"}}' \
  "$(settings_of "$SF/mock-pr" ns-prx-CONDUCTOR)"

# A workspace bootstrapped before MODEL existed keeps the settings it was built with, and sourcing
# its agents.sh succeeds under `set -e`, which a bare failing `cat` used to break.
L="$SF/legacy"; mkdir -p "$L/state"; M="$SF/mock-legacy"
cp "$REF/agents.sh" "$REF/repos.sh" "$REF/launch.sh" "$L/"
printf '%s\n' "$SF/wt" > "$L/WORKTREE"; printf 'sfl\n' > "$L/SLUG"; printf 'auto\n' > "$L/PERMISSION_MODE"
printf 'go\n' > "$L/prompt-T01.txt"
check "legacy workspace: agents.sh sources under bash -eu" "0" \
  "$(WS="$L" bash -euc '. "$WS/agents.sh"' >/dev/null 2>&1; echo $?)"
sfc "$M" bash "$L/launch.sh" "$L" T01 >/dev/null 2>&1; check "legacy workspace: the launch exits 0" "0" "$?"
check "legacy workspace: a launch keeps Remote Control off and nothing else" '{"remoteControlAtStartup":false}' \
  "$(settings_of "$M" ns-sfl-T01)"
rm -rf "$SF"

echo
echo "== research mode: bootstrap builds a local repo, no PR, and its own fact set =="
QWS="$(mktemp -d)"
research_facts() {
  cat > "$QWS/facts.env" <<ENV
MODE=research
SLUG=pricing-20261001
USER=Amit
WS=$QWS
WORKTREE=$QWS/work
BRANCH=research/pricing-20261001
VERIFY=bash $QWS/research-check.sh $QWS
RESEARCH_TITLE=How competitors price seats
QUESTION=How do the top five competitors price per seat?
DECISION=Whether to move to per-seat pricing
AUDIENCE=the product team
SOURCES=Web (WebSearch, WebFetch); Slack; Google Drive
TOTAL=3
CONTEXT_WINDOW=200000
WARN_AT_USED=20
RELAY_AT_USED=25
CEILING_USED=28
ENV
}
drop_fact() { grep -v "^$1=" "$QWS/facts.env" > "$QWS/facts.env.tmp"; mv "$QWS/facts.env.tmp" "$QWS/facts.env"; }

research_facts
out="$(bash "$REF/bootstrap.sh" "$QWS" "$REF" 2>&1)"; rc=$?
check "research bootstrap succeeds without any repo facts" "0" "$rc"
check "MODE derived" "research" "$(cat "$QWS/MODE" 2>/dev/null)"
check "the worktree is a local repo on the sprint branch" "research/pricing-20261001" \
  "$(git -C "$QWS/work" rev-parse --abbrev-ref HEAD 2>/dev/null)"
check "it has a HEAD for launch.sh to record" "0" \
  "$(git -C "$QWS/work" rev-parse HEAD >/dev/null 2>&1; echo $?)"
check "it has no remote" "" "$(git -C "$QWS/work" remote 2>/dev/null)"
[ -f "$QWS/state/.pr-asked" ] && ok "the runner's NEEDS-PR ask is pre-answered" \
  || no "the runner's NEEDS-PR ask is pre-answered" "no state/.pr-asked"
for need in research-check.sh research-ticket-prompt.md research-continuation-prompt.md \
            research-review-find-prompt.md research-review-fix-prompt.md research-synth-prompt.md \
            research-plan-template.md research-output.md; do
  [ -f "$QWS/$need" ] && ok "copied $need" || no "copied $need" "absent from $QWS"
done
out="$(bash "$REF/bootstrap.sh" "$QWS" "$REF" 2>&1)"; rc=$?
check "re-running bootstrap keeps the existing repo" "0" "$rc"
# Claude Code refuses file edits from a background session in a repo's MAIN checkout. In a linked
# worktree the git dir and the common git dir differ.
[ "$(git -C "$QWS/work" rev-parse --absolute-git-dir)" != "$(cd "$QWS/work" && cd "$(git rev-parse --git-common-dir)" && pwd -P)" ] \
  && ok "the research worktree is a linked one, so background sessions may write in it" \
  || no "the research worktree is a linked one, so background sessions may write in it" "it is the main checkout"
check "and does not add a second root commit" "1" "$(git -C "$QWS/work" rev-list --count HEAD)"

drop_fact QUESTION
out="$(bash "$REF/bootstrap.sh" "$QWS" "$REF" 2>&1)"; rc=$?
check "a missing research fact fails bootstrap" "1" "$rc"
case "$out" in *QUESTION*) ok "it names the missing research fact" ;; *) no "it names the missing research fact" "got: $out" ;; esac
research_facts
drop_fact MODE
printf 'MODE=essay\n' >> "$QWS/facts.env"
out="$(bash "$REF/bootstrap.sh" "$QWS" "$REF" 2>&1)"; rc=$?
check "an unknown MODE fails bootstrap" "1" "$rc"
research_facts
bash "$REF/bootstrap.sh" "$QWS" "$REF" >/dev/null 2>&1

CWS="$(mktemp -d)"
cat > "$CWS/facts.env" <<ENV
REPO=r
REPO_PATH=/tmp/repo
REPO_SLUG=owner/repo
SLUG=codesprint
USER=Amit
WS=$CWS
WORKTREE=/tmp/wt
BRANCH=feat/x
BASE=origin/main
TOOLCHAIN=none
VERIFY=true
FORMAT_CHECK=true
ENV
bash "$REF/bootstrap.sh" "$CWS" "$REF" >/dev/null 2>&1
check "a code sprint defaults to MODE=code" "code" "$(cat "$CWS/MODE" 2>/dev/null)"
[ ! -f "$CWS/state/.pr-asked" ] && ok "a code sprint still gets its NEEDS-PR ask" \
  || no "a code sprint still gets its NEEDS-PR ask" "code-mode bootstrap wrote .pr-asked"
rm -rf "$CWS"

echo
echo "== research-check.sh: every claim names its source =="
F="$QWS/work/findings/01-acme.md"
rc_of() { bash "$QWS/research-check.sh" "$QWS" "$@" >/dev/null 2>&1; echo $?; }
# edit <old> <new>: one literal replacement in the findings file.
edit() { python3 -c 'import sys; p,a,b=sys.argv[1:4]; s=open(p).read(); assert a in s, a; open(p,"w").write(s.replace(a,b,1))' "$F" "$1" "$2"; }
good() {
  cat > "$F" <<'MD'
# 01: How Acme prices

**Question:** How does Acme price seats?

## Answer
Acme charges per seat with a volume discount [S1][S2].
**Confidence:** medium - two sources, one is a forum post.

## Findings
- Acme lists $12 per seat per month on its pricing page [S1]
- Customers in Slack say the discount starts at 50 seats [S2]
- So a 100-seat team likely pays under $1,200 a month [INFERENCE]

## Gaps
- Enterprise pricing is not public.

## Sources
- [S1] Acme pricing - https://acme.example/pricing - accessed 2026-10-01
- [S2] #sales thread - connector:Slack #sales 2026-09-30 p1727700000 - accessed 2026-10-01
MD
}
check "no findings files: FAIL" "1" "$(rc_of)"
good
check "a well-cited findings file: PASS" "0" "$(rc_of)"
good; edit "- So a 100-seat team" "- An uncited claim
- So a 100-seat team"
check "an uncited finding: FAIL" "1" "$(rc_of)"
good; edit "page [S1]" "page [S3]"
check "citing a source Sources does not define: FAIL" "1" "$(rc_of)"
good; edit "https://acme.example/pricing" "the pricing page"
check "a source with no locator: FAIL" "1" "$(rc_of)"
good; edit "https://acme.example/pricing" "repo:web/src/pricing/table.tsx:42 @8a2256f"
check "a repo:<path>:<line> @<sha> locator: PASS" "0" "$(rc_of)"
good; edit "https://acme.example/pricing" "repo: see the code"
check "a bare repo: with no path: FAIL" "1" "$(rc_of)"
good; edit "## Gaps" "## Holes"
check "a missing section: FAIL" "1" "$(rc_of)"
# A ceiling relay that found no usable source has nothing to cite: VERIFY refuses an empty source
# list, so the successor's instructions may not demand a commit before it has one.
good; edit "- [S1] Acme pricing - https://acme.example/pricing - accessed 2026-10-01
- [S2] #sales thread - connector:Slack #sales 2026-09-30 p1727700000 - accessed 2026-10-01" ""
check "an empty source list: FAIL" "1" "$(rc_of)"
good
B="$QWS/work/findings/02-blocked.md"
printf '# 02: Blocked\n\n## Answer\nNone.\n\n## Findings\n- Nothing could be opened\n\n## Gaps\n- All of it.\n\n## Sources\n' > "$B"
check "a blocked ticket's empty draft left in findings/ fails the next ticket's VERIFY" "1" "$(rc_of)"
python3 -c 'import os,sys; os.replace(sys.argv[1], sys.argv[2])' "$B" "$QWS/state/T02.draft.md"
check "moved out of findings/ as the prompt says, the next ticket passes" "0" "$(rc_of)"
grep -q 'Before that, there is no findings file' "$REF/research-ticket-prompt.md" \
  && grep -q 'state/<TAG>.draft.md' "$REF/research-ticket-prompt.md" \
  && grep -q 'state/<CONT_TAG>.draft.md' "$REF/research-continuation-prompt.md" \
  && grep -q 'BLOCKED may have no findings file' "$REF/research-review-find-prompt.md" \
  && grep -q 'A BLOCKED ticket may have no findings file' "$REF/research-synth-prompt.md" \
  && ok "no findings file without evidence; a blocked draft leaves findings/; review and synth read its summary" \
  || no "no findings file without evidence; a blocked draft leaves findings/; review and synth read its summary" "absent"
grep -q 'no usable evidence' "$REF/research-continuation-prompt.md" \
  && grep -q 'pursue the first open lead now' "$REF/research-continuation-prompt.md" \
  && grep -q 'BLOCKED: no allowed source could be opened' "$REF/research-continuation-prompt.md" \
  && grep -q 'If not one source could be opened' "$REF/research-ticket-prompt.md" \
  && ok "a research relay with no usable evidence pursues a lead first, and may end BLOCKED without a commit" \
  || no "a research relay with no usable evidence pursues a lead first, and may end BLOCKED without a commit" "absent"
good
check "--final with no artifact: FAIL" "1" "$(rc_of --final)"
mkdir -p "$QWS/artifact" && echo '<!doctype html><title>x</title>' > "$QWS/artifact/index.html"
check "--final with an artifact but no URL: FAIL" "1" "$(rc_of --final)"
echo "https://claude.ai/artifact/abc" > "$QWS/state/ARTIFACT.url"
check "--final with an artifact and its URL: PASS" "0" "$(rc_of --final)"
D="$QWS/state/DELIVERABLES"
printf 'OUTPUT=deck, sheet\n' >> "$QWS/facts.env"
check "OUTPUT with nothing delivered: FAIL" "1" "$(rc_of --final)"
echo "deck https://claude.ai/artifact/deck1" > "$D"
check "OUTPUT with one of two formats: FAIL" "1" "$(rc_of --final)"
echo "sheet LOCAL-ONLY $QWS/artifact/my sheet.csv (upload refused)" >> "$D"
check "a LOCAL-ONLY file that is not there: FAIL" "1" "$(rc_of --final)"
echo "a,b" > "$QWS/artifact/my sheet.csv"
mv "$QWS/artifact/index.html" "$QWS/artifact/index.off"
check "a deck and a sheet need no page: PASS" "0" "$(rc_of --final)"
drop_fact OUTPUT; printf 'OUTPUT=page\n' >> "$QWS/facts.env"
echo "page https://claude.ai/artifact/p1" > "$D"
check "OUTPUT=page still needs the page file: FAIL" "1" "$(rc_of --final)"
mv "$QWS/artifact/index.off" "$QWS/artifact/index.html"
check "OUTPUT=page with its file and URL: PASS" "0" "$(rc_of --final)"
drop_fact OUTPUT; printf 'OUTPUT=poster\n' >> "$QWS/facts.env"; echo "poster https://x.example" > "$D"
check "an unknown format: FAIL" "1" "$(rc_of --final)"
drop_fact OUTPUT

echo
echo "== follow-run.sh: the result comes back to the user's session =="
FR="$HERE/../../product-research/references/follow-run.sh"
FW="$(mktemp -d)"; FC="$(mktemp -d)"; mkdir -p "$FW/state" "$FC/projects/p"
fr() { out="$(CLAUDE_CONFIG_DIR="$FC" POLL_SECONDS=1 START_MINUTES="${SM:-0}" QUIET_MINUTES="${QM:-90}" bash "$FR" "$FW" "$1" 2>&1)"; echo $?; }
echo "aaaa-1111" > "$FW/state/T01.session"
check "a session id with no transcript is not a start" "1" "$(fr started)"
echo '{"type":"user"}' > "$FC/projects/p/aaaa-1111.jsonl"
check "a prompt nobody answered is not a start" "1" "$(fr started)"
echo '{"type":"assistant"}' >> "$FC/projects/p/aaaa-1111.jsonl"
check "a reply from the model is a start" "0" "$(fr started)"
check "a run with no report that went quiet: exit 1" "1" "$(QM=0 fr finished)"
echo "report" > "$FW/REPORT.md"; echo "deck https://claude.ai/artifact/deck1" > "$FW/state/DELIVERABLES"
check "a report: exit 0" "0" "$(fr finished)"
out="$(CLAUDE_CONFIG_DIR="$FC" POLL_SECONDS=1 bash "$FR" "$FW" finished 2>&1)"
case "$out" in *"deck https://claude.ai/artifact/deck1"*) ok "it prints every deliverable" ;; *) no "it prints every deliverable" "got: $out" ;; esac
rm -rf "$FW" "$FC"

echo
echo "== research templates render with nothing left unfilled =="
cat > "$QWS/vars-T01.env" <<'ENV'
TAG=T01
NN=01
TICKET_TITLE=How Acme prices
GOTCHAS=None known.
NEXT_TAG=T02
TOTAL=3
ENV
cat > "$QWS/vars-REVIEW-FINAL.env" <<'ENV'
TAG=REVIEW-FINAL
FIX_TAG=FIX-FINAL
NEXT_AFTER_FIX=SYNTH
ENV
cat > "$QWS/vars-FIX-FINAL.env" <<'ENV'
TAG=FIX-FINAL
FIND_TAG=REVIEW-FINAL
NEXT_TAG=SYNTH
ENV
printf 'TAG=SYNTH\n' > "$QWS/vars-SYNTH.env"
cat > "$QWS/vars-T01c2.env" <<'ENV'
CONT_TAG=T01c2
PREV_TAG=T01
NN=01
TICKET_TITLE=How Acme prices
NEXT_TAG=T02
ENV
for pair in "research-ticket-prompt.md:T01" "research-review-find-prompt.md:REVIEW-FINAL" \
            "research-review-fix-prompt.md:FIX-FINAL" "research-synth-prompt.md:SYNTH" \
            "research-continuation-prompt.md:T01c2"; do
  tpl="${pair%%:*}"; tag="${pair##*:}"
  bash "$QWS/render.sh" "$QWS" "$QWS/$tpl" "$QWS/prompt-$tag.txt" "$QWS/vars-$tag.env" >/dev/null 2>&1
  check "renders $tpl" "0" "$?"
done
grep -q 'READ ONLY' "$QWS/prompt-T01.txt" && ok "the ticket prompt carries the read-only connector rule" \
  || no "the ticket prompt carries the read-only connector rule" "no READ ONLY line"
CP="$HERE/../../product-research/references/conductor-prompt.md"
printf 'NS_DIR=%s\n' "$HERE/.." > "$QWS/vars-CONDUCTOR.env"
bash "$QWS/render.sh" "$QWS" "$CP" "$QWS/prompt-CONDUCTOR.txt" "$QWS/vars-CONDUCTOR.env" >/dev/null 2>&1
check "product-research's conductor prompt renders from the same facts" "0" "$?"
NM="$HERE/../../night-marathon/references"
cat >> "$QWS/facts.env" <<ENV
FEATURE=Seat-based pricing table on the billing page
MARATHON_MODE=review
REPO_PATH=$QWS/repo-src
BASE=main
REPO_SNAPSHOT=$QWS/repo
REPO_SHA=8a2256f
BUILD_TEST=none
BUILD_ENV=default
SPEED=serial
BLITZ=0
MAX_PARALLEL=3
DEPTH=5
NS_DIR=$HERE/..
NM_DIR=$HERE/../../night-marathon
ENV
for pair in "conductor-prompt.md:NM-CONDUCTOR" "plan-synth-prompt.md:SYNTH" "build-prompt.md:NM-BUILD"; do
  tpl="${pair%%:*}"; tag="${pair##*:}"
  bash "$QWS/render.sh" "$QWS" "$NM/$tpl" "$QWS/prompt-$tag.txt" "$QWS/vars-SYNTH.env" >/dev/null 2>&1
  check "night-marathon's $tpl renders from the research facts" "0" "$?"
done
grep -q 'night-marathon picks: pricing-20261001' "$QWS/prompt-SYNTH.txt" \
  && ok "the plan prompt pins the picks header the conductor parses" \
  || no "the plan prompt pins the picks header the conductor parses" "header missing"
grep -q 'gpt-6-astra' "$QWS/prompt-SYNTH.txt" && grep -q '`effort`: `medium`' "$QWS/prompt-SYNTH.txt" \
  && ok "the plan prompt asks Codex gpt-6-astra at medium effort" \
  || no "the plan prompt asks Codex gpt-6-astra at medium effort" "model or effort missing"
grep -q 'does not start with `ready: yes`' "$QWS/prompt-SYNTH.txt" && grep -q 'Skipped - <codex-bridge is not connected' "$QWS/prompt-SYNTH.txt" \
  && ok "the plan prompt runs without Codex when the bridge is not connected" \
  || no "the plan prompt runs without Codex when the bridge is not connected" "no skip rule"
grep -q 'Ask again ONCE with the same arguments and no `model`' "$QWS/prompt-SYNTH.txt" \
  && ok "an account without gpt-6-astra falls back to its default Codex model, once" \
  || no "an account without gpt-6-astra falls back to its default Codex model, once" "no fallback rule"
grep -q 'Review the WHOLE plan, not only its decisions' "$QWS/prompt-SYNTH.txt" && grep -q 'Blind spots: <what the plan never considers at all' "$QWS/prompt-SYNTH.txt" \
  && ok "Codex reviews the whole plan and names its blind spots" \
  || no "Codex reviews the whole plan and names its blind spots" "whole-plan or blind-spot ask missing"
grep -q 'Never drop a confirmed blind spot silently' "$QWS/prompt-SYNTH.txt" \
  && ok "every confirmed blind spot is filed somewhere in the plan" \
  || no "every confirmed blind spot is filed somewhere in the plan" "no filing rule"
s3=$(grep -n '^## STEP 3 - A SECOND OPINION FROM CODEX' "$QWS/prompt-SYNTH.txt" | cut -d: -f1)
s4=$(grep -n '^## STEP 4 - DRAW THE UI' "$QWS/prompt-SYNTH.txt" | cut -d: -f1)
[ -n "$s3" ] && [ -n "$s4" ] && [ "$s3" -lt "$s4" ] \
  && ok "Codex reviews the plan before the mockups are drawn" \
  || no "Codex reviews the plan before the mockups are drawn" "STEP 3 at '$s3', STEP 4 at '$s4'"
rm -rf "$QWS"

echo
echo "== phase chain: one runner over the conductors, and a dead conductor comes back =="
# The night of 2026-10-02: the machina build conductor launched the platform build conductor
# with a bare `claude --bg`, saw it busy, and ended. The new conductor died 2.5 minutes later on
# "Connection lost mid-response", nothing watched it, and six hours went by. Each case below is
# a piece of the run-level runner that now owns that hop and that death.
PCW="$(mktemp -d)"
PBIN="$PCW/bin"; mkdir -p "$PBIN" "$PCW/runws" "$PCW/repo-a"
cp "$HERE/mock-claude.sh" "$PBIN/claude"; chmod +x "$PBIN/claude"
export MOCK_STATE="$PCW/mock"; mkdir -p "$MOCK_STATE"
: > "$MOCK_STATE/launches"; : > "$MOCK_STATE/stops"; : > "$MOCK_STATE/rms"
P="$PCW/phases"
PC() { PATH="$PBIN:$PATH" bash "$REF/phase-chain.sh" "$@" >/dev/null 2>&1; echo $?; }
pw() { PATH="$PBIN:$PATH" bash "$P/watch.sh" "$P" 0 0 --once >/dev/null 2>&1; }
prv() { PATH="$PBIN:$PATH" bash "$P/revive.sh" "$P" BUILD "$1" >/dev/null 2>&1; echo $?; }
nlaunch() { wc -l < "$MOCK_STATE/launches" | tr -d '[:space:]'; }
lastl() { tail -1 "$MOCK_STATE/launches"; }
agent() { printf '[{"sessionId":"%s","id":"%s","name":"%s","state":"working","status":"%s","pid":null,"startedAt":1}]' \
            "$1" "${1:0:8}" "$2" "$3" > "$MOCK_STATE/agents.json"; }
PROJ="$HOME/.claude/projects/ns-test-phasechain"
mkdir -p "$PROJ"

check "phase-chain init succeeds" "0" "$(PC init "$P" "$REF" pslug)"
[ -x "$P/phase-chain.sh" ] && ok "init copies phase-chain.sh, so a conductor can restart the runner" \
  || no "init copies phase-chain.sh, so a conductor can restart the runner" "absent from $P"
[ -f "$P/PHASE_CHAIN" ] && ok "init marks the workspace a phase chain" \
  || no "init marks the workspace a phase chain" "no PHASE_CHAIN marker"
check "add CONDUCTOR -> BUILD" "0" "$(PC add "$P" CONDUCTOR "$PCW/runws" BUILD)"
check "add BUILD, the last phase" "0" "$(PC add "$P" BUILD "$PCW/repo-a")"
check "add refuses a cwd that does not exist" "1" "$(PC add "$P" X "$PCW/nope")"
printf 'research conductor role\n' > "$P/prompt-CONDUCTOR.txt"
printf 'build conductor role\n'    > "$P/prompt-BUILD.txt"
grep -q 'os.setsid()' "$REF/runner.sh" && grep -q 'runner.sh" start' "$REF/phase-chain.sh" \
  && ok "the runner is detached into its own session, so no conductor's death takes it down" \
  || no "the runner is detached into its own session, so no conductor's death takes it down" "no setsid"
[ -x "$P/runner.sh" ] && ok "init copies runner.sh, which the phase runner starts through" \
  || no "init copies runner.sh, which the phase runner starts through" "absent from $P"
check "init without a window pins the default model's, so no conductor is measured against 200k by accident" \
  "1000000" "$(cat "$P/CONTEXT_WINDOW" 2>/dev/null)"
P2="$PCW/phases-1m"
PC init "$P2" "$REF" pslug 1000000 >/dev/null
check "init with a window pins it, so a 1M conductor is not read as 90% full" "1000000" \
      "$(cat "$P2/CONTEXT_WINDOW" 2>/dev/null)"

# --- the hop: a conductor writes DONE, the RUNNER starts the next phase in the next repo.
printf 'c0d0c0d0-0000-4000-8000-000000000001\n' > "$P/state/CONDUCTOR.session"
agent c0d0c0d0-0000-4000-8000-000000000001 ns-pslug-CONDUCTOR idle
printf 'DONE\n' > "$P/state/CONDUCTOR.status"
printf 'b1b1b1b1-0000-4000-8000-000000000001\n' > "$MOCK_STATE/next-sid"
pw
check "DONE on a conductor launches the next phase" "ns-pslug-BUILD" "$(lastl | cut -d' ' -f1)"
check "the next phase runs in its own cwd" "$PCW/repo-a" "$(lastl | cut -d' ' -f4)"
check "its session id is recorded for the runner" "b1b1b1b1-0000-4000-8000-000000000001" \
      "$(tr -d '[:space:]' < "$P/state/BUILD.session" 2>/dev/null)"
check "a conductor that handed on (DONE, next phase live) is removed - one row per run" "1" \
      "$(wc -l < "$MOCK_STATE/rms" | tr -d '[:space:]')"

# --- the incident: the new conductor dies on "Connection lost" and shows working/idle.
DEAD=d6d4bdb8-2007-42c6-a51b-6c432c131d06
cp "$FIX/connection-lost.jsonl" "$PROJ/$DEAD.jsonl"
printf '%s\n' "$DEAD" > "$P/state/BUILD.session"
agent "$DEAD" ns-pslug-BUILD idle
printf 'e2e2e2e2-0000-4000-8000-000000000001\n' > "$MOCK_STATE/next-sid"
pw
check "a conductor dead on a lost connection is RESUMED, not restarted" "ns-pslug-BUILD-r1 $DEAD" \
      "$(lastl | cut -d' ' -f1-2)"
check "the resumed conductor keeps the phase chain's settings" \
      'ns-pslug-BUILD-r1 {"remoteControlAtStartup":false,"model":"opus[1m]","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"30"}}' \
      "$(tail -1 "$MOCK_STATE/settings")"
check "the resume runs in the conductor's own cwd, where its transcript lives" "$PCW/repo-a" \
      "$(lastl | cut -d' ' -f4)"
check "the session file is repointed at the resumed session" "e2e2e2e2-0000-4000-8000-000000000001" \
      "$(tr -d '[:space:]' < "$P/state/BUILD.session")"
grep -q 'phase CONDUCTOR' "$MOCK_STATE/last-prompt" \
  && ok "the resumed conductor is sent back to its LOG.md, not told to commit a ticket" \
  || no "the resumed conductor is sent back to its LOG.md, not told to commit a ticket" "$(head -3 "$MOCK_STATE/last-prompt")"
grep -q "^resume api-error $DEAD" "$P/state/BUILD.revivals" 2>/dev/null \
  && ok "the revive is in the ledger the report reads" \
  || no "the revive is in the ledger the report reads" "no resume line in BUILD.revivals"
grep -q "STALLED BUILD .*class=transient connection-lost" "$P/state/EVENTS.log" \
  && ok "the death and its class are in EVENTS.log" \
  || no "the death and its class are in EVENTS.log" "no STALLED line"

# --- turn_ended: the transcript says whether the session closed its turn or stopped mid-turn.
te() { ( . "$REF/agents.sh"; turn_ended "$FIX/$1" ) && echo ended || echo mid-turn; }
check "turn_ended: a turn closed by the harness marker" "ended"    "$(te gate-wait.jsonl)"
check "turn_ended: stopped on a pending tool call"      "mid-turn" "$(te permission-prompt.jsonl)"
check "turn_ended: no marker after the last message"    "mid-turn" "$(te clean.jsonl)"

# --- transcript_last_write: a session waiting on its one deep-review agent is not idle.
TH2="$(mktemp -d)"; TSID=b2b2b2b2-0000-4000-8000-000000000002
mkdir -p "$TH2/.claude/projects/p/$TSID/subagents"
touch -t 202601010000 "$TH2/.claude/projects/p/$TSID.jsonl"
tlw() { ( HOME="$TH2"; . "$REF/agents.sh"; transcript_last_write "$TSID" ); }
check "transcript_last_write: the session's own file when it has no subagent" \
  "$(stat -f %m "$TH2/.claude/projects/p/$TSID.jsonl" 2>/dev/null || stat -c %Y "$TH2/.claude/projects/p/$TSID.jsonl")" "$(tlw)"
touch "$TH2/.claude/projects/p/$TSID/subagents/agent-a1.jsonl"
check "transcript_last_write: a subagent writing now makes the session active now" \
  "$(stat -f %m "$TH2/.claude/projects/p/$TSID/subagents/agent-a1.jsonl" 2>/dev/null || stat -c %Y "$TH2/.claude/projects/p/$TSID/subagents/agent-a1.jsonl")" "$(tlw)"
check "transcript_last_write: nothing for a session with no transcript" "" \
  "$( ( HOME="$TH2"; . "$REF/agents.sh"; transcript_last_write nobody ) )"

# --- a conductor that ended its own turn (review gate, Monitor wait, relay) is NOT dead.
WAIT=a1a1a1a1-0000-4000-8000-000000000001
cp "$FIX/gate-wait.jsonl" "$PROJ/$WAIT.jsonl"
printf '%s\n' "$WAIT" > "$P/state/BUILD.session"
agent "$WAIT" ns-pslug-BUILD idle
before="$(nlaunch)"; stops_before="$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
pw
check "the runner does not revive a waiting conductor" "$before" "$(nlaunch)"
grep -q "WAITING BUILD $WAIT" "$P/state/EVENTS.log" \
  && ok "it logs the wait once instead" || no "it logs the wait once instead" "no WAITING line"
check "revive.sh itself leaves a waiting conductor alone" "0" "$(prv ended-without-signal)"
check "no stop reached the waiting conductor" "$stops_before" "$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
check "and nothing was launched for it" "$before" "$(nlaunch)"

# --- the review gate, 2026-10-02: the conductor posted the plan link and ended its turn to wait
#     for the user's picks. The harness labels that `state:blocked`, the runner read it as a
#     permission prompt, and the conductor the user was answering was stopped and restarted.
agent_s() { printf '[{"sessionId":"%s","id":"%s","name":"%s","state":"%s","status":"%s","pid":null,"startedAt":1}]' \
              "$1" "${1:0:8}" "$2" "$3" "$4" > "$MOCK_STATE/agents.json"; }
rm -f "$P/state/.acted-BUILD"; : > "$P/state/.watch-seen"
agent_s "$WAIT" ns-pslug-BUILD blocked idle
before="$(nlaunch)"; stops_before="$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
pw
check "a conductor waiting at the review gate (blocked) is not revived" "$before" "$(nlaunch)"
check "and not stopped" "$stops_before" "$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
grep -q "WAITING BUILD $WAIT .*state blocked" "$P/state/EVENTS.log" \
  && ok "the gate wait is logged as WAITING, not STUCK" || no "the gate wait is logged as WAITING, not STUCK" \
     "$(grep "BUILD" "$P/state/EVENTS.log" | tail -2)"
check "revive.sh refuses a permission-prompt revive of a conductor whose turn closed" "0" "$(prv permission-prompt)"
check "no stop reached it from revive.sh either" "$stops_before" "$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"

# --- a conductor waiting on its Monitor reads `busy`. Silent for 30 minutes, turn closed: waiting.
rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD" "$P/state/BUILD.status"; : > "$P/state/.watch-seen"
printf '%s\n' "$WAIT" > "$P/state/BUILD.session"
python3 -c 'import os,sys,time; t=time.time()-1800; os.utime(sys.argv[1],(t,t))' "$PROJ/$WAIT.jsonl"
agent_s "$WAIT" ns-pslug-BUILD working busy
before="$(nlaunch)"
pw
check "a conductor waiting on its Monitor (busy, turn closed) is not revived" "$before" "$(nlaunch)"
check "revive.sh leaves it alone too" "0" "$(prv idle)"
check "nothing was launched for it" "$before" "$(nlaunch)"

# --- a REAL permission prompt stops mid-turn, and that conductor still gets revived.
PERM=f0f0f0f0-0000-4000-8000-000000000001
cp "$FIX/permission-prompt.jsonl" "$PROJ/$PERM.jsonl"
printf '%s\n' "$PERM" > "$P/state/BUILD.session"
rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD"; : > "$P/state/.watch-seen"
agent_s "$PERM" ns-pslug-BUILD blocked idle
pw
check "a conductor stuck on a real permission prompt is still resumed" "ns-pslug-BUILD-r1 $PERM" \
      "$(lastl | cut -d' ' -f1-2)"

# --- `blocked` after an API error is NOT a permission prompt. On 2026-12-12 a DNS outage read
#     `blocked`, was logged STUCK permission-prompt, and spent FIX-FINAL's resume and restart rungs.
DNS=f0f0f0f0-0000-4000-8000-000000000002
cp "$FIX/dns-unreachable.jsonl" "$PROJ/$DNS.jsonl"
printf '%s\n' "$DNS" > "$P/state/BUILD.session"
rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD"; : > "$P/state/.watch-seen"
agent_s "$DNS" ns-pslug-BUILD blocked idle
pw
grep -q "STUCK BUILD api-error class=transient dns $DNS" "$P/state/EVENTS.log" \
  && ok "a blocked session that died of ENOTFOUND is classed api-error, not permission-prompt" \
  || no "a blocked session that died of ENOTFOUND is classed api-error, not permission-prompt" \
     "$(grep "BUILD" "$P/state/EVENTS.log" | tail -2)"
check "and it is resumed" "ns-pslug-BUILD-r1 $DNS" "$(lastl | cut -d' ' -f1-2)"

# --- `blocked` after the laptop slept is its own cause, with its own resume key. On 2026-12-13
#     four sleeps on battery read as permission prompts and abandoned T03 twice.
SLP=f0f0f0f0-0000-4000-8000-000000000003
cp "$FIX/host-sleep.jsonl" "$PROJ/$SLP.jsonl"
printf '%s\n' "$SLP" > "$P/state/BUILD.session"
rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD"; : > "$P/state/.watch-seen"
agent_s "$SLP" ns-pslug-BUILD blocked idle
pw
grep -q "STUCK BUILD host-sleep class=transient host-sleep $SLP" "$P/state/EVENTS.log" \
  && ok "a blocked session that died of a laptop sleep is classed host-sleep" \
  || no "a blocked session that died of a laptop sleep is classed host-sleep" \
     "$(grep "BUILD" "$P/state/EVENTS.log" | tail -2)"
grep -q "^resume-sleep host-sleep $SLP" "$P/state/BUILD.revivals" \
  && ok "and its resume is booked on resume-sleep, not on the ladder" \
  || no "and its resume is booked on resume-sleep, not on the ladder" "$(cat "$P/state/BUILD.revivals" 2>/dev/null)"
printf '%s\n' "$WAIT" > "$P/state/BUILD.session"

# --- busy, silent for 30 minutes, no error, turn never closed: a call that hung. That one IS dead.
rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD"
cp "$FIX/clean.jsonl" "$PROJ/$WAIT.jsonl"
python3 -c 'import os,sys,time; t=time.time()-1800; os.utime(sys.argv[1],(t,t))' "$PROJ/$WAIT.jsonl"
agent "$WAIT" ns-pslug-BUILD busy
check "a hung conductor is revived" "0" "$(prv idle)"
check "by a resume" "ns-pslug-BUILD-r1 $WAIT" "$(lastl | cut -d' ' -f1-2)"

# --- resume budget spent: restart on the role prompt, told to resume from its LOG.md.
printf '%s\n' "$DEAD" > "$P/state/BUILD.session"
agent "$DEAD" ns-pslug-BUILD idle
printf 'resume api-error a b\nresume api-error b c\n' > "$P/state/BUILD.revivals"
check "past the resume budget the conductor is restarted" "0" "$(prv api-error)"
check "the restart is a fresh session on the phase name, in its cwd" "ns-pslug-BUILD none" \
      "$(lastl | cut -d' ' -f1-2)"
grep -q '^## RESUME - the earlier conductor session died' "$P/prompt-BUILD.txt" \
  && ok "the restarted conductor is told to resume at the step its LOG.md names" \
  || no "the restarted conductor is told to resume at the step its LOG.md names" "no RESUME block"

# --- machina-api, 2026-10-02: will anything wake a conductor whose turn is closed?
# Stand-in session processes. The harness runs every tool command (Monitor scripts, background
# Bash) as a direct child of the session's process, through its shell snapshot, so an "armed"
# stand-in has a child whose command line carries `shell-snapshots`. A "bare" one has a child too,
# but not a tool: MCP servers and the status line are children of a real session as well.
# `sleep 317` marks every process this section starts, so the cleanup below finds all of them.
fake_session() {
  if [ "$1" = armed ]; then
    bash -c '/bin/sh -c "sleep 317; : shell-snapshots" & wait' >/dev/null 2>&1 &
  else
    bash -c 'sleep 317 & wait' >/dev/null 2>&1 &
  fi
  FAKE_PID=$!
}
agent_p() { printf '[{"sessionId":"%s","id":"%s","name":"%s","state":"%s","status":"%s","pid":%s,"startedAt":1}]' \
              "$1" "${1:0:8}" "$2" "$3" "$4" "$5" > "$MOCK_STATE/agents.json"; }
na() { ( PATH="$PBIN:$PATH"; . "$P/agents.sh"; nothing_armed "$1" ) && echo nothing || echo armed; }
ago() { python3 -c 'import os,sys,time; t=time.time()-60*int(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$PROJ/$1.jsonl" "$2"; }
reset_build() {
  rm -f "$P/state/BUILD.revivals" "$P/state/.acted-BUILD" "$P/state/BUILD.status" \
        "$P/state/BUILD.summary" "$P/state/BUILD.waiting-on-user"
  : > "$P/state/.watch-seen"
  printf '%s\n' "$1" > "$P/state/BUILD.session"
}

U=0a0a0a0a-0000-4000-8000-000000000001
fake_session armed; ARMED=$FAKE_PID
fake_session bare;  BARE=$FAKE_PID
sleep 1
agent_p "$U" ns-pslug-BUILD working busy "$ARMED"
check "nothing_armed: a Monitor or background command is running" "armed" "$(na "$U")"
agent_p "$U" ns-pslug-BUILD working busy "$BARE"
check "nothing_armed: only non-tool children (MCP servers, status line)" "nothing" "$(na "$U")"
agent_p "$U" ns-pslug-BUILD working busy null
check "nothing_armed: no pid to look at counts as armed - never revive on a guess" "armed" "$(na "$U")"

# The marker: a review-mode conductor at the gate waits on a person, for hours if need be.
cp "$FIX/gate-wait.jsonl" "$PROJ/$U.jsonl"; ago "$U" 40
reset_build "$U"; : > "$P/state/BUILD.waiting-on-user"
agent_p "$U" ns-pslug-BUILD blocked idle "$BARE"
before="$(nlaunch)"
pw
check "a conductor at the review gate (marker set) is not revived after 40m" "$before" "$(nlaunch)"
grep -q "WAITING BUILD $U" "$P/state/EVENTS.log" \
  && ok "the gate wait is logged as WAITING" || no "the gate wait is logged as WAITING" "no WAITING line"

# Armed: its Monitor will wake it. Left alone however long the turn has been closed.
reset_build "$U"
agent_p "$U" ns-pslug-BUILD working busy "$ARMED"
pw
check "a conductor with its Monitor armed is not revived after 40m" "$before" "$(nlaunch)"

# Unarmed: turn closed 40m ago, no tool running, no marker. Nothing will ever wake it.
reset_build "$U"
agent_p "$U" ns-pslug-BUILD working busy "$BARE"
printf '0b0b0b0b-0000-4000-8000-000000000001\n' > "$MOCK_STATE/next-sid"
pw
check "an UNARMED conductor (closed 40m, nothing to wake it) is resumed" "ns-pslug-BUILD-r1 $U" \
      "$(lastl | cut -d' ' -f1-2)"
grep -q "UNARMED BUILD $U" "$P/state/EVENTS.log" \
  && ok "it is logged as UNARMED" || no "it is logged as UNARMED" "$(grep BUILD "$P/state/EVENTS.log" | tail -2)"
grep -q 'nothing armed to wake you' "$MOCK_STATE/last-prompt" \
  && ok "the resume tells it to re-arm" || no "the resume tells it to re-arm" "$(head -3 "$MOCK_STATE/last-prompt")"
grep -q "^resume unarmed $U .* at=[0-9]" "$P/state/BUILD.revivals" \
  && ok "the rung is in the ledger with its time" || no "the rung is in the ledger with its time" \
     "$(cat "$P/state/BUILD.revivals" 2>/dev/null)"

# Only 30 minutes closed: inside the Monitor's cap, so its expiry may still be on the way.
reset_build "$U"; ago "$U" 30
fake_session bare; BARE=$FAKE_PID; sleep 1
agent_p "$U" ns-pslug-BUILD working busy "$BARE"
before="$(nlaunch)"
pw
check "a closed turn inside the 30-minute Monitor cap is still a wait" "$before" "$(nlaunch)"

# revive.sh checks again: a conductor that re-armed since the watcher looked is waiting.
reset_build "$U"; ago "$U" 40
agent_p "$U" ns-pslug-BUILD working busy "$ARMED"
check "revive.sh refuses an unarmed revive of a conductor that has re-armed" "0" "$(prv unarmed)"
check "and launches nothing" "$before" "$(nlaunch)"

# --- studio-box-save-vibe-bundles, 2026-12-19: a session mid-turn under its own 30-minute Monitor
#     (letting a cloud box idle to sleep) was revived as STALLED at 26m. Inside the Monitor's cap an
#     armed session is waiting; past it, the stall rule applies again.
cp "$FIX/clean.jsonl" "$PROJ/$U.jsonl"; ago "$U" 26
reset_build "$U"
agent_p "$U" ns-pslug-BUILD working busy "$ARMED"
before="$(nlaunch)"
pw
check "a mid-turn session under an armed Monitor at 26m is not revived" "$before" "$(nlaunch)"
grep -q "WAITING BUILD $U - idle-26m under an armed" "$P/state/EVENTS.log" \
  && ok "the armed wait is logged as WAITING" || no "the armed wait is logged as WAITING" "$(grep BUILD "$P/state/EVENTS.log" | tail -2)"
check "tool_armed: no pid is not armed" "no" "$( ( PATH="$PBIN:$PATH"; . "$P/agents.sh"; agent_p "$U" ns-pslug-BUILD working busy null; tool_armed "$U" ) && echo yes || echo no)"

# --- out of rungs: the abandon writes the status and stops nothing. On 2026-10-02 the abandon
#     stopped a healthy BUILD conductor, and the sprint runner under its Monitor died with it.
H=0c0c0c0c-0000-4000-8000-000000000001
cp "$FIX/clean.jsonl" "$PROJ/$H.jsonl"; ago "$H" 30
reset_build "$H"
fake_session bare; LIVE=$FAKE_PID; sleep 1
agent_p "$H" ns-pslug-BUILD working busy "$LIVE"
now="$(date +%s)"
printf 'resume idle a b at=%s\nrestart idle b - at=%s\n' "$now" "$now" > "$P/state/BUILD.revivals"
stops_before="$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
check "a conductor out of rungs is abandoned" "0" "$(prv idle)"
case "$(head -1 "$P/state/BUILD.status" 2>/dev/null)" in
  "BLOCKED: ABANDONED after 2 revive attempts in 60m"*"left running"*) ok "the status says it was left running" ;;
  *) no "the status says it was left running" "$(head -1 "$P/state/BUILD.status" 2>/dev/null)" ;;
esac
check "no stop reached the abandoned conductor" "$stops_before" "$(wc -l < "$MOCK_STATE/stops" | tr -d '[:space:]')"
kill -0 "$LIVE" 2>/dev/null && ok "its process is still alive" || no "its process is still alive" "pid $LIVE is gone"

# --- the ladder is per incident: rungs older than 60 minutes do not count for a conductor.
reset_build "$H"
old=$(( $(date +%s) - 7200 ))
printf 'resume idle a b at=%s\nrestart idle b - at=%s\n' "$old" "$old" > "$P/state/BUILD.revivals"
check "two rungs two hours ago leave the ladder whole" "0" "$(prv idle)"
check "so the conductor is resumed, not abandoned" "ns-pslug-BUILD-r3 $H" "$(lastl | cut -d' ' -f1-2)"
kill -0 "$LIVE" 2>/dev/null && no "the resume stopped the old process first" "pid $LIVE still alive" \
  || ok "the resume stopped the old process first"

# Rows from before the time field have no time, so they still count.
reset_build "$H"
agent "$H" ns-pslug-BUILD busy
printf 'resume idle a b\nrestart idle b -\n' > "$P/state/BUILD.revivals"
prv idle >/dev/null
case "$(head -1 "$P/state/BUILD.status" 2>/dev/null)" in
  "BLOCKED: ABANDONED"*) ok "rungs with no time still count" ;;
  *) no "rungs with no time still count" "$(head -1 "$P/state/BUILD.status" 2>/dev/null)" ;;
esac

# --- a refusal is not a rung. 13 of these in the ledger made the second rung "attempt 15".
reset_build "$H"
cp "$FIX/clean.jsonl" "$PROJ/$H.jsonl"
agent "$H" ns-pslug-BUILD busy
check "a session still working is refused" "1" "$(prv idle)"
rows="$(cat "$P/state/BUILD.revivals" 2>/dev/null | wc -l | tr -d '[:space:]')"
check "and the refusal writes no ledger row" "0" "$rows"

# --- a refusal is not an action either: no cooldown, so the next sweep retries at once.
# The pid is a stand-in, never $$: a revive that gets through stops it.
FRESH=abababab-0000-4000-8000-000000000001
sleep 318 & FPID=$!
reset_build "$FRESH"
rm -f "$P/state/.acted-BUILD"; : > "$P/state/.watch-seen"
# A tool call after the error: classify-error.sh still names the error, revive.sh sees it working.
cp "$FIX/connection-lost.jsonl" "$PROJ/$FRESH.jsonl"
echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{}}]}}' >> "$PROJ/$FRESH.jsonl"
printf '[{"sessionId":"%s","id":"abababab","name":"ns-pslug-BUILD","state":"blocked","status":"idle","pid":%s,"startedAt":1}]' \
  "$FRESH" "$FPID" > "$MOCK_STATE/agents.json"
pw
grep -q "revive(BUILD,.*rc=1 .*is still WORKING ($FRESH" "$P/state/EVENTS.log" \
  && ok "a session working again after a lost connection is refused" || no "a session working again after a lost connection is refused" \
     "$(tail -3 "$P/state/EVENTS.log")"
check "and the refusal starts no cooldown" "no" "$([ -f "$P/state/.acted-BUILD" ] && echo yes || echo no)"

kill "$FPID" 2>/dev/null
pkill -f 'sleep 317' 2>/dev/null
printf '%s\n' "$WAIT" > "$P/state/BUILD.session"

# --- the marathon prompts hand the hop to the runner; no conductor launches the next by hand.
NMR="$HERE/../../night-marathon/references"
if grep -n 'claude --bg -n' "$NMR/conductor-prompt.md" "$NMR/build-prompt.md" >/dev/null; then
  no "no marathon conductor launches its successor with a bare claude --bg" \
     "$(grep -n 'claude --bg -n' "$NMR/conductor-prompt.md" "$NMR/build-prompt.md")"
else
  ok "no marathon conductor launches its successor with a bare claude --bg"
fi
for f in conductor-prompt.md build-prompt.md; do
  grep -q 'phases/state/' "$NMR/$f" \
    && ok "$f writes its session and status into the phase chain" \
    || no "$f writes its session and status into the phase chain" "no phases/state/ path"
done

unset MOCK_STATE
rm -rf "$PCW" "$PROJ"

echo
echo "== runner.sh: the runner lives on its own, the conductor only listens =="
# machina-api, 2026-10-02: the build runner ran as the conductor's Monitor command, so it died at
# every 30-minute Monitor expiry and with the conductor. When the conductor was stopped at 14:53Z,
# FIX-C2 lost its connection three minutes later and nothing resumed it for four hours.
RN="$(mktemp -d)"; mkdir -p "$RN/state"
cp "$REF/runner.sh" "$RN/"
rn() { FOLLOW_POLL=1 bash "$RN/runner.sh" "$@"; }
# A stand-in runner: two lines a few seconds apart, then the end of the sprint.
cat > "$RN/watch.sh" <<'W'
#!/usr/bin/env bash
echo "L1 first"
sleep 3
echo "L2 second"
sleep 1
echo "SWEEP 0 tags= all-sessions-terminal (quiet for 3 sweeps)"
W
# wait_for PID SECONDS -> the exit code, or 124 if it was still running and was killed
wait_for() {
  local i
  for i in $(seq 1 $(( $2 * 4 ))); do
    kill -0 "$1" 2>/dev/null || { wait "$1"; return $?; }
    sleep 0.25
  done
  kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; return 124
}

out="$(rn start "$RN" 7 9)"
case "$out" in "runner: running"*) ok "start brings the runner up" ;; *) no "start brings the runner up" "$out" ;; esac
RPID="$(tr -d '[:space:]' < "$RN/state/runner.pid")"
check "the runner is in its own process session" "own" \
  "$(python3 -c 'import os,sys; print("own" if os.getsid(int(sys.argv[1])) != os.getsid(0) else "shared")' "$RPID" 2>/dev/null)"
case "$(rn start "$RN")" in *"already running"*) ok "a second start starts no second runner" ;; *) no "a second start starts no second runner" "" ;; esac
check "status says running" "0" "$(rn status "$RN" >/dev/null; echo $?)"

# A follower killed after the first line, the way the harness kills a Monitor at its cap.
FOLLOW_POLL=1 bash "$RN/runner.sh" follow "$RN" > "$RN/f1.out" 2>&1 &
F1=$!
sleep 1.5
kill "$F1" 2>/dev/null; wait "$F1" 2>/dev/null
grep -q '^L1 first$' "$RN/f1.out" && ok "the follower prints what the runner said" \
  || no "the follower prints what the runner said" "$(cat "$RN/f1.out")"
check "killing the follower leaves the runner running" "0" "$(rn status "$RN" >/dev/null; echo $?)"

# The next follower - a re-armed Monitor, or a relayed conductor's - picks up where it stopped.
FOLLOW_POLL=1 bash "$RN/runner.sh" follow "$RN" > "$RN/f2.out" 2>&1 &
F2=$!
wait_for "$F2" 15; rc=$?
check "the follower exits when the runner ends the sprint" "0" "$rc"
grep -q '^L1 first$' "$RN/f2.out" && no "a re-armed follower repeats no line" "L1 printed twice" \
  || ok "a re-armed follower repeats no line"
grep -q '^L2 second$' "$RN/f2.out" && grep -q '^SWEEP 0 ' "$RN/f2.out" \
  && ok "and loses no line" || no "and loses no line" "$(cat "$RN/f2.out")"
FOLLOW_POLL=1 bash "$RN/runner.sh" follow "$RN" > "$RN/f3.out" 2>&1 &
F3=$!
wait_for "$F3" 5; rc=$?
check "a follower armed after SWEEP 0 exits at once" "0" "$rc"
check "and restarts no runner the sprint ended on purpose" "1" "$(rn status "$RN" >/dev/null; echo $?)"

# A runner killed mid-run (no SWEEP 0) is started again, with the timings it had.
cat > "$RN/watch.sh" <<'W'
#!/usr/bin/env bash
echo "UP $*"
while true; do sleep 1; done
W
rn start "$RN" 7 9 >/dev/null
OLD="$(tr -d '[:space:]' < "$RN/state/runner.pid")"
sleep 0.5
kill "$OLD"; sleep 0.5
FOLLOW_POLL=1 bash "$RN/runner.sh" follow "$RN" > "$RN/f4.out" 2>&1 &
F4=$!
sleep 3
kill "$F4" 2>/dev/null; wait "$F4" 2>/dev/null
grep -q '^RUNNER-RESTARTED' "$RN/f4.out" && ok "a runner that died mid-run is restarted, and says so once" \
  || no "a runner that died mid-run is restarted, and says so once" "$(cat "$RN/f4.out")"
NEW="$(tr -d '[:space:]' < "$RN/state/runner.pid")"
[ "$NEW" != "$OLD" ] && kill -0 "$NEW" 2>/dev/null && ok "the new runner is alive" \
  || no "the new runner is alive" "old=$OLD new=$NEW"
case "$(ps -o command= -p "$NEW" 2>/dev/null)" in
  *"watch.sh $RN 7 9"*) ok "with the poll and stall it was started with" ;;
  *) no "with the poll and stall it was started with" "$(ps -o command= -p "$NEW" 2>/dev/null)" ;;
esac

# Three restarts inside 30 minutes is a crash loop: say so and stop, do not spin.
kill "$NEW" 2>/dev/null; sleep 0.5
now="$(date +%s)"; printf '%s\n%s\n%s\n' "$now" "$now" "$now" > "$RN/state/.runner-restarts"
FOLLOW_POLL=1 bash "$RN/runner.sh" follow "$RN" > "$RN/f5.out" 2>&1 &
F5=$!
wait_for "$F5" 5; rc=$?
check "a runner that keeps dying ends the follower with exit 1" "1" "$rc"
grep -q '^RUNNER-DOWN' "$RN/f5.out" && ok "and says RUNNER-DOWN" || no "and says RUNNER-DOWN" "$(cat "$RN/f5.out")"
pkill -f "$RN/watch.sh" 2>/dev/null
rm -rf "$RN"

echo
echo "== a runner whose cwd is deleted: unknown is not dead, and one tag keeps one session =="
# The night of 2026-10-04 (machina-stage-c-production). The runner was started from the
# conductor's shell folder, inputs/stage-c-spec/issues. A peer re-copied the spec with `rm -rf` +
# `cp -R` at 07:26, and from then on every `claude` call the runner made failed with "The current
# working directory was deleted". agents_json turned that into `[]`, so a working session was
# called DIED, its stop was a no-op, the resume forked a copy, the id did not resolve, the restart
# added a third session, and DUP saw nothing. It happened on T02, T03 and T04.
DC="$(mktemp -d)"
DBIN="$DC/bin"; mkdir -p "$DBIN" "$DC/wt" "$DC/home/.claude/projects/p"
cp "$HERE/mock-claude.sh" "$DBIN/claude"; chmod +x "$DBIN/claude"
D="$DC/ws"
DSID=c5081c1b-cf5a-4f08-8347-a74c6dd5bf0e
DT="$DC/home/.claude/projects/p/$DSID.jsonl"
dreset() {
  rm -rf "$D" "$DC/mock"; mkdir -p "$D/state" "$DC/mock"
  for f in agents.sh repos.sh watch.sh revive.sh launch.sh advance.sh close.sh classify-error.sh context-used.sh; do
    cp "$REF/$f" "$D/"
  done
  echo dslug > "$D/SLUG"; echo "$DC/wt" > "$D/WORKTREE"; echo auto > "$D/PERMISSION_MODE"
  echo "do ticket T02" > "$D/prompt-T02.txt"
  echo "$DSID" > "$D/state/T02.session"; mkdir "$D/state/claim-T02"
  : > "$DC/mock/launches"; : > "$DC/mock/stops"
  printf '%s\n' 11111111-0000-4000-8000-000000000001 > "$DC/mock/next-sid"
  echo '{"type":"user","message":{"content":"go"}}' > "$DT"
}
drow() { printf '[{"sessionId":"%s","id":"%s","name":"ns-dslug-T02","state":"%s","status":"%s","pid":%s,"startedAt":1}]' \
           "$DSID" "${DSID:0:8}" "$1" "$2" "$3" > "$DC/mock/agents.json"; }
denv() { MOCK_STATE="$DC/mock" HOME="$DC/home" PATH="$DBIN:$PATH" "$@"; }
dlaunches() { wc -l < "$DC/mock/launches" | tr -d '[:space:]'; }
# One runner process with 1-second polls, as on the night: watch.sh empties its seen-file at
# start, so two `--once` runs never get past the grace poll. Stops once a revive ran, or after $1 s.
drunner() {
  # Not through denv: `func &` forks a subshell, and killing that leaves watch.sh running.
  MOCK_STATE="$DC/mock" HOME="$DC/home" PATH="$DBIN:$PATH" bash "$D/watch.sh" "$D" 1 25 >/dev/null 2>&1 &
  local w=$! i=0
  while [ "$i" -lt "$1" ]; do
    grep -qE '^[0-9TZ:-]+ revive\(' "$D/state/EVENTS.log" 2>/dev/null && break
    sleep 1; i=$((i + 1))
  done
  kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
}
# A live session: a real process, a `working busy` row, and a transcript touched every second.
sleep 600 & DPID=$!
( while kill -0 "$DPID" 2>/dev/null; do touch "$DT" 2>/dev/null; sleep 1; done ) & DTOUCH=$!

dreset; drow working busy "$DPID"
mkdir "$DC/gone"
( cd "$DC/gone" && rmdir "$DC/gone" && drunner 12 )
check "a runner started in a since-deleted folder launches nothing on top of a live session" "0" "$(dlaunches)"
grep -q "DIED T02" "$D/state/EVENTS.log" 2>/dev/null \
  && no "it does not call the live session DIED" "$(grep DIED "$D/state/EVENTS.log")" \
  || ok "it does not call the live session DIED"
check "the session file still names the live session" "$DSID" "$(cat "$D/state/T02.session")"
kill -0 "$DPID" 2>/dev/null && ok "the live session's process was not stopped" \
  || no "the live session's process was not stopped" "it was killed"

dreset; drow working busy "$DPID"; echo 1 > "$DC/mock/agents-fail"
( cd "$DC/wt" && drunner 6 )
check "an agent list that cannot be read revives nothing" "0" "$(dlaunches)"
grep -q "EMIT AGENTS-UNREADABLE" "$D/state/EVENTS.log" \
  && ok "and says AGENTS-UNREADABLE once it has failed three sweeps" \
  || no "and says AGENTS-UNREADABLE once it has failed three sweeps" "$(tail -3 "$D/state/EVENTS.log")"
( . "$D/agents.sh"; denv agents_json >/dev/null 2>&1 ) \
  && no "agents_json returns non-zero when the CLI fails" "it returned 0" \
  || ok "agents_json returns non-zero when the CLI fails"
rm -f "$DC/mock/agents-fail"

# A live process whose row reads `idle` between model calls, transcript still growing. The old
# guard looked at the transcript only when the harness said `busy`, so this was stopped and forked.
dreset; drow working idle "$DPID"; sleep 1
rc="$(cd "$DC/wt" && denv bash "$D/revive.sh" "$D" T02 idle >/dev/null 2>&1; echo $?)"
check "revive.sh refuses a live session whose transcript is still growing, whatever its status" "1" "$rc"
check "and launches nothing" "0" "$(dlaunches)"

# The night of 2026-12-24: a dropped connection leaves a live pid and a fresh file, and the first
# revive was refused as "still WORKING". The bookkeeping row after the error is what the harness
# really writes. Asked of session_is_active itself: a whole revive would go on to stop $DPID.
DERR='{"type":"assistant","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"API Error: Connection lost mid-response"}]}}'
DTOOL='{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{}}]}}'
sed -n '/^harness_status()/,/^}/p; /^GROWING_MIN=/p; /^session_is_active()/,/^}/p' "$REF/revive.sh" > "$DC/active.sh"
dactive() { ( . "$D/agents.sh"; WT="$DC/wt"; ACTIVE_STALL_MIN=20; . "$DC/active.sh"; denv session_is_active "$DSID" ) && echo working || echo dead; }
dreset; drow working idle "$DPID"; printf '%s\n' "$DERR" '{"type":"last-prompt"}' >> "$DT"
check "a live session whose last message is an API error is not working, however fresh its file" "dead" "$(dactive)"
drow working busy "$DPID"
check "the same session reading busy is left alone" "working" "$(dactive)"
drow working idle "$DPID"; mkdir -p "${DT%.jsonl}/subagents"; : > "${DT%.jsonl}/subagents/agent-a.jsonl"
check "and so is one with a subagent still writing" "working" "$(dactive)"
rm -rf "${DT%.jsonl}"; printf '%s\n' "$DTOOL" >> "$DT"
check "a tool call after the error means it recovered by itself" "working" "$(dactive)"

# The harness says it in words when a resume finds the session still running.
dreset; drow working idle null; echo 1 > "$DC/mock/fork-note"
python3 -c 'import os,sys,time; t=time.time()-900; os.utime(sys.argv[1],(t,t))' "$DT"
kill "$DTOUCH" 2>/dev/null
rc="$(cd "$DC/wt" && denv bash "$D/revive.sh" "$D" T02 ended-without-signal >/dev/null 2>&1; echo $?)"
check "a resume that forked a live session spends no rung and does not restart" "1" "$rc"
check "exactly one launch (the copy), no restart on top of it" "1" "$(dlaunches)"
grep -q '^stop 11111111$' "$DC/mock/stops" && ok "the copy is stopped by its short id" \
  || no "the copy is stopped by its short id" "$(cat "$DC/mock/stops")"
check "the original stays in the session file" "$DSID" "$(cat "$D/state/T02.session")"
grep -q '^forked-stopped ' "$D/state/T02.revivals" && ok "the ledger says forked-stopped" \
  || no "the ledger says forked-stopped" "$(cat "$D/state/T02.revivals" 2>/dev/null)"
rm -f "$DC/mock/fork-note"

# A resume that started (rc=0) but whose id does not resolve must not fall through to a restart.
dreset; drow working idle null; echo 0 > "$DC/mock/register"
python3 -c 'import os,sys,time; t=time.time()-900; os.utime(sys.argv[1],(t,t))' "$DT"
printf '[]' > "$DC/mock/agents.json"
(cd "$DC/wt" && denv bash "$D/revive.sh" "$D" T02 ended-without-signal >/dev/null 2>&1)
check "a started resume is never followed by a restart" "1" "$(dlaunches)"
check "it is tracked by the short id its banner printed" "11111111" "$(cat "$D/state/T02.session")"

# launch.sh: a new session the list does not show yet is still tracked, by its banner.
dreset; rm -rf "$D/state/claim-T02" "$D/state/T02.session"; echo 0 > "$DC/mock/register"
printf '[]' > "$DC/mock/agents.json"
(cd "$DC/wt" && denv bash "$D/launch.sh" "$D" T02 >/dev/null 2>&1)
check "launch.sh falls back to the banner's short id, not 'unresolved'" "11111111" "$(cat "$D/state/T02.session")"
rm -f "$DC/mock/register"

# DUP is checked on a tag that already wrote DONE: T02 had three live sessions when its DONE landed.
dreset; echo DONE > "$D/state/T02.status"; : > "$D/state/.advanced-T02"; : > "$D/state/.closed-T02"
printf '[{"sessionId":"%s","id":"c5081c1b","name":"ns-dslug-T02","state":"working","status":"busy","pid":%s,"startedAt":1},{"sessionId":"8afc87c2-0000-4000-8000-000000000001","id":"8afc87c2","name":"ns-dslug-T02-r1","state":"working","status":"busy","pid":%s,"startedAt":2}]' \
  "$DSID" "$DPID" "$DPID" > "$DC/mock/agents.json"
(cd "$DC/wt" && denv bash "$D/watch.sh" "$D" 0 25 --once >/dev/null 2>&1)
grep -q "EMIT DUP T02 8afc87c2 c5081c1b" "$D/state/EVENTS.log" \
  && ok "DUP fires on a tag with a status when two sessions are live" \
  || no "DUP fires on a tag with a status when two sessions are live" "$(grep -c DUP "$D/state/EVENTS.log")"

grep -q 'cd "$WS"' "$REF/runner.sh" && ok "runner.sh starts the runner from the workspace, not the caller's cwd" \
  || no "runner.sh starts the runner from the workspace, not the caller's cwd" "no cd"
kill "$DPID" "$DTOUCH" 2>/dev/null; wait "$DPID" "$DTOUCH" 2>/dev/null
pkill -f "$D/watch.sh" 2>/dev/null
rm -rf "$DC"

echo
echo "== the docs arm a follower, never the runner itself =="
SK="$HERE/../SKILL.md"
NMD="$HERE/../../night-marathon"
grep -q 'persistent: true' "$SK" && no "SKILL.md no longer promises a persistent Monitor" "the harness caps every Monitor at 30m" \
  || ok "SKILL.md no longer promises a persistent Monitor"
bad="$(grep -n -E 'Monitor[^.|]*`?(bash )?<WS>/watch\.sh|watch\.sh[^.|]*under (a|the) (persistent )?`?Monitor' \
        "$SK" "$REF"/*.md "$NMD"/references/*.md "$HERE/../../product-research/references/"*.md 2>/dev/null)"
[ -z "$bad" ] && ok "no doc tells a conductor to run watch.sh under its Monitor" \
  || no "no doc tells a conductor to run watch.sh under its Monitor" "$bad"
for f in "$SK" "$REF/research-mode.md" "$NMD/references/build-prompt.md" \
         "$HERE/../../product-research/references/conductor-prompt.md"; do
  label="$(basename "$(cd "$(dirname "$f")" && pwd)")/$(basename "$f")"
  grep -q 'runner.sh follow' "$f" && ok "$label arms the follower" || no "$label arms the follower" "no runner.sh follow"
done
# Quoted: the zsh smoke test above runs this line as written.
for k in MODEL CONTEXT_WINDOW AUTOCOMPACT_PCT WARN_AT_USED RELAY_AT_USED CEILING_USED; do
  grep -q "\"$k=<$k>\"" "$NMD/SKILL.md" \
    && ok "night-marathon passes $k to the phase chain, quoted" \
    || no "night-marathon passes $k to the phase chain, quoted" "no \"$k=<$k>\" in the kickoff"
  # The build conductor starts its own sprint; it carries the run's facts into that facts.env.
  grep -q "$k=<$k>" "$NMD/references/build-prompt.md" \
    && ok "the build conductor writes $k into the build sprint's facts.env" \
    || no "the build conductor writes $k into the build sprint's facts.env" "absent from build-prompt.md"
done
# A conductor relays through /next-prompt, which launched a bare `claude --bg`: every relay doc now
# hands it the workspace's settings, and next-prompt passes them through.
for f in "$HERE/../SKILL.md" "$REF/plan-template.md" "$REF/research-plan-template.md" "$NMD/references/conductor-prompt.md" \
         "$NMD/references/build-prompt.md" "$HERE/../../product-research/references/conductor-prompt.md"; do
  label="$(basename "$(cd "$(dirname "$f")" && pwd)")/$(basename "$f")"
  grep -q 'agents.sh settings' "$f" && grep -q -- '--settings' "$f" \
    && ok "$label relays its conductor with the workspace settings" \
    || no "$label relays its conductor with the workspace settings" "no agents.sh settings / --settings"
done
grep -q -- "--settings '<JSON>'" "$HERE/../../next-prompt/SKILL.md" \
  && ok "next-prompt passes a --settings JSON through" || no "next-prompt passes a --settings JSON through" "absent"
grep -q "<<'SETTINGS'" "$HERE/../../next-prompt/SKILL.md" \
  && ok "next-prompt takes the JSON through a quoted heredoc, so a quote in it cannot end a shell string" \
  || no "next-prompt takes the JSON through a quoted heredoc, so a quote in it cannot end a shell string" "absent"
# Every skill's frontmatter is YAML a loader can read. An unquoted `[a] [b]` argument-hint is two
# flow sequences, which a strict loader rejects, and a grep for the text never notices.
if python3 -c 'import yaml' 2>/dev/null; then YAMLP=python
elif command -v ruby >/dev/null 2>&1 && ruby -ryaml -e '' 2>/dev/null; then YAMLP=ruby
else YAMLP=""; fi
if [ -z "$YAMLP" ]; then echo "  skip frontmatter YAML test - neither python yaml nor ruby yaml is available"
else
  for f in "$HERE"/../../*/SKILL.md; do
    label="$(basename "$(dirname "$f")")/SKILL.md"
    fm="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1 { print }' "$f")"
    if [ "$YAMLP" = python ]; then
      out="$(printf '%s\n' "$fm" | python3 -c 'import sys, yaml
d = yaml.safe_load(sys.stdin)
assert isinstance(d, dict) and d.get("name") and d.get("description"), "no name or description"' 2>&1)"
    else
      out="$(printf '%s\n' "$fm" | ruby -ryaml -e 'd = YAML.safe_load(STDIN.read)
raise "no name or description" unless d.is_a?(Hash) && d["name"] && d["description"]' 2>&1)"
    fi
    [ $? -eq 0 ] && ok "$label frontmatter parses as YAML" || no "$label frontmatter parses as YAML" "$out"
  done
fi
# A session that reaches the no-progress ceiling has nothing to commit; the handoff says what then.
for f in "$REF/implementer-prompt.md" "$REF/research-ticket-prompt.md" "$REF/plan-template.md" "$REF/research-plan-template.md" \
         "$REF/continuation-prompt.md" "$REF/research-continuation-prompt.md"; do
  grep -q 'CEILING RELAY, nothing committed' "$f" \
    && ok "$(basename "$f") has a handoff for a relay with nothing to commit" \
    || no "$(basename "$f") has a handoff for a relay with nothing to commit" "absent"
done
grep -q 'create it first, from the sources listed below' "$REF/research-continuation-prompt.md" \
  && grep -q 'make the first change it names' "$REF/continuation-prompt.md" \
  && ok "a continuation after a ceiling relay starts from the reasoning, not from missing work" \
  || no "a continuation after a ceiling relay starts from the reasoning, not from missing work" "absent"
# The session the user invoked the skill in cannot be re-pinned, so it stays outside the guarantee
# and measures itself against its own window; it does not hand itself off at kickoff.
grep -q 'The one exception is you' "$HERE/../SKILL.md" && grep -q 'context-used.sh --self <YOUR_WINDOW>' "$HERE/../SKILL.md" \
  && ok "the user-invoked conductor is documented as unpinned and measures its own window" \
  || no "the user-invoked conductor is documented as unpinned and measures its own window" "absent"
if grep -q 'Hand the conductor role' "$HERE/../SKILL.md" "$REF/research-mode.md"; then
  no "kickoff no longer hands the conductor role off" "a hand-off step is still there"
else ok "kickoff no longer hands the conductor role off"; fi
# Every conductor relay carries the sprint's permission mode beside its settings.
for f in "$HERE/../SKILL.md" "$REF/plan-template.md" "$REF/research-plan-template.md" "$HERE/../../night-marathon/references/conductor-prompt.md" \
         "$HERE/../../night-marathon/references/build-prompt.md" "$HERE/../../product-research/references/conductor-prompt.md"; do
  label="$(basename "$(cd "$(dirname "$f")" && pwd)")/$(basename "$f")"
  grep -q -- '--permission-mode' "$f" && grep -q 'PERMISSION_MODE' "$f" \
    && ok "$label relays its conductor with the sprint's permission mode" \
    || no "$label relays its conductor with the sprint's permission mode" "no --permission-mode from PERMISSION_MODE"
done
NP="$(mktemp -d)"; mkdir -p "$NP/bin" "$NP/repo"
cat > "$NP/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$STUB_LOG"
STUB
chmod +x "$NP/bin/claude"
printf 'carry on\n' > "$NP/prompt.txt"
npblock() {   # npblock <now|later> <json> <mode> <settings file> -> the documented block, filled in
  python3 - "$HERE/../../next-prompt/SKILL.md" "$@" "$NP" <<'PY'
import re, sys, textwrap
src, which, js, mode, sfile, np = sys.argv[1:7]
blocks = re.findall(r"```bash\n(.*?)```", open(src).read(), re.S)
checked = textwrap.dedent(next(x for x in blocks if 'case "$m"' in x))
if which == "now":
    b = textwrap.dedent(next(x for x in blocks if "<<'SETTINGS'" in x))
    b = b.replace("<JSON>", js).replace("'<the --permission-mode value, or empty>'", "'%s'" % mode)
    b = b.replace("<repo absolute path>", np + "/repo")
    b = 'f="%s/prompt.txt"\n' % np + b
else:
    b = textwrap.dedent(next(x for x in blocks if "<settings path>" in x))
    b = b.replace("<settings path>", sfile).replace("<path>", np + "/prompt.txt")
    b = b.replace("'<the --permission-mode value, or empty>'", "'%s'" % mode)
print(b + checked)
PY
}
for sh in bash zsh; do
  command -v "$sh" >/dev/null 2>&1 || { echo "  skip next-prompt launch under $sh - not installed"; continue; }
  run_np() { rm -f "$NP/log"; ( cd "$NP" && STUB_LOG="$NP/log" PATH="$NP/bin:$PATH" "$sh" -c "$1" >/dev/null 2>&1 ); }
  run_np "$(npblock now '{"model":"opus[1m]","env":{"TITLE":"Maya'"'"'s demo"}}' auto -)"
  check "next-prompt ($sh): settings with a quote and the mode reach claude intact" \
    "--bg|--settings|{\"model\":\"opus[1m]\",\"env\":{\"TITLE\":\"Maya's demo\"}}|--permission-mode|auto|carry on" \
    "$(tr '\n' '|' < "$NP/log" 2>/dev/null | sed 's/|$//')"
  run_np "$(npblock now '{"model":"opus[1m]"}' '' -)"
  check "next-prompt ($sh): no mode given adds none" "--bg|--settings|{\"model\":\"opus[1m]\"}|carry on" \
    "$(tr '\n' '|' < "$NP/log" 2>/dev/null | sed 's/|$//')"
  run_np "$(npblock now '{"model":' auto -)"
  [ -f "$NP/log" ] && no "next-prompt ($sh): JSON that does not parse launches nothing" "claude ran" \
    || ok "next-prompt ($sh): JSON that does not parse launches nothing"
  run_np "$(npblock now '{"model":"opus[1m]"}' yolo -)"
  [ -f "$NP/log" ] && no "next-prompt ($sh): an unknown mode launches nothing" "claude ran" \
    || ok "next-prompt ($sh): an unknown mode launches nothing"
  printf '{"model":"opus[1m]"}\n' > "$NP/s.json"
  run_np "$(npblock later - auto "$NP/s.json")"
  check "next-prompt ($sh): a deferred launch reads both saved files" "--bg|--settings|{\"model\":\"opus[1m]\"}|--permission-mode|auto|carry on" \
    "$(tr '\n' '|' < "$NP/log" 2>/dev/null | sed 's/|$//')"
  run_np "$(npblock later - '' "$NP/s.json")"
  check "next-prompt ($sh): a deferred launch with no mode adds none" "--bg|--settings|{\"model\":\"opus[1m]\"}|carry on" \
    "$(tr '\n' '|' < "$NP/log" 2>/dev/null | sed 's/|$//')"
  run_np "$(npblock later - yolo "$NP/s.json")"
  [ -f "$NP/log" ] && no "next-prompt ($sh): a deferred launch with an unknown mode launches nothing" "claude ran" \
    || ok "next-prompt ($sh): a deferred launch with an unknown mode launches nothing"
  run_np "$(npblock later - auto "$NP/gone.json")"
  [ -f "$NP/log" ] && no "next-prompt ($sh): a deferred launch whose settings file is gone launches nothing" "claude ran" \
    || ok "next-prompt ($sh): a deferred launch whose settings file is gone launches nothing"
done
grep -q 'pct >= 30' "$HERE/../../../bin/night-watch" \
  && no "night-watch colours the gauge by the sprint's own rungs" "still hard-codes 30" \
  || ok "night-watch colours the gauge by the sprint's own rungs"
grep -q 'agents.sh settings' "$HERE/../../product-research/SKILL.md" \
  && ok "product-research launches its first conductor with the workspace settings" \
  || no "product-research launches its first conductor with the workspace settings" "absent"
grep -q 'phase-chain.sh waiting <WS>/phases CONDUCTOR on' "$NMD/references/conductor-prompt.md" \
  && ok "the review gate marks its wait on a person" \
  || no "the review gate marks its wait on a person" "no waiting-on-user marker"

echo
echo "== codex-bridge: the plugin ships the MCP server night-marathon consults =="
PLUGIN="$HERE/../../.."
CB="$PLUGIN/mcp/codex-bridge/server.py"
python3 -c 'import json,sys; a=json.load(open(sys.argv[1]))["mcpServers"]["codex-bridge"]["args"]; sys.exit(0 if a==["${CLAUDE_PLUGIN_ROOT}/mcp/codex-bridge/server.py"] else 1)' "$PLUGIN/.mcp.json" 2>/dev/null \
  && ok "the plugin .mcp.json registers codex-bridge from the plugin root" \
  || no "the plugin .mcp.json registers codex-bridge from the plugin root" "missing or wrong args"
CBH="$(mktemp -d)"
tools=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | CODEX_BRIDGE_HOME="$CBH" python3 "$CB" 2>/dev/null \
  | python3 -c 'import sys,json; print(" ".join(t["name"] for l in sys.stdin for t in json.loads(l).get("result",{}).get("tools",[])))')
missing=""
for t in codex_ask codex_check codex_cancel codex_status; do
  case " $tools " in *" $t "*) ;; *) missing="$missing $t" ;; esac
done
[ -z "$missing" ] \
  && ok "the bundled server lists codex_ask, codex_check, codex_cancel and codex_status" \
  || no "the bundled server lists codex_ask, codex_check, codex_cancel and codex_status" "missing:$missing"
cbcall() {
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":$1}" \
    | CODEX_BRIDGE_HOME="$CBH" CODEX_BIN=/nonexistent/codex python3 "$CB" 2>/dev/null | tail -1
}
cbcall '{"name":"codex_status","arguments":{}}' | grep -q 'ready: no.*npm install -g @openai/codex' \
  && ok "without codex, codex_status says not ready and how to install it" \
  || no "without codex, codex_status says not ready and how to install it" "no install hint"
cbcall "{\"name\":\"codex_ask\",\"arguments\":{\"prompt\":\"hi\",\"cwd\":\"$CBH\"}}" | grep 'was not found' | grep -q '"isError": true' \
  && ok "without codex, codex_ask fails at once with a clear error" \
  || no "without codex, codex_ask fails at once with a clear error" "no clear error"
[ ! -d "$CBH/runs" ] || [ -z "$(ls -A "$CBH/runs")" ] \
  && ok "and leaves no empty run behind" \
  || no "and leaves no empty run behind" "$(ls "$CBH/runs")"
rm -rf "$CBH"

echo
echo "== night-watch draws progress from the workspace files, and only reads them =="
NW="$HERE/../../../bin/night-watch"
NWR="$(mktemp -d)"
nw() { COLUMNS=140 NO_COLOR=1 python3 "$NW" --once --root "$NWR" "$@" 2>&1; }

# A sprint mid-relay: T02 handed on to T02c2, which rewrote T02.next, so nothing points at T03 yet.
S="$NWR/relay-sprint"; mkdir -p "$S/state/claim-T01" "$S/state/claim-T02" "$S/state/claim-T02c2"
printf 'T02\n' > "$S/state/T01.next";  printf 'DONE\n' > "$S/state/T01.status"
printf 'T02c2\n' > "$S/state/T02.next"; printf 'RELAYED: T02c2\n' > "$S/state/T02.status"
printf 'REVIEW-FINAL\n' > "$S/state/T03.next"
printf 'FIX-FINAL\n' > "$S/state/REVIEW-FINAL.next"; : > "$S/state/FIX-FINAL.next"
printf 'aaaabbbb-0000-0000-0000-000000000000\n' > "$S/state/T02c2.session"
printf '%s bootstrap workspace ready\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$S/state/EVENTS.log"
out="$(nw relay)"
printf '%s' "$out" | grep -q '1/5' && ok "a relay is one stage: 1 of 5 done" || no "a relay is one stage: 1 of 5 done" "$out"
printf '%s' "$out" | grep -q 'T02c2 running.*session 2.*claude attach aaaabbbb' \
  && ok "the running continuation, its session count and attach id" || no "the running continuation, its session count and attach id" "$out"
printf '%s' "$out" | grep -q 'next: T03 REVIEW-FINAL FIX-FINAL' \
  && ok "the chain continues past the relay to T03" || no "the chain continues past the relay to T03" "$out"
printf '%s' "$out" | grep -q 'runner is not running' \
  && ok "a started sprint with no runner is flagged" || no "a started sprint with no runner is flagged" "$out"

# A review-mode marathon whose plan is done: the next move is the user's.
M="$NWR/gate-marathon"; mkdir -p "$M/phases/state/claim-CONDUCTOR" "$M/state/claim-T01" "$M/state/claim-SYNTH"
: > "$M/phases/PHASE_CHAIN"; printf 'MARATHON_MODE=review\n' > "$M/facts.env"
printf 'BUILD\n' > "$M/phases/state/CONDUCTOR.next"
printf 'ccccdddd-0000-0000-0000-000000000000\n' > "$M/phases/state/CONDUCTOR.session"
: > "$M/phases/state/CONDUCTOR.waiting-on-user"
printf '%s phase chain ready\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$M/phases/state/EVENTS.log"
printf 'SYNTH\n' > "$M/state/T01.next"; printf 'DONE\n' > "$M/state/T01.status"
: > "$M/state/SYNTH.next"; printf 'DONE\n' > "$M/state/SYNTH.status"
out="$(nw gate)"
printf '%s' "$out" | grep -q 'waiting for your picks - `claude attach ccccdddd`' \
  && ok "a marathon at the review gate asks for the picks" || no "a marathon at the review gate asks for the picks" "$out"
printf '%s' "$out" | grep -q 'stage 3 of 4 (Your picks)' \
  && ok "and counts Research, Plan, picks, Build as its stages" || no "and counts Research, Plan, picks, Build as its stages" "$out"

# Abandoned a week ago: off the board by default, on it (dim, not urgent) with --all.
O="$NWR/old-sprint"; mkdir -p "$O/state/claim-T01"
printf 'T02\n' > "$O/state/T01.next"; : > "$O/state/T02.next"
find "$O" -exec touch -t 202601010000 {} +
nw | grep -q old-sprint && no "a week-old unfinished sprint is hidden" "shown" || ok "a week-old unfinished sprint is hidden"
nw --all | grep -q '◌ old-sprint.*stale' && ok "--all shows it as stale" || no "--all shows it as stale" "$(nw --all)"

# The 2026-09 kickoff that wrote `T01 T02.next`: no chain, so no run.
B="$NWR/broken-kickoff"; mkdir -p "$B/state"; : > "$B/state/T01 T02.next"
nw --all | grep -q broken-kickoff && no "tags with spaces are not a chain" "shown" || ok "tags with spaces are not a chain"

before="$(find "$NWR" -newer "$S/state/EVENTS.log" -type f | wc -l | tr -d ' ')"
nw >/dev/null; nw --all >/dev/null
check "it writes nothing into a workspace" "$before" "$(find "$NWR" -newer "$S/state/EVENTS.log" -type f | wc -l | tr -d ' ')"
rm -rf "$NWR"

echo
echo "== the SessionStart hook links night-watch onto PATH, and never over somebody else's file =="
LH="$HERE/../../../hooks/link-night-watch.sh"
FH="$(mktemp -d)"; mkdir -p "$FH/.local/bin" "$FH/plug/amit-mizrachi/bin"
cp "$NW" "$FH/plug/amit-mizrachi/bin/night-watch"
run_hook() { HOME="$FH" PATH="$FH/.local/bin:/usr/bin:/bin" CLAUDE_PLUGIN_ROOT="$FH/plug/amit-mizrachi" bash "$LH"; }
out="$(run_hook)"
check "it prints nothing (SessionStart stdout is context)" "" "$out"
check "it links into the first bin dir on PATH" "$FH/plug/amit-mizrachi/bin/night-watch" "$(readlink "$FH/.local/bin/night-watch")"
ln -sfn "$FH/gone/amit-mizrachi/bin/night-watch" "$FH/.local/bin/night-watch"; run_hook
check "it re-points a link left by an old plugin version" "$FH/plug/amit-mizrachi/bin/night-watch" "$(readlink "$FH/.local/bin/night-watch")"
rm "$FH/.local/bin/night-watch"; printf 'mine\n' > "$FH/.local/bin/night-watch"; run_hook
check "it leaves a real file of the same name alone" "mine" "$(command cat "$FH/.local/bin/night-watch")"
rm -rf "$FH"

# --- The PR ends ready, and an ASYNC CI ticket gets it green. 2026-10-20: a detached watcher
# (ci-watch.sh) lived outside the runner; nothing noticed it never started, and the user woke to a
# draft PR with red CI. 2026-11-09: the CI ticket that replaced it sat ON the chain, so TEST waited
# for CI and the user launched TEST by hand for a demo. Now CI is a queued async tag: the runner
# launches, revives and closes it, and nothing waits for it.
echo
echo "== the PR ends ready, and an async CI ticket gets it green =="
[ -f "$REF/ci-watch.sh" ] && no "the detached watcher is gone" "ci-watch.sh still ships" \
  || ok "the detached watcher is gone"
if grep -rl 'ci-watch' "$REF" 2>/dev/null | grep -qv 'rationale.md'; then
  no "no template or script still calls ci-watch" "$(grep -rl 'ci-watch' "$REF" | grep -v rationale.md)"
else
  ok "no template or script still calls ci-watch"
fi
grep -q 'gh pr ready "\$PR"' "$REF/review-fix-prompt.md" \
  && ok "FIX-FINAL takes the PR out of draft" || no "FIX-FINAL takes the PR out of draft" "no gh pr ready"
grep -q 'your `.next` is `TEST` when a test session was chosen, else empty' "$REF/review-fix-prompt.md" \
  && ok "FIX-FINAL hands straight on to TEST, not to CI" || no "FIX-FINAL hands straight on to TEST, not to CI" "no TEST successor"
grep -qE 'accept\.sh|`\.next` is `CI' "$REF/review-fix-prompt.md" \
  && no "no fixer waits on CI or chains to it" "$(grep -nE 'accept\.sh|`\.next` is `CI' "$REF/review-fix-prompt.md")" \
  || ok "no fixer waits on CI or chains to it"
grep -q 'touch <WS>/state/CI2.queued' "$REF/review-fix-prompt.md" \
  && ok "FIX-TEST queues CI2 when it pushed" || no "FIX-TEST queues CI2 when it pushed" "no queue line"
grep -q 'git pull --ff-only origin <BRANCH>' "$REF/review-fix-prompt.md" \
  && ok "FIX-TEST syncs first, since CI may have pushed" || no "FIX-TEST syncs first, since CI may have pushed" "no sync"
grep -q 'gh pr ready "\$PR"' "$REF/review-find-prompt.md" \
  && ok "a FINAL review that routes SKIP takes the PR out of draft" \
  || no "a FINAL review that routes SKIP takes the PR out of draft" "no gh pr ready"
grep -qF '"commit_id": "<the HEAD_SHA you reviewed>"' "$REF/review-find-prompt.md" \
  && ok "inline review anchors on the reviewed commit, not the moving PR head" \
  || no "inline review anchors on the reviewed commit, not the moving PR head" "no commit_id in the review JSON"
grep -q 'accept\.sh' "$REF/review-find-prompt.md" \
  && no "the finder never runs accept.sh" "it still does" || ok "the finder never runs accept.sh"
grep -q 'bash <WS>/accept.sh <WS> 540 "[$]PWD"$' "$REF/ci-prompt.md" \
  && ok "the CI ticket reads CI in short waits, from its own tree" \
  || no "the CI ticket reads CI in short waits, from its own tree" "no accept.sh call on \$PWD"
grep -q 'No test lane ran at the head' "$REF/ci-prompt.md" \
  && ok "the CI ticket runs the suite itself when no PR lane can run" \
  || no "the CI ticket runs the suite itself when no PR lane can run" "a draft or conflicted PR leaves the night untested"
grep -q 'Run it in the foreground, as a Bash call of its own with `timeout: 600000`' "$REF/ci-prompt.md" \
  && ok "the CI ticket waits for CI in the foreground" || no "the CI ticket waits for CI in the foreground" "no foreground rule"
grep -q 'Never `cd <WORKTREE>`' "$REF/ci-prompt.md" \
  && ok "the CI ticket stays out of the shared tree" || no "the CI ticket stays out of the shared tree" "no rule"
grep -q 'YOU ARE ASYNC. NOTHING WAITS FOR YOU' "$REF/ci-prompt.md" \
  && ok "the CI ticket knows it is async" || no "the CI ticket knows it is async" "no rule"
grep -q '^4\. `: > <WS>/state/<TAG>.next`' "$REF/ci-prompt.md" \
  && ok "the CI ticket has no successor" || no "the CI ticket has no successor" "a .next is wired"
grep -q 'bash <WS>/advance.sh <WS> <TAG>' "$REF/ci-prompt.md" \
  && ok "the CI ticket ends through advance.sh like any tag" || no "the CI ticket ends through advance.sh like any tag" "no advance.sh"
grep -q 'THE FULL SUITE NEVER RUNS LOCALLY IN THIS SPRINT' "$REF/ci-prompt.md" \
  && ok "the CI ticket never runs the suite locally" || no "the CI ticket never runs the suite locally" "rule missing"
grep -q 'touch state/CI.queued state/CI.async state/CI.snapshot' "$HERE/../SKILL.md" \
  && ok "the kickoff queues CI async, in its own tree" || no "the kickoff queues CI async, in its own tree" "no queue line"

# The CI prompt renders with nothing left over: TAG from the vars file, the rest from facts.
CR="$(mktemp -d)"
cat > "$CR/facts.env" <<'ENV'
REPO=repo
REPO_PATH=/tmp/repo
REPO_SLUG=owner/repo
SLUG=cslug
USER=Amit
WS=/tmp/ws
WORKTREE=/tmp/wt
BRANCH=feat/x
BASE=main
TOOLCHAIN=true
VERIFY=pnpm test
FORMAT_CHECK=pnpm format:check
CONTEXT_WINDOW=1000000
WARN_AT_USED=20
RELAY_AT_USED=25
ENV
printf 'TAG=CI\n' > "$CR/vars-CI.env"
bash "$REF/render.sh" "$CR" "$REF/ci-prompt.md" "$CR/prompt-CI.txt" "$CR/vars-CI.env" >/dev/null 2>&1
check "the CI prompt renders with no unfilled slot" "0" "$?"
grep -q 'pwd    # /tmp/wt-CI$' "$CR/prompt-CI.txt" \
  && ok "and names the CI ticket's own tree" || no "and names the CI ticket's own tree" "$(grep -n 'pwd' "$CR/prompt-CI.txt")"
rm -rf "$CR"

echo
echo "== the CI ticket fixes red checks, inherited ones too =="
grep -q 'red on the base branch too - gets ONE' "$REF/ci-prompt.md" \
  && no "a base-branch failure is not a rerun-and-stop" "the old escape hatch is back" \
  || ok "a base-branch failure is not a rerun-and-stop"
grep -q 'That includes a check that is red on the base branch too' "$REF/ci-prompt.md" \
  && ok "a base-branch failure goes to the fix step" || no "a base-branch failure goes to the fix step" "no such rule"
grep -q 'BLOCKED is for exactly two cases' "$REF/ci-prompt.md" \
  && ok "BLOCKED is narrowed to two cases" || no "BLOCKED is narrowed to two cases" "no such rule"
# A green required list a minute after the push can be missing a lane behind `needs:`
# (2026-12-11 genui-tables: a false PASS at 9ac306960). PASS waits until no run on the head is open.
grep -qF '0) if runs_open || ! runs_started; then rc=8; sleep 30; continue; fi' "$REF/accept.sh" \
  && ok "accept.sh writes PASS only when no run on the head is still open" \
  || no "accept.sh writes PASS only when no run on the head is still open" "a green list is trusted while a run is open"
# Green required checks are not a green PR: shapes-internal's only required check is the
# `monday` app status (2026-12-12 evals-on-boxes BUILD-C: PASS at 2855b49ea, 4 lanes red).
grep -qF 'all="$(gh pr checks "$PR" 2>&1)"' "$REF/accept.sh" \
  && ok "accept.sh judges every lane, not only the required ones" \
  || no "accept.sh judges every lane, not only the required ones" "a green required list is a PASS"
grep -qF '*"no checks reported"*) rc=8 ;;' "$REF/accept.sh" \
  && ok "accept.sh reads a head with no checks yet as pending" \
  || no "accept.sh reads a head with no checks yet as pending" "no checks reported reads as red"
grep -qF 'gh pr view ${BRANCH:+"$BRANCH"}' "$REF/accept.sh" \
  && ok "accept.sh finds the PR by branch, so a detached worktree works" \
  || no "accept.sh finds the PR by branch, so a detached worktree works" "bare gh pr view"

echo
echo "== the runner says CHAIN-DONE when only async tags are left =="
AW="$(mktemp -d)"; ABIN="$AW/bin"; mkdir -p "$ABIN" "$AW/mock"
cp "$HERE/mock-claude.sh" "$ABIN/claude"; chmod +x "$ABIN/claude"
printf '[]' > "$AW/mock/agents.json"
aws() {   # aws <dir>: a workspace whose FIX-FINAL ended, with an async CI queued
  mkdir -p "$1/state"
  for f in agents.sh repos.sh watch.sh; do cp "$REF/$f" "$1/"; done
  echo aslug > "$1/SLUG"
  echo 11111111-0000-4000-8000-000000000001 > "$1/state/FIX-FINAL.session"
  echo DONE > "$1/state/FIX-FINAL.status"; : > "$1/state/.pr-asked"
  : > "$1/state/CI.queued"; : > "$1/state/CI.async"; echo FIX-FINAL > "$1/state/CI.waits"
}
awatch() { MOCK_STATE="$AW/mock" PATH="$ABIN:$PATH" bash "$1/watch.sh" "$1" 0 25 --observe --once >/dev/null 2>&1; }
A1="$AW/blocking"; aws "$A1"; echo TEST > "$A1/state/FIX-FINAL.next"
awatch "$A1"
grep -q 'CHAIN-DONE' "$A1/state/EVENTS.log" 2>/dev/null \
  && no "TEST still owed: no CHAIN-DONE" "$(grep CHAIN-DONE "$A1/state/EVENTS.log")" \
  || ok "TEST still owed: no CHAIN-DONE"
A2="$AW/async-only"; aws "$A2"; : > "$A2/state/FIX-FINAL.next"
awatch "$A2"
grep -q 'EMIT CHAIN-DONE async=CI ' "$A2/state/EVENTS.log" 2>/dev/null \
  && ok "only the async CI left: CHAIN-DONE, naming it" \
  || no "only the async CI left: CHAIN-DONE, naming it" "$(tail -3 "$A2/state/EVENTS.log" 2>/dev/null)"
awatch "$A2"
check "said once, even across a runner restart" "1" "$(grep -c 'EMIT CHAIN-DONE' "$A2/state/EVENTS.log")"
grep -q 'all-sessions-terminal' "$A2/state/EVENTS.log" \
  && no "the runner does not exit while the async tag is owed" "it said SWEEP 0" \
  || ok "the runner does not exit while the async tag is owed"
rm -rf "$AW"

echo
echo "== a failed launch is retried with launch.sh alone - nobody types rm or mv =="
# 2026-10-17: T01 failed to launch, launch.sh kept its claim, and the conductor's retry
# `rm -f state/claim-T01 state/T01.status; bash launch.sh ...` hung on an org policy that makes
# `rm` ask for confirmation even in auto mode. Nobody was awake to answer it.
LR="$(mktemp -d)"; LBIN="$LR/bin"; mkdir -p "$LBIN" "$LR/ws/state" "$LR/wt"
cp "$HERE/mock-claude.sh" "$LBIN/claude"; chmod +x "$LBIN/claude"
cp "$REF/agents.sh" "$REF/repos.sh" "$REF/launch.sh" "$LR/ws/"
printf '%s\n' "$LR/wt" > "$LR/ws/WORKTREE"
printf 'lslug\n'       > "$LR/ws/SLUG"
printf 'auto\n'        > "$LR/ws/PERMISSION_MODE"
printf 'dummy\n'       > "$LR/ws/prompt-T01.txt"
lr_launch() { MOCK_STATE="$LR/mock" PATH="$LBIN:$PATH" bash "$LR/ws/launch.sh" "$LR/ws" T01 "$@" >/dev/null 2>&1; echo $?; }
mkdir -p "$LR/mock"; printf '1\n' > "$LR/mock/bg-fail"
check "a launch the CLI refuses fails" "1" "$(lr_launch)"
case "$(head -1 "$LR/ws/state/T01.status" 2>/dev/null)" in
  "BLOCKED: could not start session"*) ok "it records the failure as BLOCKED" ;;
  *) no "it records the failure as BLOCKED" "status: $(cat "$LR/ws/state/T01.status" 2>/dev/null)" ;;
esac
[ ! -d "$LR/ws/state/claim-T01" ] && ok "and releases its claim" || no "and releases its claim" "claim-T01 still there"
rm -f "$LR/mock/bg-fail"
check "a plain launch.sh retries it" "0" "$(lr_launch)"
[ ! -f "$LR/ws/state/T01.status" ] && ok "the retry clears the launch failure, so the runner sees it running" \
  || no "the retry clears the launch failure, so the runner sees it running" "$(cat "$LR/ws/state/T01.status")"
[ -s "$LR/ws/state/T01.session" ] && ok "the retry records its session" || no "the retry records its session" "no T01.session"
printf 'DONE\n' > "$LR/ws/state/T01.status"; rm -rf "$LR/ws/state/claim-T01"
lr_launch >/dev/null
check "a session's own result is never cleared" "DONE" "$(cat "$LR/ws/state/T01.status")"
# STRANDED: a claim with no session and no status.
rm -f "$LR/ws/state/T01.status" "$LR/ws/state/T01.session"; mkdir -p "$LR/ws/state/claim-T01"
before="$(wc -l < "$LR/mock/launches" | tr -d ' ')"
lr_launch >/dev/null
check "a plain launch.sh still respects a claim" "$before" "$(wc -l < "$LR/mock/launches" | tr -d ' ')"
check "--reclaim takes a stranded claim over" "0" "$(lr_launch --reclaim)"
check "and launches it" "$((before + 1))" "$(wc -l < "$LR/mock/launches" | tr -d ' ')"
check "--reclaim refuses a tag that has a session" "1" "$(lr_launch --reclaim)"
rm -rf "$LR"

PW="$(mktemp -d)"; mkdir -p "$PW/state"
bash "$REF/phase-chain.sh" waiting "$PW" CONDUCTOR on
[ -f "$PW/state/CONDUCTOR.waiting-on-user" ] && ok "phase-chain.sh waiting on marks the wait" \
  || no "phase-chain.sh waiting on marks the wait" "no marker"
bash "$REF/phase-chain.sh" waiting "$PW" CONDUCTOR off
[ ! -f "$PW/state/CONDUCTOR.waiting-on-user" ] && ok "phase-chain.sh waiting off clears it" \
  || no "phase-chain.sh waiting off clears it" "marker still there"
rm -rf "$PW"

for f in "$REF"/*-prompt.md "$HERE/../../product-research/references/conductor-prompt.md" \
         "$HERE/../../night-marathon/references/"*-prompt.md; do
  label="$(basename "$(cd "$(dirname "$f")/.." && pwd)")/$(basename "$f")"
  grep -q 'Never run `rm` or `mv` as a shell command' "$f" && ok "$label forbids typing rm and mv" \
    || no "$label forbids typing rm and mv" "no such rule"
  grep -qE '(^|`)(rm|mv|touch) ' "$f" && no "$label tells no agent to type rm, mv or touch" "$(grep -nE '(^|`)(rm|mv|touch) ' "$f" | head -1)" \
    || ok "$label tells no agent to type rm, mv or touch"
done

echo
echo "== the folders a run creates are trusted, so claude --bg can start in them =="
# Every product-research run stalled on T01: bootstrap.sh makes <WS>/work a new git repo, nothing
# trusted it, and `claude --bg` refused it with "Workspace not trusted". Trusting a parent folder
# did not help - trust is looked up only as far as the git root. Only the exact folder works.
TH="$(mktemp -d)"; mkdir -p "$TH/home/claude-research/slug"
TQ="$TH/home/claude-research/slug"
cat > "$TQ/facts.env" <<ENV
MODE=research
SLUG=slug
USER=Amit
WS=$TQ
WORKTREE=$TQ/work
BRANCH=research/slug
VERIFY=true
RESEARCH_TITLE=t
QUESTION=q
DECISION=d
AUDIENCE=a
SOURCES=Web
CONTEXT_WINDOW=200000
WARN_AT_USED=20
RELAY_AT_USED=25
CEILING_USED=28
ENV
trusted() {   # trusted <config> <dir> -> True | False
  python3 - "$1" "$2" <<'PY'
import json, sys
try: cfg = json.load(open(sys.argv[1]))
except Exception: cfg = {}
print((cfg.get("projects") or {}).get(sys.argv[2], {}).get("hasTrustDialogAccepted") is True)
PY
}
printf '{"projects":{"%s":{"hasTrustDialogAccepted":false}}}\n' "$TQ" > "$TH/home/.claude.json"
env -u CLAUDE_CONFIG_DIR HOME="$TH/home" bash "$REF/bootstrap.sh" "$TQ" "$REF" >/dev/null 2>&1
check "research bootstrap succeeds with a fresh HOME" "0" "$?"
check "it marks <WS>/work trusted in ~/.claude.json" "True" "$(trusted "$TH/home/.claude.json" "$TQ/work")"
check "and keeps the config's other entries" "False" "$(trusted "$TH/home/.claude.json" "$TQ")"
env -u CLAUDE_CONFIG_DIR HOME="$TH/home" bash "$REF/trust.sh" "$TH/home" >/dev/null 2>&1
check "trust.sh refuses the home folder" "1" "$?"

# launch.sh trusts the run's own folders before every launch - and only those.
TBIN="$TH/bin"; mkdir -p "$TBIN" "$TH/repo"
cp "$HERE/mock-claude.sh" "$TBIN/claude"; chmod +x "$TBIN/claude"
printf 'do it\n' > "$TQ/prompt-T01.txt"; printf 'do it\n' > "$TQ/prompt-T02.txt"
printf '%s\n' "$TH/repo" > "$TQ/state/T02.cwd"
python3 - "$TH/home/.claude.json" <<'PY'
import json, sys
json.dump({"projects": {}}, open(sys.argv[1], "w"))
PY
tl() { env -u CLAUDE_CONFIG_DIR HOME="$TH/home" MOCK_STATE="$TH/mock" PATH="$TBIN:$PATH" bash "$TQ/launch.sh" "$TQ" "$1" >/dev/null 2>&1; echo $?; }
check "launch.sh starts T01 in <WS>/work" "0" "$(tl T01)"
check "after marking <WS>/work trusted" "True" "$(trusted "$TH/home/.claude.json" "$TQ/work")"
check "launch.sh starts a tag in a folder outside the run" "0" "$(tl T02)"
check "and never trusts that folder - it is the user's" "False" "$(trusted "$TH/home/.claude.json" "$TH/repo")"
# A snapshot tag's own tree beside the user's repo is one launch.sh made, so it is trusted.
mkdir -p "$TH/repo-T03"; git -C "$TH/repo-T03" init -q; printf 'do it\n' > "$TQ/prompt-T03.txt"
: > "$TQ/state/T03.snapshot"; printf '%s\n' "$TH/repo-T03" > "$TQ/state/T03.cwd"
check "launch.sh starts a snapshot tag in its own tree" "0" "$(tl T03)"
check "and trusts that tree - launch.sh made it (REVIEW-C1, dodly sprint)" "True" "$(trusted "$TH/home/.claude.json" "$TH/repo-T03")"
PP="$TQ/phases"; mkdir -p "$PP/state"
cp "$REF/agents.sh" "$REF/repos.sh" "$REF/launch.sh" "$REF/trust.sh" "$PP/"
printf 'pslug\n' > "$PP/SLUG"; printf 'auto\n' > "$PP/PERMISSION_MODE"; printf 'c\n' > "$PP/prompt-CONDUCTOR.txt"
printf '%s\n' "$TQ" > "$PP/state/CONDUCTOR.cwd"
env -u CLAUDE_CONFIG_DIR HOME="$TH/home" MOCK_STATE="$TH/mock" PATH="$TBIN:$PATH" bash "$PP/launch.sh" "$PP" CONDUCTOR >/dev/null 2>&1
check "a marathon conductor's <WS> (the phase chain's parent) is trusted" "True" "$(trusted "$TH/home/.claude.json" "$TQ")"
rm -rf "$TH"

echo "== keep-stack.sh: a stack outlives its session and the reaper =="
KW="$(mktemp -d)"; cp "$REF/keep-stack.sh" "$KW/"
KEEP_CMD='trap "echo got-int; exit 0" INT; while :; do sleep 1; done'
CLAUDE_CODE_SESSION_ID=ks-sid CLAUDE_PID=4242 bash "$KW/keep-stack.sh" "$KW" start demo "$KW" -- bash -c "$KEEP_CMD" >/dev/null 2>&1
KG="$(cat "$KW/stacks/demo.pid" 2>/dev/null)"
check "keep-stack.sh start records a running group" "yes" "$([ -n "$KG" ] && kill -0 -- "-$KG" 2>/dev/null && echo yes || echo no)"
check "it is reparented away from the session" "1" "$(ps -o ppid= -p "${KG:-0}" 2>/dev/null | tr -d ' ')"
check "it leads its own process group" "$KG" "$(ps -o pgid= -p "${KG:-0}" 2>/dev/null | tr -d ' ')"
check "a second start under the name reuses it" "0" "$(bash "$KW/keep-stack.sh" "$KW" start demo "$KW" -- sleep 9 >/dev/null 2>&1; echo $?)"
check "list names it with its stop command" "1" "$(bash "$KW/keep-stack.sh" "$KW" list | grep -c "demo UP group=$KG .*stop demo")"
if command -v node >/dev/null 2>&1; then
  CLAUDE_CODE_SESSION_ID=ks-sid CLAUDE_PID=4242 bash "$KW/keep-stack.sh" "$KW" start envchk "$KW" -- node -e 'setInterval(()=>{},1000)' >/dev/null 2>&1
  KE="$(ps eww -o command= -p "$(cat "$KW/stacks/envchk.pid")" 2>/dev/null | tr ' ' '\n')"
  check "the stack carries RECLAIM_KEEP=1" "1" "$(printf '%s\n' "$KE" | grep -c '^RECLAIM_KEEP=1$')"
  check "and no Claude session id" "0" "$(printf '%s\n' "$KE" | grep -c '^CLAUDE_CODE_SESSION_ID=\|^CLAUDE_PID=')"
  bash "$KW/keep-stack.sh" "$KW" stop envchk >/dev/null 2>&1
fi
bash "$KW/keep-stack.sh" "$KW" stop demo >/dev/null 2>&1
check "stop ends it with SIGINT first (not ignored)" "1" "$(grep -c '^got-int$' "$KW/stacks/demo.log")"
check "and the group is gone" "no" "$(kill -0 -- "-${KG:-0}" 2>/dev/null && echo yes || echo no)"
check "STACKS.md has the UP and DOWN lines" "2" "$(grep -c ' \(UP\|DOWN\) demo ' "$KW/state/STACKS.md")"
check "a bad name is refused" "2" "$(bash "$KW/keep-stack.sh" "$KW" start 'a b' "$KW" -- true >/dev/null 2>&1; echo $?)"
rm -rf "$KW"

# --- The sprint ends with an async RETRO ticket. 2026-11-19: every morning report named the night's
# incidents and nothing changed until the user ran /retro by hand. RETRO runs /amit-mizrachi:retro
# last, async, and acts on it in its own draft PRs, never on the sprint branch.
echo
echo "== an async RETRO ticket runs the retro last and acts on it =="
RR="$(mktemp -d)"
cat > "$RR/facts.env" <<'ENV'
REPO=repo
REPO_PATH=/tmp/repo
REPO_SLUG=owner/repo
SLUG=rslug
USER=Amit
WS=/tmp/ws
WORKTREE=/tmp/wt
BRANCH=feat/x
BASE=main
TOOLCHAIN=true
VERIFY=pnpm test
FORMAT_CHECK=pnpm format:check
CONTEXT_WINDOW=1000000
WARN_AT_USED=20
RELAY_AT_USED=25
ENV
printf 'TAG=RETRO\n' > "$RR/vars-RETRO.env"
bash "$REF/render.sh" "$RR" "$REF/retro-prompt.md" "$RR/prompt-RETRO.txt" "$RR/vars-RETRO.env" >/dev/null 2>&1
check "the RETRO prompt renders with no unfilled slot" "0" "$?"
head -1 "$RR/prompt-RETRO.txt" | grep -q '^/amit-mizrachi:retro night sprint rslug - RETRO' \
  && ok "its first line is the retro slash command (the skill is not model-invocable)" \
  || no "its first line is the retro slash command (the skill is not model-invocable)" "$(head -1 "$RR/prompt-RETRO.txt")"
grep -q 'pwd    # /tmp/wt-RETRO$' "$RR/prompt-RETRO.txt" \
  && ok "it works in a tree of its own" || no "it works in a tree of its own" "$(grep -n 'pwd' "$RR/prompt-RETRO.txt")"
grep -q '^`<branch>` below is the sprint branch: `feat/x`.$' "$RR/prompt-RETRO.txt" \
  && grep -q 'gh pr view <branch> --json state -q .state' "$RR/prompt-RETRO.txt" \
  && grep -q 'HEAD:<branch>' "$RR/prompt-RETRO.txt" \
  && ok "while the sprint PR is open, its fixes go on the sprint branch (2026-12-08)" \
  || no "while the sprint PR is open, its fixes go on the sprint branch (2026-12-08)" "no case-1 lines"
grep -q 'startswith("night-sprint-retro/")' "$RR/prompt-RETRO.txt" \
  && ok "else an open retro PR in the repo takes them" || no "else an open retro PR in the repo takes them" "no case-2 lookup"
grep -q 'git switch -c night-sprint-retro/rslug origin/main' "$RR/prompt-RETRO.txt" \
  && ok "else they go on a new branch off the base" \
  || no "else they go on a new branch off the base" "no retro branch line"
grep -q '{{' "$RR/prompt-RETRO.txt" && no "no block marker is left" "$(grep -n '{{' "$RR/prompt-RETRO.txt")" \
  || ok "no block marker is left"
grep -q '^3\. `: > <WS>/state/<TAG>.next`' "$REF/retro-prompt.md" \
  && ok "the RETRO ticket has no successor" || no "the RETRO ticket has no successor" "a .next is wired"
grep -q 'bash <WS>/advance.sh <WS> <TAG>' "$REF/retro-prompt.md" \
  && ok "the RETRO ticket ends through advance.sh" || no "the RETRO ticket ends through advance.sh" "no advance.sh"
grep -q 'touch state/RETRO.queued' "$HERE/../SKILL.md" && grep -q 'state/RETRO.async state/RETRO.snapshot' "$HERE/../SKILL.md" \
  && ok "the kickoff queues RETRO async, in its own tree" || no "the kickoff queues RETRO async, in its own tree" "no queue line"
grep -q 'echo FIX-TEST >> <WS>/state/RETRO.waits' "$REF/test-prompt.md" \
  && ok "TEST makes the retro wait for a repair pass" || no "TEST makes the retro wait for a repair pass" "no append"
grep -q 'echo CI2 >> <WS>/state/RETRO.waits' "$REF/review-fix-prompt.md" \
  && ok "FIX-TEST makes the retro wait for CI2" || no "FIX-TEST makes the retro wait for CI2" "no append"
rm -rf "$RR"

# The scheduler holds RETRO until everything it waits on has ended, the appended tags included.
RS="$(mktemp -d)"; mkdir -p "$RS/state"
cp "$REF/schedule.sh" "$RS/"
printf '#!/usr/bin/env bash\nmkdir "$1/state/claim-$2" && echo "$2" >> "$1/launched"\n' > "$RS/launch.sh"
: > "$RS/state/RETRO.queued"; : > "$RS/state/RETRO.async"
echo "FIX-FINAL CI TEST" > "$RS/state/RETRO.waits"
echo DONE > "$RS/state/FIX-FINAL.status"; echo DONE > "$RS/state/CI.status"
echo FIX-TEST >> "$RS/state/RETRO.waits"; echo DONE > "$RS/state/TEST.status"
bash "$RS/schedule.sh" "$RS" >/dev/null 2>&1
check "RETRO waits while FIX-TEST, appended by TEST, has not ended" "" "$(cat "$RS/launched" 2>/dev/null)"
echo CI2 >> "$RS/state/RETRO.waits"; echo DONE > "$RS/state/FIX-TEST.status"
bash "$RS/schedule.sh" "$RS" >/dev/null 2>&1
check "and while CI2, appended by FIX-TEST, has not ended" "" "$(cat "$RS/launched" 2>/dev/null)"
echo "BLOCKED: red" > "$RS/state/CI2.status"
mkdir "$RS/state/claim-T09"   # a writer holding the only serial slot does not hold an async tag
bash "$RS/schedule.sh" "$RS" >/dev/null 2>&1
check "it starts once all have ended, any way, beside a writer" "RETRO" "$(cat "$RS/launched" 2>/dev/null)"
rm -rf "$RS"

# One pass starts every ready tag. TEST must not sit out a sweep behind the async CI ticket.
# The launcher drains stdin, as `claude --bg` does: fed the plan's pipe, it ate every line after
# the first, so CI (sorted first) launched and TEST waited two minutes for the next sweep.
RS="$(mktemp -d)"; mkdir -p "$RS/state"
cp "$REF/schedule.sh" "$RS/"
printf '#!/usr/bin/env bash\ncat >/dev/null\nmkdir "$1/state/claim-$2" && echo "$2" >> "$1/launched"\n' > "$RS/launch.sh"
echo DONE > "$RS/state/FIX-FINAL.status"
for t in CI TEST; do : > "$RS/state/$t.queued"; echo FIX-FINAL > "$RS/state/$t.waits"; done
: > "$RS/state/CI.async"; : > "$RS/state/CI.snapshot"
bash "$RS/schedule.sh" "$RS" >/dev/null 2>&1
check "TEST and the async CI ticket start in the same pass, TEST first" "TEST CI" \
  "$(tr '\n' ' ' < "$RS/launched" 2>/dev/null | sed 's/ $//')"
rm -rf "$RS"
grep -q 'claude --bg --settings "$SESSION_SETTINGS" -n "$NAME" --permission-mode "$MODE" "$(cat "$PROMPT")" </dev/null' "$REF/launch.sh" \
  && ok "launch.sh gives claude no stdin to read" || no "launch.sh gives claude no stdin to read" "no </dev/null"
for f in launch.sh revive.sh; do
  if grep -n 'claude --bg' "$REF/$f" | grep -v '^[0-9]*: *#' | grep -vq -- '--settings "$SESSION_SETTINGS"'; then
    no "$f keeps every session it starts out of Remote Control" "a claude --bg without --settings"
  else ok "$f keeps every session it starts out of Remote Control"; fi
done
# Every session runs the model and compaction line the workspace pins; an older workspace with
# neither file keeps the settings it was built with.
SS="$(mktemp -d)"; cp "$REF/agents.sh" "$SS/"
check "a workspace with no MODEL keeps Remote Control off and nothing else" '{"remoteControlAtStartup":false}' \
  "$(WS="$SS" bash -c '. "$WS/agents.sh"; printf %s "$SESSION_SETTINGS"')"
echo 'opus[1m]' > "$SS/MODEL"; echo 30 > "$SS/AUTOCOMPACT_PCT"
got="$(WS="$SS" bash -c '. "$WS/agents.sh"; printf %s "$SESSION_SETTINGS"')"
check "sprint sessions start on the pinned model and compact at the pinned percent" \
  '{"remoteControlAtStartup":false,"model":"opus[1m]","env":{"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE":"30"}}' "$got"
printf %s "$got" | python3 -c 'import json,sys; json.load(sys.stdin)' \
  && ok "SESSION_SETTINGS is valid JSON" || no "SESSION_SETTINGS is valid JSON" "got: $got"

# A server in the repo's .mcp.json that nobody decided on asks at startup, where no one answers.
MC="$(mktemp -d)"; mkdir -p "$MC/repo/.claude" "$MC/cfg"
git -C "$MC/repo" init -q && git -C "$MC/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
git -C "$MC/repo" worktree add -q --detach "$MC/wt" 2>/dev/null
printf '{"mcpServers":{"known":{},"refused":{},"new":{}}}' > "$MC/wt/.mcp.json"
printf '{"enabledMcpjsonServers":["known"],"disabledMcpjsonServers":["refused"],"enableAllProjectMcpServers":true}' \
  > "$MC/repo/.claude/settings.local.json"
mcp_settings() { CLAUDE_CONFIG_DIR="$MC/cfg" WS="$SS" bash -c '. "$WS/agents.sh"; decline_undecided_mcp "$1"; printf %s "$SESSION_SETTINGS"' _ "$1"; }
plain="$(WS="$SS" bash -c '. "$WS/agents.sh"; printf %s "$SESSION_SETTINGS"')"
got="$(mcp_settings "$MC/wt")"
check "an undecided MCP server is declined, a decided one is left alone" "new" \
  "$(printf '%s' "$got" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)["disabledMcpjsonServers"]))' 2>&1)"
check "declining keeps every other setting" "$(printf '%s' "$plain" | python3 -c 'import json,sys; print(json.load(sys.stdin))')" \
  "$(printf '%s' "$got" | python3 -c 'import json,sys; d=json.load(sys.stdin); d.pop("disabledMcpjsonServers"); print(d)' 2>&1)"
check "a tree with no .mcp.json changes nothing" "$plain" "$(mcp_settings "$MC/repo")"
printf 'not json' > "$MC/wt/.mcp.json"
check "a broken .mcp.json changes nothing" "$plain" "$(mcp_settings "$MC/wt")"
printf '{"mcpServers":{"new":{}}}' > "$MC/wt/.mcp.json"; printf '{"enableAllProjectMcpServers":true}' > "$MC/cfg/settings.json"
check "a user who approves every project server is not overruled" "$plain" "$(mcp_settings "$MC/wt")"
for f in launch.sh revive.sh; do
  grep -B2 'claude --bg --settings' "$REF/$f" | grep -q 'decline_undecided_mcp "$WT"' \
    && ok "$f declines undecided servers first" || no "$f declines undecided servers first" "no call"
done
rm -rf "$MC"
rm -rf "$SS"

# retro-digest.sh condenses each session's transcript; the retro never reads one whole.
RD="$(mktemp -d)"; mkdir -p "$RD/state" "$RD/projects/p"
echo abcd1234 > "$RD/state/T01.session"; echo gone0000 > "$RD/state/T02.session"
python3 - "$RD/projects/p/abcd1234-0000-4000-8000-000000000000.jsonl" <<'PY2'
import json, sys
rows = [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "t%d" % i, "name": "Read", "input": {"file_path": "/r/a.ts"}}]}} for i in range(3)]
rows += [{"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "t%d" % i, "content": "x" * 4096}]}} for i in range(3)]
rows += [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "b1", "name": "Bash", "input": {"command": "pnpm lint"}}]}},
         {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "b1", "is_error": True, "content": "lint failed: no-floating-promises"}]}},
         {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "b2", "name": "Bash", "input": {"command": "sed x"}}]}},
         {"type": "system", "subtype": "compact_boundary"}]
rows += [{"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "b2", "is_error": True,
          "content": "PreToolUse:Bash hook error: [" + "x" * 300 + "]: BLOCKED: quoted program"}]}}] * 2
rows += [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "b3", "name": "Bash", "input": {"command": "git push"}}]}},
         {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "b3", "is_error": True,
          "content": "Exit code 1\n" + "\x1b[38;2;0;0;0m\u2500" * 60 + "\nhook: pre-push\n" + "y" * 300 + "\n ! [rejected] HEAD -> b (fetch first)\n" + "hint: pull first\n" * 9}]}}]
open(sys.argv[1], "w").write("\n".join(json.dumps(r) for r in rows) + "\nnot json\n")
PY2
CLAUDE_CONFIG_DIR="$RD" bash "$REF/retro-digest.sh" "$RD" >/dev/null 2>&1
check "retro-digest.sh writes its page" "0" "$?"
DG="$(cat "$RD/state/RETRO.digest.md" 2>/dev/null)"
printf '%s' "$DG" | grep -q 'calls: Read 3, Bash 3' && ok "it counts tool calls by name" || no "it counts tool calls by name" "$DG"
printf '%s' "$DG" | grep -q 'read 3 times: `/r/a.ts`' && ok "it names a file read three times" || no "it names a file read three times" "$DG"
printf '%s' "$DG" | grep -q 'Bash pnpm lint -> lint failed: no-floating-promises' && ok "it quotes a failed call" || no "it quotes a failed call" "$DG"
printf '%s' "$DG" | grep -q 'Bash sed x -> hook BLOCKED: quoted program' && ok "it quotes a hook's reason, not its command line" \
  || no "it quotes a hook's reason, not its command line" "$DG"
printf '%s' "$DG" | grep -q 'failed calls: 3' && ok "a result stored twice counts once" || no "a result stored twice counts once" "$DG"
printf '%s' "$DG" | grep -q 'Exit code 1 hook: pre-push .*rejected\] HEAD -> b (fetch first)`' && ok "it quotes why a push failed, not the hook banner or git's hints" \
  || no "it quotes why a push failed, not the hook banner or git's hints" "$DG"
printf '%s' "$DG" | grep -q 'compactions: 1' && ok "it reports a compaction" || no "it reports a compaction" "$DG"
printf '%s' "$DG" | grep -q 'no transcript found for session `gone0000`' && ok "a missing transcript is one line, not a crash" \
  || no "a missing transcript is one line, not a crash" "$DG"
rm -rf "$RD"

echo
echo "== one session per run: retire.sh removes relayed conductors and the launcher =="
# 2026-12-08: every sprint and marathon still ended with 2-4 rows the user closed by hand - the
# conductor a relay left behind, each marathon phase that had handed on, and the launcher.
RT="$(mktemp -d)"; RBIN="$RT/bin"; mkdir -p "$RBIN" "$RT/home/.claude/projects/p" "$RT/repo"
cp "$HERE/mock-claude.sh" "$RBIN/claude"; chmod +x "$RBIN/claude"
RM_STATE="$RT/mock"; mkdir -p "$RM_STATE"; : > "$RM_STATE/rms"; : > "$RM_STATE/stops"; : > "$RM_STATE/launches"
RP="$RT/phases"
renv() { HOME="$RT/home" MOCK_STATE="$RM_STATE" PATH="$RBIN:$PATH" "$@"; }
renv bash "$REF/phase-chain.sh" init "$RP" "$REF" rslug >/dev/null 2>&1
renv bash "$RP/phase-chain.sh" add "$RP" CONDUCTOR "$RT/repo" BUILD >/dev/null 2>&1
renv bash "$RP/phase-chain.sh" add "$RP" BUILD "$RT/repo" >/dev/null 2>&1
[ -x "$RP/retire.sh" ] && ok "phase-chain init copies retire.sh" || no "phase-chain init copies retire.sh" "absent"
grep -q ' retire.sh ' "$REF/bootstrap.sh" && ok "bootstrap copies retire.sh into a sprint workspace" \
  || no "bootstrap copies retire.sh into a sprint workspace" "not in SCRIPTS"
transcript() { cp "$FIX/$2" "$RT/home/.claude/projects/p/$1.jsonl"; }
rrow() {   # rrow <sid> <kind> <pid|null> ... -> agents.json with those rows
  python3 - "$RM_STATE/agents.json" "$@" <<'PYR'
import json, sys
path, args = sys.argv[1], sys.argv[2:]
rows = []
for i in range(0, len(args), 3):
    sid, kind, pid = args[i:i+3]
    rows.append({"sessionId": sid, "id": sid[:8], "name": "ns-rslug-conductor", "kind": kind,
                 "state": "done", "status": "idle", "pid": None if pid == "null" else int(pid),
                 "startedAt": 1})
json.dump(rows, open(path, "w"))
PYR
}
rself() { renv env CLAUDE_CODE_SESSION_ID="$1" bash "$RP/retire.sh" "$RP" --self ${2:+"$2"} >/dev/null 2>&1; echo $?; }
rsweep() { renv env CLAUDE_CODE_SESSION_ID="${1:-}" bash "$RP/retire.sh" "$RP" >/dev/null 2>&1; echo $?; }
rmd() { grep -c "^rm $1" "$RM_STATE/rms" | tr -d '[:space:]'; }

check "--self with no session id fails loudly" "1" "$(rself '')"
A=a1a1a1a1-0000-4000-8000-000000000001   # relayed, turn ended
B=b2b2b2b2-0000-4000-8000-000000000002   # relayed, its phase file still points at it
C=c3c3c3c3-0000-4000-8000-000000000003   # recorded, still mid-turn with a live process
D=d4d4d4d4-0000-4000-8000-000000000004   # an interactive launcher
transcript "$A" gate-wait.jsonl; transcript "$B" gate-wait.jsonl; transcript "$C" clean.jsonl; transcript "$D" gate-wait.jsonl
printf '%s\n' "$B" > "$RP/state/BUILD.session"
sleep 300 & LIVE=$!
rrow "$A" background null "$B" background null "$C" background "$LIVE" "$D" interactive null
check "--self records a relaying conductor" "0" "$(rself "$A")"
rself "$B" "$RP/state/BUILD.session" >/dev/null; rself "$C" >/dev/null; rself "$D" >/dev/null
check "--self twice records one line" "4" "$(rself "$A" >/dev/null; wc -l < "$RP/state/conductors.retired" | tr -d '[:space:]')"
check "the caller is never removed" "0" "$(rsweep "$A" >/dev/null; rmd a1a1a1a1)"
rm -f "$RP/state/.retired-"*
check "a sweep with work still pending exits 1" "1" "$(rsweep)"
check "a conductor whose turn ended is removed" "1" "$(rmd a1a1a1a1)"
check "a conductor its phase file still names is kept, so the runner does not revive it" "0" "$(rmd b2b2b2b2)"
check "a conductor still mid-turn is kept" "0" "$(rmd c3c3c3c3)"
check "an interactive session is never removed" "0" "$(rmd d4d4d4d4)"
grep -q "conductor $D is an interactive session" "$RP/state/EVENTS.log" \
  && ok "the interactive skip is in EVENTS.log" || no "the interactive skip is in EVENTS.log" "no line"
printf 'e5e5e5e5-0000-4000-8000-000000000005\n' > "$RP/state/BUILD.session"
kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
python3 - "$RM_STATE/agents.json" <<'PYR'
import json, sys
rows = json.load(open(sys.argv[1]))
for r in rows: r["pid"] = None
json.dump(rows, open(sys.argv[1], "w"))
PYR
transcript "$C" gate-wait.jsonl
# The phase runner inherits the session id of the conductor that started it; it must still sweep it.
renv env CLAUDE_CODE_SESSION_ID="$C" bash "$RP/watch.sh" "$RP" 0 0 --once >/dev/null 2>&1
check "the runner sweeps retire.sh, ignoring the session id it inherited" "1" "$(rmd c3c3c3c3)"
check "once the successor repointed the phase file, the old conductor is removed" "1" "$(rmd b2b2b2b2)"
check "nothing is left to remove" "0" "$(rsweep)"

# The last phase, and a BLOCKED one, keep their row: that final message is the morning report.
: > "$RM_STATE/rms"; rm -f "$RP/state/.closed-"* "$RP/state/.advanced-"*
L=f6f6f6f6-0000-4000-8000-000000000006
printf '%s\n' "$L" > "$RP/state/BUILD.session"; printf 'DONE\n' > "$RP/state/BUILD.status"
printf '%s\n' "$A" > "$RP/state/CONDUCTOR.session"; printf 'BLOCKED: plan failed\n' > "$RP/state/CONDUCTOR.status"
rrow "$L" background null "$A" background null
renv bash "$RP/watch.sh" "$RP" 0 0 --once >/dev/null 2>&1
check "the last phase (DONE, no next) keeps its row" "0" "$(rmd f6f6f6f6)"
check "a BLOCKED phase keeps its row" "0" "$(rmd a1a1a1a1)"
rm -rf "$RT"

# A sprint branch cut with `git switch -c <b> origin/main` tracks `main`, so an argument-less
# `gh pr view` looks up main's PR: a false NEEDS-PR (agentic-guardrails-n2). Every lookup
# names the branch.
bare="$(grep -n 'gh pr view --json\|gh pr view -q' "$REF"/*.sh | head -1)"
check "every gh pr view names the branch" "" "$bare"

echo
echo "== $pass passed, $fail failed =="
[ "$fail" -eq 0 ]
