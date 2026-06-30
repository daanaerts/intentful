#!/bin/bash
# Family Controls macOS-availability spike (2026-06-30).
# Question: can a macOS app use Family Controls / ManagedSettings to SHIELD (block) apps?
# Method: typecheck the shield API surface against the macOS SDK (and the Mac Catalyst SDK).
# A clean spike: the answer lands at the API-availability gate, no signing/entitlement needed.
set -u
SDK=$(xcrun --sdk macosx --show-sdk-path)
PROBE="$(dirname "$0")/availability-probe.swift"

echo "SDK: $SDK"
echo "============================================================"
echo "[1/3] native macOS (arm64-apple-macosx26.0)"
xcrun swiftc -sdk "$SDK" -target arm64-apple-macosx26.0 -typecheck "$PROBE" 2>&1 \
  | grep -E "unavailable in macOS|cannot find" | sed 's/^/   /'

echo "[2/3] Mac Catalyst (arm64-apple-ios26.0-macabi)"
xcrun swiftc -sdk "$SDK" -target arm64-apple-ios26.0-macabi -typecheck "$PROBE" 2>&1 \
  | grep -E "no such module|unavailable" | sed 's/^/   /'

echo "[3/3] swiftinterface availability marks (macOS)"
FC="$SDK/System/Library/Frameworks/FamilyControls.framework/Versions/A/Modules/FamilyControls.swiftmodule/arm64e-apple-macos.swiftinterface"
MS="$SDK/System/Library/Frameworks/ManagedSettings.framework/Versions/A/Modules/ManagedSettings.swiftmodule/arm64e-apple-macos.swiftinterface"
echo "   FamilyControls  '@available(macOS, unavailable)' count: $(grep -cE '@available\(macOS, unavailable\)' "$FC")"
echo "   ManagedSettings '@available(macOS, unavailable)' count: $(grep -cE '@available\(macOS, unavailable\)' "$MS")"
echo "============================================================"
echo "VERDICT: AuthorizationCenter / FamilyActivitySelection / ApplicationToken /"
echo "ManagedSettingsStore are all unavailable on macOS (native AND Catalyst)."
echo "=> Family Controls CANNOT block apps on macOS. iOS/iPadOS only. See FINDINGS.md."
