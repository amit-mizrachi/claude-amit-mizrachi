#!/usr/bin/env python3
"""night-sprint session facts - the model, its window and the context lines, resolved once.

  session-facts.py <FACTS_ENV> [--derive <DIR>]
  session-facts.py --reserved <VARS_FILE> ...

Reads <FACTS_ENV>, resolves MODEL, CONTEXT_WINDOW, AUTOCOMPACT_PCT, WARN_AT_USED, RELAY_AT_USED
and CEILING_USED, refuses a set that cannot work, and writes every resolved value the user's
lines did not already hold verbatim into one generated block at the end of the file, so render.sh
(which reads facts.env, never the one-value files) fills <CONTEXT_WINDOW> and the rest from the
same numbers the scripts use. A line the user wrote is never rewritten: when its value normalizes
differently (`030`), the normalized one goes in the block, and every reader of facts.env takes
the last line for a key. The block is ignored on input and regenerated on every run, so editing a
user line and running again takes the edit, and running twice on the same input changes nothing.
With --derive it also writes each key as a one-value file into <DIR>. Prints the resolved
KEY=VALUE lines. Exit 1 with one line on stderr when the set is refused.

--reserved refuses every vars file that sets one of the six keys (repos/<key>.env, a per-tag
vars-<TAG>.env). They are sprint-wide: every session runs one model, and the gauge and the rungs
only mean anything against that model's window. A vars file is read after facts.env and wins, so
one stray line would hand a ticket a window or a relay line the resolver never checked.

WHY ONE RESOLVER. bootstrap.sh (every sprint), phase-chain.sh init (a marathon's conductors) and
the research kickoffs (which render a conductor prompt before any bootstrap) all need the same
answer. When only bootstrap's own Python knew it, the derived window never reached the renderer
and the phase chain started its conductors on the user's default model.
"""
import os
import re
import sys

# Every sprint session runs on this model, passed in --settings by agents.sh. Without it a session
# takes the user's default model, usually the 200k one, where a fresh session with a full tool and
# skill list starts about 40% full, already past the relay line.
DEFAULT_MODEL = "opus[1m]"
# Claude Code compacts a session at AUTOCOMPACT_PCT of its window. The session's own rungs sit
# below it so a session hands off while it still holds the reasoning a handoff writes down;
# compaction is only the backstop for one that missed its line.
DEFAULTS = {"AUTOCOMPACT_PCT": "30", "WARN_AT_USED": "20", "RELAY_AT_USED": "25", "CEILING_USED": "28"}
KEYS = ["MODEL", "CONTEXT_WINDOW", "AUTOCOMPACT_PCT", "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED"]
PERCENTS = ["AUTOCOMPACT_PCT", "WARN_AT_USED", "RELAY_AT_USED", "CEILING_USED"]
BEGIN_TAG = "# >>> resolved by session-facts.py"
END_TAG = "# <<< resolved by session-facts.py"
BEGIN = BEGIN_TAG + " - regenerated on every run, edit the lines above it"
END = END_TAG


class Refused(Exception):
    pass


def user_lines(text):
    """The file without the generated block: what the user (or a kickoff) wrote.

    Refuses a block whose markers do not pair up. Dropping "everything after BEGIN" when END is
    missing would silently delete lines a conductor appended later (TOTAL, for one), so a
    damaged block stops the run instead, and the file is left as it was.
    """
    out, start = [], None
    for n, line in enumerate(text.splitlines(), 1):
        mark = line.strip()
        if mark.startswith(BEGIN_TAG):
            if start is not None:
                raise Refused("line %d opens a second generated block inside the one opened on line %d"
                              % (n, start))
            start = n
        elif mark.startswith(END_TAG):
            if start is None:
                raise Refused("line %d closes a generated block that was never opened" % n)
            start = None
        elif start is None:
            out.append(line)
    if start is not None:
        raise Refused("the generated block opened on line %d is never closed - restore its "
                      "'%s' line or delete the block" % (start, END))
    return out


def parse(lines):
    """KEY=VALUE lines, the last line for a key winning - the rule render.sh and bootstrap share."""
    out = {}
    for line in lines:
        if not line.strip() or line.lstrip().startswith("#") or "=" not in line:
            continue
        k, _, v = line.partition("=")
        k = k.strip()
        if re.fullmatch(r"[A-Z][A-Z0-9_]*", k):
            out[k] = v.strip()
    return out


