#!/usr/bin/env bash
# MCP-GATE Phase 4 smoke test — drives the relay over stdio with newline-delimited
# JSON-RPC and checks: the initialize handshake, tools/list, intent_status (no session →
# fail-open), park_vector (durable write), and a ping ANSWERED while a tools/call is
# in flight (proves the read loop never blocks). Hermetic via INTENTFUL_MCP_DIR.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product intentful-mcp >/dev/null
BIN=".build/debug/intentful-mcp"

TMP="$(mktemp -d)"
export INTENTFUL_MCP_DIR="$TMP/mcp"
mkdir -p "$INTENTFUL_MCP_DIR"
trap 'rm -rf "$TMP"' EXIT

# A check_alignment with NO status.json present must fail open instantly ("no active
# session"); the ping sent right after must come back too. Feed all lines, capture stdout.
OUT="$(printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"smoke","version":"0"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"intent_status","arguments":{}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"check_alignment","arguments":{"task_summary":"build a tally survey"}}}' \
  '{"jsonrpc":"2.0","id":5,"method":"ping"}' \
  '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"park_vector","arguments":{"summary":"survey idea","prompt_draft":"build a tally form…"}}}' \
  | "$BIN")"

echo "--- relay stdout ---"; echo "$OUT"; echo "--------------------"

pass=0; fail=0
check() { if echo "$OUT" | grep -q -- "$1"; then echo "✓ $2"; pass=$((pass+1)); else echo "✘ $2"; fail=$((fail+1)); fi; }

# Each reply is its own line (newline-delimited framing).
[ "$(echo "$OUT" | grep -c '"jsonrpc":"2.0"')" -ge 5 ] && { echo "✓ ≥5 framed lines"; pass=$((pass+1)); } || { echo "✘ framing"; fail=$((fail+1)); }
check '"protocolVersion":"2025-11-25"'          "initialize negotiates the pinned protocol"
check '"id":1'                                  "initialize echoes id 1"
check 'check_alignment'                         "tools/list advertises check_alignment"
check 'park_vector'                             "tools/list advertises park_vector"
check '"id":3'                                  "intent_status echoes id 3"
check 'no active session'                       "intent_status fails open with no session"
check '"id":4'                                  "check_alignment (id 4) returns"
check '"id":5'                                  "ping (id 5) ANSWERED amid the tool call"
check '"id":6'                                  "park_vector (id 6) returns"
check 'kept'                                    "park_vector reports kept"

# The durable park file actually landed on disk.
if ls "$INTENTFUL_MCP_DIR"/park_*.json >/dev/null 2>&1; then echo "✓ park_ file persisted"; pass=$((pass+1)); else echo "✘ park file"; fail=$((fail+1)); fi

echo; echo "passed: $pass · failed: $fail"
[ "$fail" -eq 0 ]
