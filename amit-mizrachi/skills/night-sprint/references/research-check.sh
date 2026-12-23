#!/usr/bin/env bash
# night-sprint research verify - the research mode's VERIFY. Is every claim tied to a source?
#
#   research-check.sh <WORKSPACE>            # every findings file in the worktree
#   research-check.sh <WORKSPACE> --final    # also every deliverable and its published URL
#
# OUTPUT in facts.env lists the formats asked for (page, deck, doc, sheet, other), comma separated;
# unset means page. When it is set, state/DELIVERABLES must have one line per format:
#   <format> <https URL>      or      <format> LOCAL-ONLY <absolute path> (<why>)
#
# Exit 0 and a last line of PASS when everything holds; exit 1 and FAIL lines naming the file
# and the rule otherwise.
#
# WHY A SCRIPT. A code sprint has a test suite to stop a session calling broken work done. A
# research session has nothing like it, and the failure it invites is the quiet one: a
# confident paragraph with no source behind it, written at 3am, read in the morning as fact.
# This cannot tell whether a source says what the finding claims - REVIEW-FINAL does that -
# but it can make every claim name its evidence, which is what makes that review possible.
#
# A findings file is <WORKTREE>/findings/<NN>-<slug>.md with these sections, in any order:
#   ## Answer     the direct answer to the ticket's question
#   ## Findings   one bullet per claim; each ends in [S<n>] citations, or [INFERENCE]
#   ## Gaps       what could not be found or reached (may say "None")
#   ## Sources    one bullet per source: - [S<n>] <title> - <https://... | connector:<Name> <ref> | repo:<path>:<line> @<sha>> - accessed <YYYY-MM-DD>

set -uo pipefail

WS="${1:?usage: research-check.sh <WORKSPACE> [--final]}"
FINAL=0
[ "${2:-}" = "--final" ] && FINAL=1

WT="$(tr -d '[:space:]' < "$WS/WORKTREE" 2>/dev/null)"
[ -n "$WT" ] && [ -d "$WT" ] || { echo "FAIL no worktree recorded in $WS/WORKTREE"; exit 1; }
# A blitz ticket runs in its own tree, <WORKTREE>-<TAG>, and checks its findings there before it
# lands them. Run from inside one, the check reads that tree; run from anywhere else, the shared one.
TOP="$(git rev-parse --show-toplevel 2>/dev/null || true)"
case "$TOP" in "$WT"-?*) WT="$TOP" ;; esac

python3 - "$WS" "$WT" "$FINAL" <<'PY'
import glob, os, re, sys

ws, wt, final = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
fails = []

def sections(text):
    out, cur = {}, None
    for line in text.splitlines():
        m = re.match(r"^##\s+(.+?)\s*$", line)
        if m:
            cur = m.group(1).strip().lower()
            out[cur] = []
        elif cur is not None:
            out[cur].append(line)
    return out

files = sorted(glob.glob(os.path.join(wt, "findings", "*.md")))
if not files:
    fails.append("no findings files under %s/findings/" % wt)

for path in files:
    name = os.path.relpath(path, wt)
    sec = sections(open(path, encoding="utf-8").read())
    for need in ("answer", "findings", "gaps", "sources"):
        if need not in sec:
            fails.append("%s: no '## %s' section" % (name, need.capitalize()))
    if "findings" not in sec or "sources" not in sec:
        continue

    defined = {}
    for line in sec["sources"]:
        m = re.match(r"^\s*[-*]\s*\[(S\d+)\]\s*(.*)$", line)
        if m:
            defined[m.group(1)] = m.group(2)
    if not defined:
        fails.append("%s: '## Sources' lists no [S<n>] entries" % name)
    for sid, rest in defined.items():
        if not re.search(r"https?://|connector:|repo:\S", rest):
            fails.append("%s: %s has no locator (an https:// URL, connector:<Name> <ref>, or repo:<path>:<line> @<sha>)" % (name, sid))

    bullets = [l for l in sec["findings"] if re.match(r"^\s*[-*]\s+\S", l)]
    if not bullets:
        fails.append("%s: '## Findings' has no bullets" % name)
    cited = set()
    for b in bullets:
        ids = re.findall(r"\[(S\d+)\]", b)
        if not ids and "[INFERENCE]" not in b:
            fails.append("%s: uncited finding: %s" % (name, b.strip()[:90]))
        cited |= set(ids)
    for line in sec.get("answer", []):
        cited |= set(re.findall(r"\[(S\d+)\]", line))
    for sid in sorted(cited - set(defined)):
        fails.append("%s: cites %s but '## Sources' does not define it" % (name, sid))

if final:
    outputs = None
    facts = os.path.join(ws, "facts.env")
    if os.path.isfile(facts):
        for line in open(facts, encoding="utf-8"):
            if line.startswith("OUTPUT="):
                outputs = [o.strip().lower() for o in line.split("=", 1)[1].split(",") if o.strip()]
    for o in outputs or []:
        if o not in ("page", "deck", "doc", "sheet", "other"):
            fails.append("OUTPUT names an unknown format %r (page, deck, doc, sheet, other)" % o)
    if outputs:
        made = {}
        dfile = os.path.join(ws, "state", "DELIVERABLES")
        if os.path.isfile(dfile):
            for line in open(dfile, encoding="utf-8"):
                kind, _, where = line.strip().partition(" ")
                if kind:
                    made[kind.lower()] = where.strip()
        for o in outputs:
            where = made.get(o, "")
            local = re.match(r"LOCAL-ONLY\s+(/.+?)(?:\s+\(.*\))?$", where)
            if not where:
                fails.append("no %s in state/DELIVERABLES" % o)
            elif local:
                if not os.path.isfile(local.group(1)) or os.path.getsize(local.group(1)) == 0:
                    fails.append("%s: no file at %s" % (o, local.group(1)))
            elif not re.match(r"https?://\S+$", where):
                fails.append("%s: state/DELIVERABLES needs an https URL or LOCAL-ONLY <absolute path>" % o)
    art = os.path.join(ws, "artifact", "index.html")
    if outputs and "page" not in outputs:
        pass
    elif not os.path.isfile(art) or os.path.getsize(art) == 0:
        fails.append("no artifact at %s" % art)
    elif os.path.getsize(art) > 16 * 1024 * 1024:
        fails.append("artifact is over the 16MB page limit")
    url_file = os.path.join(ws, "state", "ARTIFACT.url")
    url = open(url_file).read().strip() if os.path.isfile(url_file) else ""
    if not url:
        fails.append("no published URL in state/ARTIFACT.url (write LOCAL-ONLY <path> if publishing failed)")

for f in fails:
    print("FAIL " + f)
print("PASS %d findings files" % len(files) if not fails else "FAIL %d problems" % len(fails))
sys.exit(1 if fails else 0)
PY
