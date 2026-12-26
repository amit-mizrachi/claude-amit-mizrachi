#!/usr/bin/env bash
# night-sprint workspace bootstrap - build a workspace that cannot be half-assembled.
#
#   bootstrap.sh <WORKSPACE> <SKILL_REFERENCES_DIR>
#
# Run once at kickoff, AFTER writing <WORKSPACE>/facts.env. It:
#   1. copies every script and template into the workspace and makes the scripts executable;
#   2. resolves the model, its window and the context lines once (session-facts.py), writing
#      any that facts.env left out into its generated block, then derives the one-value files the scripts read from
#      facts.env, so the two can never drift;
#   3. verifies every script the sprint depends on is present and every required fact is set,
#      and fails loudly if not.
# In a multi-repo sprint (MULTI_REPO=1) step 2 also reads <WORKSPACE>/repos/<key>.env for every
# key in REPOS and derives <WORKSPACE>/repos/<key>/ plus <WORKSPACE>/REPOS.md. See multi-repo.md.
#
# WHY IT IS A SCRIPT. The workspace copies exist so that editing the skill cannot change a
# sprint already running, which is right - and it means kickoff has to copy the correct set.
# Four scripts now `source "$WS/agents.sh"`, so a workspace missing that one file has a
# launcher, a reviver, a runner and a closer that all fail on their first line, at 3am, with
# nobody awake. The same applies to `classify-error.sh`: miss it and the sprint silently loses
# its ability to tell a spending cap from a dropped socket, which is the single most expensive
# misclassification it can make. Neither is something to leave to a checklist.

set -uo pipefail

WS="${1:?usage: bootstrap.sh <WORKSPACE> <SKILL_REFERENCES_DIR>}"
REF="${2:?usage: bootstrap.sh <WORKSPACE> <SKILL_REFERENCES_DIR>}"

[ -d "$REF" ] || { echo "bootstrap: no references dir at $REF" >&2; exit 1; }

mkdir -p "$WS/state" "$WS/tickets"

# --- the scripts the sprint runs. agents.sh is sourced by five of them; classify-error.sh is
#     what makes recovery correct rather than merely persistent.
SCRIPTS="agents.sh repos.sh launch.sh advance.sh watch.sh runner.sh revive.sh close.sh retire.sh requeue.sh classify-error.sh context-used.sh schedule.sh land.sh accept.sh render.sh research-check.sh trust.sh keep-stack.sh retro-digest.sh walk-capture.sh walk-capture.mjs session-facts.py"
# --- the dev env docs (dev-envs/README.md): every built-in is copied, and the chosen one becomes
#     <WS>/dev-env.md below, so the tester reads one file whatever the env.
ENV_DOCS="README.md cloud-box.md local-stack.md"
# --- the templates. continuation-prompt.md stays a template on purpose: each session that
#     hands off fills its own copy for its successor.
TEMPLATES="continuation-prompt.md implementer-prompt.md review-find-prompt.md review-fix-prompt.md test-prompt.md plan-template.md ci-prompt.md retro-prompt.md"
# --- research mode (MODE=research in facts.env): the same runner, research templates. Copied in
#     every mode so one list stays the truth; a code sprint simply never renders them.
TEMPLATES="$TEMPLATES research-ticket-prompt.md research-continuation-prompt.md research-review-find-prompt.md research-review-fix-prompt.md research-synth-prompt.md research-plan-template.md research-output.md"

missing=""
for f in $SCRIPTS $TEMPLATES; do
  if [ -f "$REF/$f" ]; then
    cp "$REF/$f" "$WS/$f"
  else
    missing="$missing $f"
  fi
done
mkdir -p "$WS/dev-envs"
for f in $ENV_DOCS; do
  if [ -f "$REF/dev-envs/$f" ]; then
    cp "$REF/dev-envs/$f" "$WS/dev-envs/$f"
  else
    missing="$missing dev-envs/$f"
  fi
