---
name: product-research
description: Researches a product question end to end with ONE approval from the user. It interviews the user, writes a research brief, and gets it approved; after that it asks nothing again. A background conductor turns the brief into a spec and research tickets (to-spec, to-tickets), runs a night-sprint in research mode that answers each question from the user's connectors and the web with cited sources, checks the evidence, and delivers it in the format and shape the user picked - a page, a deck, a doc or a sheet - back in the session that asked. Use when the user says "product research", "research this", "look into X for me", "competitive analysis", "market research", "what do customers say about X", or wants a question researched from Slack, Drive, email, CRM or the web without supervising it.
argument-hint: "[what to research]"
---

# Product research

One conversation, one approval, then no questions until the result is ready. You run the front
door in the user's session: the interview, the brief, the approval, the launch. Everything after
the approval happens in background sessions that never ask the user anything.

**Needs Claude Code with the `claude` command.** The research runs as background sessions
(`claude --bg`), which a plain claude.ai chat cannot start.

**This skill and every session it starts are READ ONLY on connectors.** They read Slack, Drive,
email, CRM and the rest; they never send, post, draft, edit, comment or react. The one thing the
run creates is the deliverable the brief names, as a new file private to the user.

## 1. Check you can run it - silently

    command -v claude git python3 && claude agents --json --all >/dev/null && echo ready

Then find night-sprint, which ships next to this skill: `<this skill's base directory>/../night-sprint`.
Resolve it to an absolute path - call it `NS` - and confirm `NS/references/research-mode.md`
exists.

If anything fails, stop and say exactly what is missing. Do not interview the user for a run
that cannot start.

## 2. See which sources exist, and what is already known

- **Sources.** List the information sources in your tool list, loaded or deferred: claude.ai
  connectors are `mcp__claude_ai_<Name>__*`, other connectors are `mcp__<server>__*`. A prefix can
  be a bare id: read the server's instructions for its real name, and offer it under that name.
  Web search (WebSearch, WebFetch) is always available.
- **Preferences.** Read `~/claude-research/PREFERENCES.md` if it exists. It holds this team's
  standing rules: the look of the deliverable, which source holds what, how to search it. Never ask
  the user something it answers.
- **Earlier research.** Look in `~/claude-research/*/BRIEF.md` for the same topic. If one covers it,
  say so and offer to build on it; list its workspace as a source.

## 3. Interview - short

If the user has not said what to research, ask in plain text and wait.

Then ONE `AskUserQuestion` call with these four, each with options derived from the topic. **Drop
every question the request already answers** ("make a deck about X" settles the format):

- **Purpose** - what is this for? Always offer **Understand how it works today** beside the
  decisions the topic suggests (whether to build it, what to build first, how to price it). People
  often want the picture before the decision, and a list of only decisions pushes the whole run into
  the wrong frame.
- **Sources** - `multiSelect`. The four most relevant from step 2, with web search first where the
  topic is public. The user can name more through "Other".
- **Output** - `multiSelect`. **Page**, **Deck**, **Doc**, **Spreadsheet**; put the one that fits
  first. "Other" covers the rest (a prompt, a prototype brief, an addition to an existing file).
- **Depth** - Quick: 3 questions, about 30 minutes. Standard: 5 questions, about an hour. Deep: 8
  questions, about 2 hours. Recommend the one the topic needs: "every customer who asked for X"
  is never Quick.

Take the audience from the request; with no sign of one, write "just me" in the brief, where the
user can correct it. A second round only if an answer leaves the question too vague to split into
sub-questions.

**Then try every chosen connector once, before writing the brief:** one small read of the kind the
research needs - search conversations in the support inbox, not just list its teams. A connector
that refuses, is signed out or lacks a permission goes in the brief with the reason and what would
fix it. Found now it costs a minute; found by the third session it costs the run its evidence.

## 4. The brief - the only approval

Pick the slug: the topic in kebab case, at most 40 characters, plus `-<YYYYMMDD>`. The workspace
is `~/claude-research/<slug>/` - add `-2`, `-3` if it exists. **Never under `~/.claude`:**
Claude Code guards writes there, and a background session stops on that prompt with nobody
awake to answer it.

Write `<WS>/BRIEF.md`:

    # <Title>

    **Question:** <one sentence>
    **Purpose:** <the decision it informs, or "understand how it works today">
    **The result will tell you:** <one sentence, in the user's words>
    **Audience:** <who>
    **Depth:** <Quick | Standard | Deep> - <n> questions, <rough duration>

    ## Sub-questions
    1. <one line each, answerable from the allowed sources>

    ## Sources (read only)
    - <each allowed source that answered in step 3>

    ## Not reachable
    - <source - why - what would fix it> (or "None")

    ## Out of scope
    - <what this will not cover>

    ## Deliverable
    **Format:** <page | deck | doc | sheet | other, the main one first>
    **Shape:** <a shape from research-output.md>
    **Outline:**
    1. <each section, slide group, tab or column set, named for THIS topic>