def whole(key, value):
    # Plain decimal digits only: int() alone takes `3_0` and ` 30`, and the raw string would then
    # reach Claude Code's environment unchecked.
    if not re.fullmatch(r"[0-9]+", value):
        raise Refused("%s=%r must be a whole number in plain digits" % (key, value))
    return int(value)


def resolve(vals):
    """Return the six resolved values as strings, or raise Refused."""
    out = {}
    model = vals.get("MODEL")
    if model is not None and not re.fullmatch(r"[A-Za-z0-9._\[\]-]+", model):
        raise Refused("MODEL %r has characters a model id never has" % model)
    window = vals.get("CONTEXT_WINDOW")
    if window is not None:
        window = str(whole("CONTEXT_WINDOW", window))
    if model is None:
        # Legacy rule: a facts.env written before MODEL existed that pins the 200k window meant
        # the 200k model. Anything else gets the default.
        model = "opus" if window == "200000" else DEFAULT_MODEL
    model_window = "1000000" if model.lower().endswith("[1m]") else "200000"
    # The gauge (context-used.sh) cannot read the window off a transcript, so a window that
    # disagrees with the model fires every rung at the wrong moment.
    if window is not None and window != model_window:
        raise Refused("CONTEXT_WINDOW=%s but MODEL=%s runs a %s window - set one to match the other"
                      % (window, model, model_window))
    out["MODEL"] = model
    out["CONTEXT_WINDOW"] = model_window
    pct = {}
    for k in PERCENTS:
        pct[k] = whole(k, vals.get(k, DEFAULTS[k]))
        if not 1 <= pct[k] <= 100:
            raise Refused("%s=%d is not a percent from 1 to 100" % (k, pct[k]))
        out[k] = str(pct[k])
    warn, relay, ceiling, compact = (pct["WARN_AT_USED"], pct["RELAY_AT_USED"],
                                     pct["CEILING_USED"], pct["AUTOCOMPACT_PCT"])
    if not warn <= relay <= ceiling:
        raise Refused("the rungs must climb: WARN_AT_USED=%d <= RELAY_AT_USED=%d <= CEILING_USED=%d"
                      % (warn, relay, ceiling))
    # Compaction throws away the reasoning the handoff was meant to write down, so every rung,
    # the no-progress ceiling included, has to fire first.
    if ceiling >= compact:
        raise Refused("CEILING_USED=%d is not below AUTOCOMPACT_PCT=%d - a session would compact "
                      "before it is made to hand off" % (ceiling, compact))
    return out


def reserved(paths):
    bad = []
    for path in paths:
        if not os.path.isfile(path):
            sys.stderr.write("session-facts: FAILED - no %s\n" % path)
            return 1
        with open(path) as fh:
            held = parse(fh.read().splitlines())
        bad += ["%s sets %s" % (path, k) for k in KEYS if k in held]
    if bad:
        sys.stderr.write("session-facts: FAILED - %s; the model, its window and the context lines are "
                         "sprint-wide, set them in facts.env only\n" % "; ".join(bad))
        return 1
    return 0


def main(argv):
    if len(argv) >= 3 and argv[1] == "--reserved":
        return reserved(argv[2:])
    if len(argv) not in (2, 4) or (len(argv) == 4 and argv[2] != "--derive"):
        sys.stderr.write("usage: session-facts.py <FACTS_ENV> [--derive <DIR>]\n"
                         "       session-facts.py --reserved <VARS_FILE> ...\n")
        return 2
    path = argv[1]
    if not os.path.isfile(path):
        sys.stderr.write("session-facts: FAILED - no %s\n" % path)
        return 1
    with open(path) as fh:
        text = fh.read()
    try:
        mine = user_lines(text)
        vals = parse(mine)
        out = resolve(vals)
    except Refused as e:
        sys.stderr.write("session-facts: FAILED - %s\n" % e)
        return 1
    add = [k for k in KEYS if vals.get(k) != out[k]]
    lines = mine + ([BEGIN] + ["%s=%s" % (k, out[k]) for k in add] + [END] if add else [])
    new = "\n".join(lines) + "\n" if lines else ""
    if new != text:
        tmp = path + ".tmp"
        with open(tmp, "w") as fh:
            fh.write(new)
        os.replace(tmp, path)
    if len(argv) == 4:
        for k in KEYS:
            with open(os.path.join(argv[3], k), "w") as fh:
                fh.write(out[k] + "\n")
    for k in KEYS:
        print("%s=%s" % (k, out[k]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
