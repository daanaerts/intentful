#!/bin/bash
# Package the IntentfulApp SwiftPM executable into a real Intentful.app bundle.
#
# Why this exists: run via `swift run IntentfulApp`, the GUI binary has no app
# bundle, so `Bundle.main.bundleIdentifier` is nil. The activation watcher's
# self-filter (Enforcement.swift) and auto-close's "don't hide myself" guard
# (SessionViewModel.hideOthers) both depend on a real bundle id. A faithful
# runtime-verify of enforcement therefore needs a proper .app.
set -euo pipefail

CONFIG="${1:-debug}"          # debug | release
# Named "IntentfulDev" (not "Intentful") so this dev build is unmistakable next to the signed
# Xcode build (Intentful.app / eu.intentful.app): distinct .app filename in Finder, distinct
# name in the Dock / ⌘-Tab / menu bar, distinct CFBundleName. They already differ by bundle id
# (.dev) and appex (none here); this makes the difference visible, not just internal.
APP_NAME="IntentfulDev"
# A DISTINCT bundle id from the signed Xcode build (eu.intentful.app). They must differ:
# both apps otherwise claim eu.intentful.app, and LaunchServices/Safari then resolve the Safari
# Web Extension to whichever copy registered last — and this ad-hoc build has no appex, which
# silently breaks Safari blocking. The `.dev` id lets the quick SwiftPM build (enforcement/snapshot
# iteration) coexist with the signed build (Safari/E2). It still has no app-group entitlement, so
# it can't feed the Safari appex — use the signed build for Safari. (PHASE-E §6c.)
BUNDLE_ID="eu.intentful.app.dev"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/$APP_NAME.app"

echo "→ building IntentfulApp ($CONFIG)…"
swift build -c "$CONFIG" --product IntentfulApp >/dev/null
BIN="$(swift build -c "$CONFIG" --product IntentfulApp --show-bin-path)/IntentfulApp"
[ -x "$BIN" ] || { echo "✗ binary not found at $BIN"; exit 1; }

echo "→ assembling $APP_NAME.app…"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$APP_NAME"

# App icon (pine·coral). Generated from mockups/icons via build-icons.sh.
ICON_SRC="$ROOT/Resources/AppIcon.icns"
if [ -f "$ICON_SRC" ]; then
  cp "$ICON_SRC" "$OUT/Contents/Resources/AppIcon.icns"
else
  echo "  (no AppIcon.icns — run mockups/icons/build-icons.sh)"
fi

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>     <string>IntentfulDev</string>
    <key>CFBundleIdentifier</key>      <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>      <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>        <string>AppIcon</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleVersion</key>         <string>1</string>
    <key>CFBundleShortVersionString</key> <string>0.1</string>
    <key>LSMinimumSystemVersion</key>  <string>14.0</string>
    <key>NSHighResolutionCapable</key> <true/>
    <key>LSUIElement</key>             <false/>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS keeps a stable identity for TCC (Accessibility/Automation)
# prompts across rebuilds; without this the app re-prompts every launch.
echo "→ ad-hoc signing…"
codesign --force --deep --sign - "$OUT" >/dev/null 2>&1 || echo "  (codesign skipped)"

echo "✓ $OUT"
echo "  open with:  open \"$OUT\"   (or: open -n \"$OUT\" for a fresh instance)"