Choose the shape from `<NS>/references/research-output.md`: what the reader will do with the result
decides it. "Answer first" is one shape among several, not the default.

Show the brief in full in your reply. Say plainly: **"After you approve, I will not ask you
anything else. The research runs in the background and I bring the result back here."**
Then ONE `AskUserQuestion` call with two questions:

- "Start the research with this brief?" - **Approve and start**, **Change something**.
- "How should the result be organised?" - the brief's shape first, marked recommended, then the one
  or two others that would also fit, each described by its first section.

Approved with another shape: rewrite the outline to match and start; that is not a second approval.
On a change, revise the brief, show it again, and ask again.

## 5. Start it behind the scenes - no more questions from here

After the approval you never call `AskUserQuestion` again in this skill, and nothing you start
does either.

1. Write `<WS>/facts.env` with the keys `research-mode.md` lists, every value on one line.
   Leave out `TOTAL`; the conductor adds it once the tickets exist. `USER` is the user's first
   name if you know it. `DECISION` is the brief's Purpose line. `OUTPUT` is the Format line,
   comma separated, from `page`, `deck`, `doc`, `sheet`, `other`. `MODEL=opus[1m]`, whatever model
   you run on yourself, unless the user named another. Write `CONTEXT_WINDOW`, `AUTOCOMPACT_PCT`, `WARN_AT_USED`, `RELAY_AT_USED` and
   `CEILING_USED` only when the user set them, exactly as given, and leave out the rest. Then
   resolve them, before rendering anything:

       python3 <NS>/references/session-facts.py <WS>/facts.env --derive <WS>

   It adds whatever you left out: the matching window, compaction at 30% and the rungs
   20 / 25 / 28, to `facts.env`,
   and writes the one-value files the launch below reads its settings from. A non-zero exit names
   the fact it refused; fix that line and run it again.
2. Copy `~/claude-research/PREFERENCES.md` to `<WS>/PREFERENCES.md` if it exists: the background
   sessions read it there. Then write `<WS>/vars-CONDUCTOR.env` with one line: `NS_DIR=<NS>`.
3. Render the conductor's prompt:

       bash <NS>/references/render.sh <WS> <this skill's base directory>/references/conductor-prompt.md <WS>/prompt-CONDUCTOR.txt <WS>/vars-CONDUCTOR.env

4. Launch it from the workspace:

       S="$(bash <NS>/references/agents.sh settings <WS>)" && cd <WS> && claude --bg --settings "$S" -n "ns-<SLUG>-CONDUCTOR" --permission-mode auto "$(cat <WS>/prompt-CONDUCTOR.txt)"

   The settings are the ones every sprint session gets: Remote Control off, the sprint's model and
   its compaction line. They are resolved first and the launch runs only if that succeeded: a
   failed helper must never start a conductor on the user's default model. If it fails, fix what
   it names (usually step 1 was skipped) and run the line again.

5. Confirm it is running: find the row named `ns-<SLUG>-CONDUCTOR` in
   `claude agents --json --all` and write its `sessionId` to `<WS>/CONDUCTOR.session`. **Not**
   into `<WS>/state/`: the runner treats every `state/*.session` as a ticket.

If the launch fails - most often `auto` mode is not available on the account's model - do not
ask what to do. Say what failed and give one command the user can paste into a fresh terminal
to launch the conductor themselves.

## 6. Bring the result back

The user looks here, not in the background sessions. The conductor owns the run; this session owns
telling the user about it. Do no research here and change nothing in `<WS>/state/`.

1. **Say it is launched**, in four lines: nothing more will be asked; the workspace path and
   `claude attach <short id>` to look in; what comes back here (the format, and the rough duration
   from the depth); and that you will confirm once the first question is under way. "Launched" is
   all you know yet, so do not write "running".
2. **Start as a background command**, so its exit wakes you, and end your turn:

       bash <this skill's base directory>/references/follow-run.sh <WS> started

3. **On exit 0**, tell the user in one line that the research is under way. Start the same script
   with `finished`, again in the background, and end your turn.
4. **When that exits 0**, read `<WS>/REPORT.md` and post: every deliverable's link, what it says in
   three sentences, and the gap that matters most. The user should not need to ask where it is.
5. **On exit 1 from either**, read the evidence it printed and say what is stuck in plain words, with
   the one step that unblocks it. A quiet run that is only waiting for a usage limit is not stuck:
   say when it resumes and start the script again.

If the user asks for status in between, answer from `<WS>/state/*.status`: how many questions are
done, which one is in progress.
