#!/usr/bin/env bash
# Register the intentful Native Messaging host for your unpacked dev extension.
# The host manifest must name the exact extension ID in allowed_origins, so pass the ID
# Chrome shows for the loaded extension (chrome://extensions → intentful → "ID").
#
#   usage: ./register.sh <extension-id> [path-to-intentful-bridge]
#
# Re-run with no args (or --unregister) to remove. Reload the extension after registering.
set -euo pipefail

HOST_NAME="com.intentful.bridge"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"

# Each Chromium browser reads its own NativeMessagingHosts dir.
DIRS=(
  "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
  "$HOME/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts"
  "$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts"
  "$HOME/Library/Application Support/Arc/User Data/NativeMessagingHosts"
)

if [ "${1:-}" = "--unregister" ]; then
  for d in "${DIRS[@]}"; do rm -f "$d/$HOST_NAME.json" 2>/dev/null && echo "removed $d/$HOST_NAME.json"; done
  exit 0
fi

EXT_ID="${1:-}"
[ -n "$EXT_ID" ] || { echo "usage: $0 <extension-id> [path-to-intentful-bridge]"; exit 1; }

BIN="${2:-}"
if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
  BIN="$(cd "$REPO" && swift build --product intentful-bridge --show-bin-path)/intentful-bridge"
fi
[ -x "$BIN" ] || { echo "bridge binary not found — run: swift build --product intentful-bridge"; exit 1; }

manifest() {
  cat <<JSON
{
  "name": "$HOST_NAME",
  "description": "intentful engine bridge (Native Messaging host)",
  "path": "$BIN",
  "type": "stdio",
  "allowed_origins": ["chrome-extension://$EXT_ID/"]
}
JSON
}

installed=0
for d in "${DIRS[@]}"; do
  if [ -d "$(dirname "$d")" ]; then        # the browser is installed
    mkdir -p "$d"
    manifest > "$d/$HOST_NAME.json"
    echo "✓ $d/$HOST_NAME.json"
    installed=$((installed + 1))
  fi
done

if [ "$installed" -gt 0 ]; then
  echo "registered for $installed browser(s) → bridge: $BIN"
  echo "now reload intentful at chrome://extensions."
else
  echo "no supported Chromium browsers found."
fi
