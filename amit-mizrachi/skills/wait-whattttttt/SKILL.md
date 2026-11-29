---
name: wait-whattttttt
description: "Stop. I was away and forgot all of it: bring me up to speed on the whole conversation."
disable-model-invocation: true
---

Wait, I have been away for a day or two and I forgot what we are working on. Bring me up to speed on this entire conversation, from the first message until now - not only the last answer.

Do not dig. Run no tools, read no files, run no queries. Use only what is already in this conversation (including any summary of earlier, compacted context). If something is not clear from the conversation, say that it is not clear. Do not go and check.

Write it like this:

1. **Bottom line** - one short paragraph: what we are trying to do and where it stands now.
2. **The problem** - what issue we are solving and why it matters. Two or three sentences.
3. **What we did** - the main steps and results so far, in order, at most about six bullets. Skip the dead ends unless they still matter.
4. **Decisions** - what we chose, and what we ruled out, in one line each.
5. **Action items** - what is still open, most important first. For each: who does it (me or you), the next concrete step, and what it is waiting on. Give full links to PRs, artifacts and tickets.

Keep it short: I want to get back to work, not read a log. Talk in ASD-STE100 Simplified Technical English, and use the ubiquitous language from `GLOSSARY.md` (follow `GLOSSARY-MAP.md` to the right one if the repo has more than one).
