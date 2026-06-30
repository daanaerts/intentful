#!/usr/bin/env bash
# MCP-GATE Phase 4 dogfood setup. Builds the relay so this repo's .mcp.json can launch
# it, then tells you how to approve it. The committed .mcp.json uses a RELATIVE command
# (.build/debug/intentful-mcp) — Claude Code launches MCP servers with the repo root as
# cwd, so it resolves. Pass --absolute to rewrite it to an absolute path if yours doesn't.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product intentful-mcp
BIN="$(pwd)/.build/debug/intentful-mcp"
echo "built: $BIN"

if [ "${1:-}" = "--absolute" ]; then
  cat > .mcp.json <<JSON
{
  "mcpServers": {
    "intentful": {
      "type": "stdio",
      "command": "$BIN",
      "args": []
    }
  }
}
JSON
  echo "rewrote .mcp.json with the absolute path (local change — don't commit it)."
fi

cat <<'NOTE'

next:
  1. make sure Intentful.app is running (it owns the judge + the island; the relay is dumb).
  2. run `claude` in this repo — the 'intentful' server shows as pending; approve it.
  3. start a focus session in the app, then in Claude start an off-topic task — when Claude
     calls check_alignment, the notch island offers "now / later".

tip: `./mcp/smoke-test.sh` exercises the relay end-to-end without Claude.
NOTE
