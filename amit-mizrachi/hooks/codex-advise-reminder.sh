#!/usr/bin/env bash
# SessionStart: tell Claude that codex_advise exists and when to call it. MCP tools load on demand,
# so without this Claude rarely thinks of it. Silent when Codex was never set up on this machine.
[ -d "${CODEX_HOME:-$HOME/.codex}" ] || exit 0
cat <<'EOF'
# Codex advisor

`mcp__plugin_amit-mizrachi_codex-bridge__codex_advise` gets advice from OpenAI Codex on the work in progress. It takes no arguments: the current conversation is sent automatically. If it is not loaded, load it with ToolSearch (`select:mcp__plugin_amit-mizrachi_codex-bridge__codex_advise`).

On any task that changes code, config or data in more than a trivial way, or that ends in a plan, diagnosis or recommendation, call it:
- after looking around and BEFORE writing code or committing to an approach;
- when stuck, or when changing approach;
- once the work is saved and tested, BEFORE telling the user it is done.

Skip it for questions, lookups and small edits where the next step is obvious. It is separate from any built-in `advisor` tool: having used one does not replace the other. Weigh the advice seriously; when it conflicts with evidence you have, say so and settle it. If the tool fails, say so in one line and carry on.
EOF
