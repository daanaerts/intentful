# Intentful.xcodeproj — Phase 0/1 setup (the interactive steps)

This Xcode project is the signed home for the **Safari Web Extension** (Phase E1-Safari)
and, later, the **E2 system extensions**. It consumes the SwiftPM package at the repo root
as a local dependency, so `swift test` / `intentful-snapshot` / the CLI tools keep working
unchanged.

What's already done (in the repo, builds with `CODE_SIGNING_ALLOWED=NO`):
- The project + Safari extension appex, referencing `../../web-ext/` (single source of the JS).
- Real `SafariWebExtensionHandler.swift` — reads the lane from the app-group container, TTL fail-open.
- `background.js` Safari transport (poll via `sendNativeMessage`); Chrome path untouched.
- App writes the lane into the app group too (`LaneFile.writeShared`).
- Ready-to-use entitlements: `Intentful/Intentful.entitlements`, `Intentful Extension/IntentfulExtension.entitlements`.

The steps below need your Apple account + Xcode GUI (they can't be scripted safely).
**App group (locked):** `A3WF756PG4.eu.intentful` — matches `LaneFile.appGroup` and the handler.

---

## A. Apple Developer portal (~10 min) — developer.apple.com → Certificates, Identifiers & Profiles

1. **Identifiers → +** → App ID **`eu.intentful.app`** (the app). Capabilities: **App Groups**.
2. **Identifiers → +** → App ID **`eu.intentful.app.Extension`** (the Safari appex). Capabilities: **App Groups**.
3. **Identifiers → App Groups → +** → **`A3WF756PG4.eu.intentful`** (description: "intentful IPC").
   Assign it to *both* App IDs above (Edit each App ID → App Groups → Edit → tick the group).
4. Signing can stay **Automatic** in Xcode (it'll generate the dev profiles). You already have the
   **Developer ID Application: Wildflyer B.V. (A3WF756PG4)** cert for release/notarization later.

> (The two NE/sysext App IDs `eu.intentful.filter` / `eu.intentful.dnsproxy` are Phase 2 — skip for now.)

## B. Xcode — graft + capabilities ✅ ALREADY DONE (in the project file)

All of the wiring below was applied directly to `Intentful.xcodeproj` and verified with a
clean `xcodebuild` (compile + link of our SwiftUI app + the Safari appex). You don't need to
do these — they're recorded here so you know what's in place:
- App target now builds **our** SwiftUI app: links the local SwiftPM package product
  **`IntentfulUI`** and compiles `Sources/IntentfulApp/IntentfulApp.swift` (`@main`). The
  generated AppKit stub (AppDelegate/ViewController/Main.storyboard + web resources) is removed.
- App target is **unsandboxed** (`ENABLE_APP_SANDBOX = NO`); the **Intentful Extension** stays
  sandboxed (`= YES`, Safari requires it).
- **Code Signing Entitlements** set: app → `Intentful/Intentful.entitlements`, appex →
  `Intentful Extension/IntentfulExtension.entitlements` (both declare app group `A3WF756PG4.eu.intentful`).
- **DEVELOPMENT_TEAM = A3WF756PG4** on both targets; automatic signing.

The only thing left for you in Xcode: **open `Intentful/Intentful.xcodeproj`**, let it resolve the
local Swift package (automatic), confirm the team shows **Wildflyer B.V.** under Signing &
Capabilities on both targets, and that signing resolves cleanly (the App IDs + app group from
Step A make this just work). Then proceed to C.

## C. Build & verify in Safari

1. **Run** the **Intentful** scheme from Xcode (⌘R). The real intentful app should launch
   (menu-bar/notch resident — confirm the activation watcher works, i.e. it's unsandboxed).
2. Safari → **Settings → Advanced → "Show features for web developers"**, then
   **Settings → Developer → Allow Unsigned Extensions** (dev), and **Settings → Extensions → enable "intentful"**.
3. Start a session with `x.com` / `instagram.com` on your **block list**. Navigate there in Safari →
   the warm `blocked.html` interstitial should appear (breath vs wall per `walls`).
4. Confirm **Google SSO** still completes (auth allowlist passes), and **fail-open**: quit the app →
   blocking lifts within ~45s (the TTL).

Notes:
- **Run the *signed* app for Safari** (⌘R from Xcode, or open the built `Intentful.app`). Only the
  signed build carries the app-group entitlement, so only it can write `lane.json` into the group
  container the Safari handler reads. `bundle-app.sh` (ad-hoc signed, no entitlement) won't drive Safari.
- Safari polls (on navigation + a 30s alarm), so it's slightly less instant than Chrome's live push — expected.
- Chrome continues to work via `intentful-bridge` exactly as before; nothing here changes that path.
- `bundle-app.sh` stays the quick SwiftPM-only path for snapshot/enforcement iteration (no signing).

**Status: A done · B done (in the project, signed build verified) · C is yours — run + enable + verify.**
