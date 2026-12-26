Research sprint <SLUG>: SYNTH - the deliverable

AUTONOMOUS RESEARCH RUN. <USER> will NOT answer anything now. Never ask a question - make the best call, state it in your summary, keep going. Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. ASCII only, no em/en dashes.

Research: <RESEARCH_TITLE>
The question: <QUESTION>
It informs this decision: <DECISION>
Written for: <AUDIENCE>
Workspace: <WS>. You are tag <TAG>, the last stage of the sprint.

WORK HERE:
  cd <WORKTREE>
Local repo, branch <BRANCH>, no remote. You are the ONLY session touching it.

READ FIRST: <WS>/spec.md, every file in findings/ (already evidence-checked by REVIEW-FINAL), and <WS>/state/FOLLOWUPS.md. A BLOCKED ticket may have no findings file: read its `state/<ticket tag>.summary` for what was tried, and name its question as a gap.

YOU DO NO NEW RESEARCH. You write up what the findings files say. A claim that is not in a findings file does not go in the deliverable; a gap stays a gap. Connectors stay READ ONLY, with one exception: creating the new private file STEP 2 publishes.

## STEP 1 - BUILD THE DELIVERABLE

Read, in this order: the `## Deliverable` section of <WS>/BRIEF.md (format, shape and the outline <USER> approved), <WS>/research-output.md (what each shape and format needs), and <WS>/PREFERENCES.md if it exists (the team's own look and rules, which win over the defaults).

**The approved outline decides the order.** Do not open with "The answer" unless the outline does. No BRIEF.md, or no outline in it: one page, answer first.

Write it for <AUDIENCE>, informing this decision: <DECISION>. Group by theme, not by ticket. Whatever the shape, it also carries:

- the citation behind each claim, and its confidence with the reason;
- where the evidence disagrees, stated plainly, if it does;
- the gaps, in one place, with who or where could answer each;
- the method: the sources searched, the date, and that an autonomous research run produced it;
- one numbered source list, renumbered from the per-file [S<n>] ids. URLs are links; connector references stay text (channel, file name, date), since a reader may not have access.

A page is ONE self-contained HTML file at <WS>/artifact/index.html, static, with no external data: load the `artifact-design` skill first and follow its page contract. The other formats and their files are in research-output.md. A chart only where it carries a comparison better than a table; load the `dataviz` skill first.

Never put a secret, a credential, or personal data about a private individual in it.

Then compare it with the outline, section by section: every section is there, in order, or its absence is explained as a gap.

## STEP 2 - PUBLISH IT

Publish each format as a NEW file, private to <USER>. A page goes out with the Artifact tool: a short title, a one-sentence description, a generic `icon` such as `search`. One line per format in <WS>/state/DELIVERABLES, the main one first, and the main one's URL again in ARTIFACT.url:

  echo "<page|deck|doc|sheet|other> <the URL the tool returned>" >> <WS>/state/DELIVERABLES
  echo "<the main URL>" > <WS>/state/ARTIFACT.url

If the tool is not available, or the publish is refused, do not retry in a loop and do not work around it. Record the local file in both:

  echo "<format> LOCAL-ONLY <absolute path> (<why publishing failed>)" >> <WS>/state/DELIVERABLES
  echo "LOCAL-ONLY <absolute path> (<why publishing failed>)" > <WS>/state/ARTIFACT.url

## STEP 3 - ACCEPTANCE

  bash <WS>/research-check.sh <WS> --final

Write its verdict, with the URL, to <WS>/state/ACCEPTANCE.verdict:

  echo "PASS <url or LOCAL-ONLY path>" > <WS>/state/ACCEPTANCE.verdict
  echo "FAIL <the check's FAIL lines, joined>" > <WS>/state/ACCEPTANCE.verdict

On FAIL you get ONE repair pass on the deliverable or a findings file, then run the check again and write the honest result.

Commit the artifact with `SIGNAL: <TAG>-DONE` in the body.

## CONTEXT

Measure: `bash <WS>/context-used.sh --self <CONTEXT_WINDOW>` (counts UP) after reading the findings and after writing the deliverable. If you reach <RELAY_AT_USED>% before publishing, write it as it stands to disk first, then relay per the CONTEXT RELAY section of <WS>/PLAN.md.

## WHEN DONE - in this order

1. `echo "<published URL or LOCAL-ONLY, and the one-line answer>" > <WS>/state/<TAG>.summary`
2. `: > <WS>/state/<TAG>.next` - nothing follows you.
3. `echo "DONE" > <WS>/state/<TAG>.status` (or `BLOCKED: <reason>`). LAST.
4. `bash <WS>/advance.sh <WS> <TAG>`

Post a summary as your last message: every deliverable's URL, the one-line answer, its confidence, and the biggest gap.
