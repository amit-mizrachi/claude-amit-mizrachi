#!/usr/bin/env python3
"""night-sprint session facts - the model, its window and the context lines, resolved once.

  session-facts.py <FACTS_ENV> [--derive <DIR>]

Reads <FACTS_ENV>, resolves MODEL, CONTEXT_WINDOW, AUTOCOMPACT_PCT, WARN_AT_USED, RELAY_AT_USED
and CEILING_USED, refuses a set that cannot work, and APPENDS every resolved value the file did
not already hold verbatim, so render.sh (which reads facts.env, never the one-value files) fills
<CONTEXT_WINDOW> and the rest from the same numbers the scripts use. A line the user wrote is
never rewritten: when its value normalizes differently (`030`), the normalized one is appended
below it, and every reader of facts.env takes the last line for a key. Running it twice appends
nothing the second time. With --derive it also writes each key as a one-value file into <DIR>.
Prints the resolved KEY=VALUE lines. Exit 1 with one line on stderr when the set is refused.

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


class Refused(Exception):
    pass


def read_env(path):
    """KEY=VALUE lines, the last line for a key winning - the rule render.sh and bootstrap share."""
    out = {}
    with open(path) as fh:
        for raw in fh:
            line = raw.rstrip("\n")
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


def main(argv):
    if len(argv) not in (2, 4) or (len(argv) == 4 and argv[2] != "--derive"):
        sys.stderr.write("usage: session-facts.py <FACTS_ENV> [--derive <DIR>]\n")
        return 2
    path = argv[1]
    if not os.path.isfile(path):
        sys.stderr.write("session-facts: FAILED - no %s\n" % path)
        return 1
    vals = read_env(path)
    try:
        out = resolve(vals)
    except Refused as e:
        sys.stderr.write("session-facts: FAILED - %s\n" % e)
        return 1
    add = [k for k in KEYS if vals.get(k) != out[k]]
    if add:
        with open(path) as fh:
            text = fh.read()
        with open(path, "a") as fh:
            if text and not text.endswith("\n"):
                fh.write("\n")
            fh.write("# resolved by session-facts.py\n")
            for k in add:
                fh.write("%s=%s\n" % (k, out[k]))
    if len(argv) == 4:
        for k in KEYS:
            with open(os.path.join(argv[3], k), "w") as fh:
                fh.write(out[k] + "\n")
    for k in KEYS:
        print("%s=%s" % (k, out[k]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
