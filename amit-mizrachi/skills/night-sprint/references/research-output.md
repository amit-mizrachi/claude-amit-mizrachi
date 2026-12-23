# Research output: format and shape

Read by `SYNTH`, and by `product-research` when it writes the brief. Two separate choices:
**format** is the file the reader opens, **shape** is the order the content comes in. Any shape
works in any format. Both are in `<WS>/BRIEF.md` under `## Deliverable`, with the outline the user
approved. That outline wins over everything here. With no such section: a page, answer first.

## Shapes

| Shape | Fits | Order |
|---|---|---|
| **Answer first** | one decision with a clear answer | the answer and what it means for the decision; findings by theme; where the evidence disagrees |
| **Current state** | "how does this work today", behaviour, usage | the journey step by step; what each role does; where people get stuck; what is not known |
| **Requests** | what customers ask for | the pattern in two lines; one row per request with who asked, how many, a quote and its status; what repeats |
| **Comparison** | competitors, tools, countries | the side-by-side table; then one section per dimension with what differs and screenshots |
| **Options** | a choice still open | what any option must satisfy; each option with evidence for, against and cost; the open choice, left to the reader |
| **Story** | a talk, a deck, a shared narrative | the situation; what changed or hurts; the evidence, one point at a time; what follows from it |
| **Definition** | something about to be built | context; problem; what success looks like; behaviour and edge cases; open questions |
| **Collection** | clips, resources, templates, examples | the entries, grouped, all with the same fields; no essay around them |

Pick by what the reader will DO with it. A collection or a request list opened with a
five-sentence "answer" makes the reader scroll past it. Mix two when the request has two parts, and
say so in the outline.

**In every shape:** each claim keeps its citation, confidence is stated with its reason, and gaps
are listed in one place. Only their position changes.

## Formats

| `OUTPUT` | Make it with | Main file |
|---|---|---|
| `page` | the `artifact-design` skill, then the Artifact tool | `<WS>/artifact/index.html` |
| `deck` | a slides artifact, or the installed deck skill; else a `.pptx` | `<WS>/artifact/deck.*` |
| `doc` | the docs connector (a doc people can edit and comment on), else a `.docx` | `<WS>/artifact/doc.*` |
| `sheet` | the spreadsheet skill or a sheet artifact, else a `.csv` | `<WS>/artifact/sheet.*` |
| `other` | what the brief describes | `<WS>/artifact/other.*` |

- **Several formats:** build the first one listed fully, then derive the others from it, so they
  never disagree.
- **Deck:** one point per slide, the point as its title, sources in the notes. Not the page cut
  into slides.
- **Doc:** prose and tables a person can edit; no interactive parts.
- **Sheet:** one row per item, one fact per column, a source column.
- **Creating the deliverable is the one write allowed**, and only as a NEW file, private to the
  user. Every existing file, board, channel and record stays read only. When the brief asks to add
  to an existing deck or doc, make a new one and say in the report where it was meant to go.

## Page rules

- Section navigation on the left that stays in view, one short label per section.
- Method and Sources collapsed by default, at the end.
- A process drawn as a flow chart with a lane per actor, not described in a paragraph.
- Rows in a findings or request table open on click: what we saw, why it matters, confidence, sources.
- Every section opens with what it means, then the data. Every number says its unit, its time
  window and what it was measured over.
- Screenshots of competitors where the findings files hold them.
- Plain product language: the feature's name first, technical detail second.
- `<WS>/PREFERENCES.md`, when it exists, holds the team's own look and rules. It wins over this list.