done
if [ -n "$missing" ]; then
  echo "bootstrap: FAILED - missing from $REF:$missing" >&2
  exit 1
fi
chmod +x "$WS"/*.sh

# --- derive the one-value files. The scripts read these rather than parsing facts.env, so
#     deriving them here is what keeps one source of truth. PERMISSION_MODE defaults to `auto`:
#     the only mode that neither stalls on a shell prompt nor needs a disclaimer nobody can
#     accept on the user's behalf.
[ -f "$WS/facts.env" ] || { echo "bootstrap: no $WS/facts.env - write it before bootstrapping" >&2; exit 1; }

# --- the model, its window and the context lines, resolved by the one resolver phase-chain.sh and
#     the research kickoffs share, and written into facts.env so render.sh fills the same numbers.
#     It refuses a window that disagrees with the model, a malformed percent, and rungs that do
#     not all sit below the compaction line.
python3 "$REF/session-facts.py" "$WS/facts.env" >/dev/null || { echo "bootstrap: FAILED - see session-facts above" >&2; exit 1; }
#     A multi-repo sprint's repos/<key>.env is read after facts.env by render.sh, so it may not
#     carry any of those six: it would override the values just validated, for one repo's tickets.
set -- "$WS"/repos/*.env
if [ -f "$1" ]; then
  python3 "$REF/session-facts.py" --reserved "$@" || { echo "bootstrap: FAILED - see session-facts above" >&2; exit 1; }
fi

python3 - "$WS" <<'PY'
import os, re, sys

ws = sys.argv[1]
# Read by the scripts as bare one-value files.
derive = ["WORKTREE", "SLUG", "BRANCH", "VERIFY", "FORMAT_CHECK", "PERMISSION_MODE", "MODE", "DEV_ENV",
          "MODEL", "AUTOCOMPACT_PCT", "CONTEXT_WINDOW", "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED", "BLITZ", "MAX_PARALLEL"]
# Needed by the prompt templates; an unset one is a session that cannot do its job.
required = ["REPO", "REPO_PATH", "REPO_SLUG", "SLUG", "USER", "WS", "WORKTREE", "BRANCH",
            "BASE", "TOOLCHAIN", "VERIFY", "FORMAT_CHECK", "CONTEXT_WINDOW",
            "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED"]
# Research mode has no repo, no toolchain and no CI, so it needs a different set: the question
# and the sources in place of the repo facts. See research-mode.md.
required_research = ["SLUG", "USER", "WS", "WORKTREE", "BRANCH", "VERIFY", "RESEARCH_TITLE",
                     "QUESTION", "DECISION", "AUDIENCE", "SOURCES", "CONTEXT_WINDOW",
                     "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED"]
# BLITZ=1 runs tickets side by side on a dependency graph (schedule.sh, land.sh); MAX_PARALLEL
# caps how many write at once. Off unless the invocation says `speed: blitz`.
# A multi-repo sprint (MULTI_REPO=1) keeps every per-repo fact in <WS>/repos/<key>.env, one file
# per key in REPOS, and nothing per-repo in facts.env, so there is one place each fact lives.
# See multi-repo.md.
required_multi = ["SLUG", "USER", "WS", "REPOS", "CONTEXT_WINDOW",
                  "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED"]
per_repo = ["REPO", "REPO_PATH", "REPO_SLUG", "WORKTREE", "BRANCH", "BASE", "TOOLCHAIN",
            "VERIFY", "FORMAT_CHECK"]
# Read by the scripts as bare one-value files under <WS>/repos/<key>/.
derive_repo = ["WORKTREE", "BRANCH", "BASE", "REPO_SLUG", "VERIFY", "FORMAT_CHECK"]
# DEV_ENV is where TEST runs the app: a built-in name (dev-envs/<name>.md), an absolute path to a
# custom env doc, or none. The conductor picks it at kickoff (dev-envs/README.md).
# MODEL, AUTOCOMPACT_PCT, CONTEXT_WINDOW and the three rungs have no default here: session-facts.py
# resolved them above and wrote them into facts.env, so they are already in vals.
defaults = {"PERMISSION_MODE": "auto", "MODE": "code", "DEV_ENV": "none",
            "BLITZ": "0", "MAX_PARALLEL": "3"}

def read_env(path):
    out = {}
    for raw in open(path):
        line = raw.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#") or "=" not in line:
            continue
        k, _, v = line.partition("=")
        k = k.strip()
        if re.fullmatch(r"[A-Z][A-Z0-9_]*", k):
            out[k] = v.strip()
    return out

def fail(msg):
    sys.stderr.write("bootstrap: FAILED - %s\n" % msg)
    raise SystemExit(1)

vals = read_env(os.path.join(ws, "facts.env"))

for k, v in defaults.items():
    vals.setdefault(k, v)

if vals["MODE"] not in ("code", "research"):
    sys.stderr.write("bootstrap: FAILED - MODE must be code or research, got %r\n" % vals["MODE"])
    raise SystemExit(1)
multi = vals.get("MULTI_REPO", "").lower() in ("1", "yes", "true", "on")
keys = vals.get("REPOS", "").split()
if multi and vals["MODE"] == "research":
    fail("MULTI_REPO is for code sprints; research mode has no repo")
if len(keys) > 1 and not multi:
    fail("REPOS names %d repos but MULTI_REPO is not set - set MULTI_REPO=1" % len(keys))
if vals["MODE"] == "research":
    required = required_research
elif multi:
    required = required_multi
absent = [k for k in required if not vals.get(k)]
if absent:
    sys.stderr.write("bootstrap: FAILED - facts.env is missing or empty for: %s\n"
                     % " ".join(absent))
    raise SystemExit(1)

repos = {}
if multi:
    if len(keys) < 2:
        fail("MULTI_REPO=1 needs at least two keys in REPOS, got %r" % vals.get("REPOS", ""))
    if len(set(keys)) != len(keys):
        fail("REPOS names a key twice: %s" % " ".join(keys))
    stray = [k for k in per_repo if k in vals]
    if stray:
        fail("per-repo facts belong in repos/<key>.env, not facts.env: %s" % " ".join(stray))
    for key in keys:
        # No hyphen: the runner matches a tag's sessions by name prefix plus "-", so a key
        # `shapes` would make FIX-FINAL-shapes claim the sessions of FIX-FINAL-shapes-internal.
        if not re.fullmatch(r"[a-z][a-z0-9]*", key):
            fail("repo key %r must be lower case letters and digits, starting with a letter" % key)
        path = os.path.join(ws, "repos", key + ".env")
        if not os.path.isfile(path):
            fail("no %s for repo key %s" % (path, key))
        rv = read_env(path)
        absent = [k for k in per_repo if not rv.get(k)]
        if absent:
            fail("%s is missing or empty for: %s" % (path, " ".join(absent)))
        if rv.get("REPO_KEY", key) != key:
            fail("%s says REPO_KEY=%s" % (path, rv["REPO_KEY"]))
        if "REPO_KEY" not in rv:
            # The templates' multi-repo blocks name the key as <REPO_KEY>.
            with open(path, "a") as fh:
                fh.write("REPO_KEY=%s\n" % key)
        repos[key] = rv
    worktrees = [repos[k]["WORKTREE"] for k in keys]
    if len(set(worktrees)) != len(worktrees):
        fail("two repos share a worktree: %s" % " ".join(worktrees))
    for key in keys:
        d = os.path.join(ws, "repos", key)
        os.makedirs(d, exist_ok=True)
        for k in derive_repo:
            with open(os.path.join(d, k), "w") as fh:
                fh.write(repos[key][k] + "\n")
    # A tag with no state/<TAG>.repo (TEST, FIX-TEST) runs in the first repo's worktree.
    for k in ("WORKTREE", "BRANCH", "VERIFY", "FORMAT_CHECK"):
        vals[k] = repos[keys[0]][k]
    # Not "REPOS": on a case-insensitive disk (macOS) that IS the repos/ directory.
    with open(os.path.join(ws, "REPO_KEYS"), "w") as fh:
        fh.write(" ".join(keys) + "\n")
    # One table every session can read to find a sibling repo's tree.
    with open(os.path.join(ws, "REPOS.md"), "w") as fh:
        fh.write("| Key | Repo | Worktree | Branch | Base |\n|---|---|---|---|---|\n")
        for key in keys:
            r = repos[key]
            fh.write("| %s | %s | %s | %s | %s |\n"
                     % (key, r["REPO_SLUG"], r["WORKTREE"], r["BRANCH"], r["BASE"]))

for k in derive:
    if k not in vals:  # FORMAT_CHECK in research mode: there is no repo CI to match
        continue
    with open(os.path.join(ws, k), "w") as fh:
        fh.write(vals[k] + "\n")

print("bootstrap: %d facts, %d one-value files derived%s"
      % (len(vals), len(derive), (", %d repos" % len(repos)) if repos else ""))
PY
rc=$?
[ $rc -eq 0 ] || exit $rc

# --- the chosen dev env becomes <WS>/dev-env.md. An env nobody can resolve is a TEST session that
#     cannot start the app at 3am, so it fails here instead.
DEV_ENV="$(cat "$WS/DEV_ENV")"
case "$DEV_ENV" in
  none) echo "# Dev env: none - no app to walk. See dev-envs/README.md." > "$WS/dev-env.md" ;;
  /*|~*)
    DOC="${DEV_ENV/#\~/$HOME}"
    [ -f "$DOC" ] || { echo "bootstrap: FAILED - DEV_ENV doc $DOC does not exist" >&2; exit 1; }
    cp "$DOC" "$WS/dev-env.md" ;;
  *)
    [ -f "$WS/dev-envs/$DEV_ENV.md" ] || { echo "bootstrap: FAILED - DEV_ENV=$DEV_ENV is not a built-in ($ENV_DOCS) and not an absolute path" >&2; exit 1; }
    cp "$WS/dev-envs/$DEV_ENV.md" "$WS/dev-env.md" ;;
esac

# --- the AWS profile the night reads secrets with (cloud-box.md Preflight step 3), checked here for
#     EVERY dev env except none. It lived only in the box preflight, so a sprint whose box preflight
#     failed early (a repo no box runs) fell back to local-stack and never checked it: one night the
#     profile had already expired at kickoff, and the before/after judge measurement of three
#     sessions (T01, T03, TEST) was lost. A warning, never a stop: the conductor puts it at the top of
#     the kickoff message while the user may still be there.
AWS_WARN=""
if [ "$DEV_ENV" != "none" ] && [ -z "${NIGHT_SPRINT_SKIP_AWS_CHECK:-}" ] && command -v aws >/dev/null 2>&1; then
  AWS_P="$(sed -n 's/^BOX_AWS_PROFILE=//p' "$WS/facts.env" | tail -1 | tr -d "\"' ")"
  AWS_P="${AWS_P:-shapes-admin-session}"
  TO=""; command -v timeout >/dev/null 2>&1 && TO="timeout 20"
  if ! AWS_PROFILE="$AWS_P" $TO aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1; then
    AWS_WARN="AWS profile $AWS_P does not answer (expired or missing): refresh it NOW, before the user leaves - local stacks, secrets and local evals need it"
  elif [ -z "$(aws configure get expiration --profile "$AWS_P" 2>/dev/null)" ]; then
    AWS_WARN="AWS profile $AWS_P answers but saves no expiration: it may expire tonight - refresh it now if it is over 2 hours old"
  fi
  if [ -n "$AWS_WARN" ]; then echo "bootstrap: WARNING - $AWS_WARN" >&2; fi
fi

# --- power. The plugin's caffeinate hook runs `caffeinate -i -s`, and `-s` holds only on AC: on
#     battery a closed lid or a low charge still sleeps the Mac, and every session, the runner and
#     the CI wait stop with it (2026-12-12, CI ticket: asleep on battery at 22% from 01:31 to 07:07,
#     misread as a permission prompt). Same rule as AWS: a warning for the kickoff message.
POWER_WARN=""
if [ "$(uname)" = "Darwin" ] && command -v pmset >/dev/null 2>&1 \
   && pmset -g batt 2>/dev/null | head -1 | grep -q "Battery Power"; then
  POWER_WARN="the Mac runs on battery: plug it in to AC and leave the lid open, or it sleeps mid-night and the sprint stops with it"
  echo "bootstrap: WARNING - $POWER_WARN" >&2
fi

# Resolve the {{#BLITZ}} / {{^BLITZ}} blocks in every copied template once, now that facts.env
# says which mode this is. A session that fills a template by hand (a continuation) then never
# sees a marker, and render.sh finds nothing left to decide.
for f in $TEMPLATES; do
  bash "$WS/render.sh" "$WS" --blocks "$WS/$f" || { echo "bootstrap: FAILED - $f has a broken {{block}}" >&2; exit 1; }
done

# --- research mode: the worktree is a linked worktree of a local git repo with no remote. Sessions commit their
#     findings there, which is what gives the runner a HEAD to diff and the reviver a log to
#     read. There is no PR to open, so the runner's one-time NEEDS-PR ask is pre-answered.
if [ "$(tr -d '[:space:]' < "$WS/MODE")" = "research" ]; then
  WT="$(tr -d '[:space:]' < "$WS/WORKTREE")"
  BR="$(tr -d '[:space:]' < "$WS/BRANCH")"
  if ! git -C "$WT" rev-parse --git-dir >/dev/null 2>&1; then
    # A LINKED worktree, not a plain repo: Claude Code refuses file edits from a background
    # session in a repo's main checkout, so sessions finished their research and could not save it.
    # A code sprint's worktree is already a linked one.
    BASE_REPO="$WS/work-repo"
    mkdir -p "$BASE_REPO" \
      && git -C "$BASE_REPO" init -q -b research-base \
      && git -C "$BASE_REPO" config user.name "night-sprint" \
      && git -C "$BASE_REPO" config user.email "night-sprint@localhost" \
      && git -C "$BASE_REPO" commit -q --allow-empty -m "research workspace" \
      && git -C "$BASE_REPO" worktree add -q -b "$BR" "$WT" \
      && mkdir -p "$WT/findings" \
      || { echo "bootstrap: FAILED - could not create the research repo at $WT" >&2; exit 1; }
  fi
  # `claude --bg` refuses an untrusted folder, and <WS>/work is a new git root on every run, so no
  # parent folder's trust covers it. Without this T01 never starts. launch.sh checks again before
  # every launch. A failure is a loud warning, not a stop: the launch then fails or succeeds
  # exactly as it did before this step existed, and launch.sh tries once more.
  bash "$WS/trust.sh" "$WT" || echo "bootstrap: WARNING - could not mark $WT trusted; T01 may fail with 'Workspace not trusted'" >&2
  : > "$WS/state/.pr-asked"
fi

# --- code mode: the sprint's own worktree in each repo (`<repo>/.claude/worktrees/<slug>`) is a
#     folder this run made, so `claude --bg` refuses it until it is trusted. T01 of
#     threaded-alerts-relay died "Workspace not trusted" this way and waited for the conductor
#     to run trust.sh by hand. Only a tree under `.claude/worktrees/` is marked: the user's own
#     checkout is never trusted here, they opened it in Claude Code themselves.
if [ "$(tr -d '[:space:]' < "$WS/MODE" 2>/dev/null)" != "research" ]; then
  for wt in $(cat "$WS/WORKTREE" 2>/dev/null; sed -n 's/^WORKTREE=//p' "$WS"/repos/*.env 2>/dev/null); do
    case "$wt" in
      */.claude/worktrees/*)
        bash "$WS/trust.sh" "$wt" || echo "bootstrap: WARNING - could not mark $wt trusted; T01 may fail with 'Workspace not trusted'" >&2 ;;
    esac
  done
fi

# --- the reviewer roster every FIND step runs. The conductor writes REVIEWERS.md before this
#     script when the invocation or an AGENTS.md line names reviewers (SKILL.md, "The reviewer
#     roster"). With none, every review runs the one default reviewer, so a sprint that names no
#     reviewers behaves exactly as it always has. A roster the conductor wrote is never touched.
if [ ! -s "$WS/REVIEWERS.md" ]; then
  cat > "$WS/REVIEWERS.md" <<'MD'
# Reviewers

Source: default - no reviewer line in the invocation or in any AGENTS.md / CLAUDE.md.

| ID | ENGINE | MODEL | EFFORT | SKILL |
|---|---|---|---|---|
| R1 | claude | opus | high | deep-review |
MD
fi

# --- a Codex reviewer must be able to spend tonight. A roster whose only reviewer is Codex, with a
#     "no substitute reviewer" policy, loses the whole review when the workspace spend cap is hit:
#     2026-12-19, studio-super-admin-default REVIEW-FINAL, Codex exited after 26s with "You hit your
#     spend cap" and the PR went out unreviewed. One tiny call now turns that into a kickoff warning
#     while the user may still raise the cap. A warning, never a stop, like AWS and power.
CODEX_WARN=""
NIGHT_SPRINT_SKIP_CODEX_CHECK="${NIGHT_SPRINT_SKIP_CODEX_CHECK:-}"
if [ -z "$NIGHT_SPRINT_SKIP_CODEX_CHECK" ] && grep -qiE '^\|[^|]*\|[[:space:]]*codex[[:space:]]*\|' "$WS/REVIEWERS.md" \
   && command -v codex >/dev/null 2>&1; then
  TO=""; command -v timeout >/dev/null 2>&1 && TO="timeout 120"
  CODEX_OUT="$($TO codex exec --skip-git-repo-check 'Reply with the single word OK.' 2>&1 < /dev/null)"; CODEX_RC=$?
  if printf '%s' "$CODEX_OUT" | grep -qi 'spend cap\|usage limit\|quota'; then
    CODEX_WARN="Codex is out of budget (spend cap or usage limit): raise it NOW, or tonight's Codex reviewer exits at once and the review is incomplete"
  elif [ "$CODEX_RC" -ne 0 ]; then
    CODEX_WARN="Codex did not answer a one-line probe (exit $CODEX_RC): check \`codex login\` and its budget now, or tonight's Codex reviewer may not run"
  fi
  if [ -n "$CODEX_WARN" ]; then echo "bootstrap: WARNING - $CODEX_WARN" >&2; fi
fi

: > "$WS/state/EVENTS.log"
printf '%s bootstrap workspace ready\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$WS/state/EVENTS.log"
if [ -n "$CODEX_WARN" ]; then printf '%s bootstrap WARNING %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$CODEX_WARN" >> "$WS/state/EVENTS.log"; fi
if [ -n "$AWS_WARN" ]; then printf '%s bootstrap WARNING %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$AWS_WARN" >> "$WS/state/EVENTS.log"; fi
if [ -n "$POWER_WARN" ]; then printf '%s bootstrap WARNING %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$POWER_WARN" >> "$WS/state/EVENTS.log"; fi
echo "bootstrap: $WS ready - $(printf '%s\n' $SCRIPTS | wc -l | tr -d ' ') scripts, $(printf '%s\n' $TEMPLATES | wc -l | tr -d ' ') templates"
