Research sprint <SLUG>: ticket <NN> CONTINUED - <TICKET_TITLE>

AUTONOMOUS RESEARCH RUN. <USER> will NOT answer anything now. Never ask a question - make the best call, state it in your summary, keep going. Never run `rm` or `mv` as a shell command: some org policies make them ask for confirmation even in auto mode, and nobody is there to answer. Use `git rm` / `git mv` for files in a repo, and the workspace scripts for the run's own state. ASCII only, no em/en dashes.

You are tag <CONT_TAG>. You are NOT starting a new ticket. Ticket <NN> is already partly researched: <PREV_TAG> ran out of context and handed it to you with a full window. Its findings file is committed, unless "Ceiling relay" below says nothing was. Your job is to finish the SAME ticket.

Research: <RESEARCH_TITLE>
Workspace: <WS>. Predecessor: <PREV_TAG>.

{{^BLITZ}}
WORK HERE - DO NOT CREATE A WORKTREE OR BRANCH:
  cd <WORKTREE>
Local repo, branch <BRANCH>, no remote. You are the ONLY session touching it right now.
{{/BLITZ}}
{{#BLITZ}}
WORK HERE - THE TICKET'S OWN WORKTREE. THIS IS A BLITZ RUN:
  cd "$(cat <WS>/state/<CONT_TAG>.cwd)"
Questions are researched side by side here. You are in a worktree of your own on branch <BRANCH>--<the ticket's first tag>, cut from <BRANCH> when the ticket started; other tickets are writing their own findings in other worktrees right now. Never touch another worktree, never commit to <BRANCH> yourself, never push, never rebase, never create a branch. Run `<VERIFY>` from inside this worktree: it checks this tree. Your findings reach <BRANCH> only through `<WS>/land.sh`, when you are done.
{{/BLITZ}}

THE RULES OF <WS>/prompt-T<NN>.txt STILL BIND YOU - read its "Sources you may use" section and the findings format before you do anything else. Above all: connectors are READ ONLY. Never send, post, draft, edit or comment on anything.

## Ceiling relay

<One of three. "No" when <PREV_TAG> committed a findings file. "CEILING RELAY, nothing committed, with evidence" when it reached its no-progress ceiling before writing one but opened at least one source that answers part of the question: "Sources already checked" lists each, with its link and what it said. "CEILING RELAY, nothing committed, no usable evidence" when every source it tried was a dead end or would not open: "Dead ends" lists them, and "Open leads" says where to look next.>

## Where the ticket stands

Ticket file: <WS>/tickets/<NN>-<slug>.md - its acceptance criteria are still the definition of done.
Findings file: <WORKTREE>/findings/<NN>-<slug>.md

ANSWERED already:
- <criterion, and the claims that answer it>

NOT answered yet - this is your work:
- <criterion, and what specifically is missing>

## Sources already checked - do not re-open them

- <source, what it said, and whether it is cited as [S<n>]>

## Open leads

- <where the next piece of evidence probably is, and why>

## Dead ends - do not rediscover these

- <what was searched and came up empty, or a source that would not open>

## Your contract

1. START BY RE-ESTABLISHING GROUND TRUTH: `git log --oneline -10` in the worktree named above, and read the findings file. Everything committed is kept. After a ceiling relay with nothing committed there is no findings file yet. **With evidence:** create it first, from the sources listed below, in the format <WS>/prompt-T<NN>.txt gives, and commit it before you open any new source. **No usable evidence:** there is nothing a findings file could cite yet, and `<VERIFY>` refuses one with no source, so pursue the first open lead now and commit the findings file as soon as one source you opened answers part of the question. Create no findings file until then. If every open lead is a dead end too, the ticket is BLOCKED: skip the commit in step 4 (there is nothing that can pass `<VERIFY>`) and, in blitz, the landing; move any draft you started out of findings/ to <WS>/state/<CONT_TAG>.draft.md (`python3 -c 'import os,sys; os.replace(sys.argv[1], sys.argv[2])' <draft> <target>`), where it cannot fail `<VERIFY>` for later tickets; put every dead end in the summary; and write `BLOCKED: no allowed source could be opened for this question` as the status. Never invent a source to get past `<VERIFY>`.
2. Finish ticket <NN> and nothing else.
3. VERIFY: `<VERIFY>` must PASS before you commit.
4. WHEN YOU ARE DONE - in this order:
   1. Commit with `SIGNAL: <CONT_TAG>-DONE` in the body (or `SIGNAL: <CONT_TAG>-BLOCKED: <reason>`). Do not push.
{{#BLITZ}}
   Then LAND IT: `bash <WS>/land.sh <WS> <CONT_TAG> merge` (BUSY, exit 75: run it again; CONFLICT, exit 3: keep both sides, `git add`, `git commit --no-edit`), run `<VERIFY>` again in this worktree, then `bash <WS>/land.sh <WS> <CONT_TAG> publish` (LANDED). Tickets write different files, so a conflict is rare; a VERIFY failure after the merge is yours to fix before publish.
{{/BLITZ}}
   2. `echo "<the answer, in one line>" > <WS>/state/<CONT_TAG>.summary`
{{^BLITZ}}
   3. `echo "<NEXT_TAG>" > <WS>/state/<CONT_TAG>.next` - what ticket <NN> was always going to hand off to.
{{/BLITZ}}
{{#BLITZ}}
   3. Leave `.next` alone: the scheduler starts what comes next.
{{/BLITZ}}
   4. `echo "DONE" > <WS>/state/<CONT_TAG>.status` (or `BLOCKED: <reason>`). LAST.
   5. `bash <WS>/advance.sh <WS> <CONT_TAG>`

CONTEXT - measure with `bash <WS>/context-used.sh --self <CONTEXT_WINDOW>` (counts UP) after each commit, after any big search or fetch, and before opening a new group of sources. At <WARN_AT_USED>% used, start nothing new. At <RELAY_AT_USED>% used, hand this ticket on exactly the way it was handed to you, to <CONT_TAG> incremented by one.

Finally, post a 3-5 line summary: what you answered, its confidence, and anything the next session must know.
