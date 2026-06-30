# web-ext — intentful browser extension (Phase E1, the friction layer)

The warm, instant, host-safe half of website blocking. Renders the engine's
decision in-browser; for this first slice the "decision" is a hardcoded dev armed
set so it runs with **no backend, no cert, no SIP, no VM**. Architecture +
rationale: [`../PHASE-E.md`](../PHASE-E.md); decisions: `../DECISIONS.md`
(ADR-0003 dev-guard, ADR-0004 web-blocking).

## What it does

- Redirects off-lane **top-frame** navigations to **`x.com` / `instagram.com` /
  `facebook.com`** to a warm `blocked.html`, rendered per **ADR-0017 zone**: a host on the
  **block list** (`lane.walls`) is the **wall** ("you asked to keep this shut", escape only);
  everything else is the gray **one-breath** (an 8s breathing "open anyway", then it opens).
  _youtube deferred — its Google-SSO redirect hop would break the dev's own login (ADR-0003)._
- **Passes the plumbing:** `accounts.*` / `login.*` / `oauth*` / `sso.*` hosts are
  always allowed (higher-priority `allow` rule), so blocking a brand never breaks its
  sign-in — "gate consumption, pass plumbing" (PHASE-E.md §5).
- **Instant on/off + never-stuck:** uses declarativeNetRequest **session** rules —
  added/removed in one atomic call, effective on the next navigation with no reload,
  and **auto-purged on browser restart** (a crash can never leave a browser stuck
  blocked). Click the toolbar icon to toggle this "session" on/off (stand-in for the
  app starting/ending one); the badge shows `on`.

## Load it (Chrome / Edge / Brave / Arc / any Chromium)

1. Open `chrome://extensions` (or `edge://extensions`, `brave://extensions`).
2. Toggle **Developer mode** on (top-right).
3. **Load unpacked** → select this `web-ext/` folder.
4. Visit `https://instagram.com` → you get the warm interstitial. Visit
   `https://accounts.google.com` → passes through untouched.
5. Click the **intentful** toolbar icon to toggle blocking off/on (badge flips).

One unpacked codebase runs on every Chromium browser. Firefox (AMO) and Safari
(web-extension-in-app) are later packaging steps.

## Connect it to the app (Native Messaging bridge)

The extension asks the macOS app for the live lane over Native Messaging (host
`com.intentful.bridge` — a thin Swift relay, `swift build --product intentful-bridge`).
Until it's registered the extension **falls back** to the hardcoded dev set, so loading it
works either way.

1. `swift build --product intentful-bridge` (from the repo root).
2. Copy the extension's **ID** from `chrome://extensions`.
3. `web-ext/native/register.sh <extension-id>` — installs the host manifest for every
   Chromium browser you have (re-run with `--unregister` to remove).
4. Reload the extension → it now pulls the lane from the bridge.

_Verified end-to-end: the bridge frames/relays the lane and fails open (`focusing:false`)
when there's no lane file. The one remaining wire is the **app writing
`~/Library/Application Support/intentful/lane.json`** on session start/change._

## The live loop (closed ✅ 2026-06-28)

App → `lane.json` → bridge → extension, **live**: the app writes the lane on session
start/change (`SessionViewModel.syncLane` → `LaneFile`); the bridge (`intentful-bridge`) holds
a **persistent `connectNative` port**, watches the file's directory, and **pushes the lane the
instant it changes**; the extension applies it via DNR session rules. A **20 s keepalive ping**
keeps the MV3 worker awake so pushes land; on disconnect it falls back to the dev guard and
retries. Verified bridge-side end-to-end (connect-push + live file-watch + clean exit).

**Never-stuck (self-expiry) ✅** — the app re-stamps a `heartbeat` into `lane.json` every **15 s**
while focusing; the bridge lifts blocking if that stamp ages past a **45 s TTL** (re-checked every
2 s, pushed proactively). So a force-quit/crash can't strand the browser — it auto-unblocks in
~30–45 s. Every failure mode of the TTL biases toward **unblocking** (fail-open), which is the
correct direction for never-stuck; the 3× margin (15 s vs 45 s) means normal use never false-trips.
Override the TTL with `INTENTFUL_TTL`. Verified: blocked → stale-auto-unblock → re-stamp-re-block.

## What it is NOT yet (next increments)

- **"open anyway" is extension-local.** The block page's escape allows the host for the
  session via the service worker; it doesn't yet tell the app (the real 🎟️ ticket /
  engine-owned "allow for session" comes with a command channel back to the bridge).
- **Host path precision** — the page shows the registrable host; path-aware "block `/watch`,
  not `/signin`" (and PSL-correct matching) comes with deeper engine wiring.

## Block page (`blocked.html`) — science-grounded, ADR-0017 zones

Paper + command-field language (ADR-0013 — flat paper, steel-blue accent, hairlines; the legacy
pine/coral orb is retired). Two modes, driven by the redirect's `&mode=` (set from `lane.walls`):

- **`mode=breath`** (gray one-breath) — the **intent is the anchor** (big "focusing on …"), the
  escape is the **hero** ("← back to *&lt;intent&gt;*", carried via `&intent=`), the reflective
  "is this part of it?" is a **quiet subtitle**, and **"open anyway" breathes-disabled for ~8s**
  then enables (the *one-sec* time-delay made visible; honours `prefers-reduced-motion`). The
  escape valve routes through the worker's `allowOnce`. Science: `SCIENCE.md` / `science/03`
  (the escape + delay did the work; persuasive "reflect" text didn't).
- **`mode=wall`** (block list) — warm, self-authored **"you asked to keep this shut"** and the
  back hero **only**; **no "open anyway"** (the web wall escapes by ending the session, never an
  impulse button on a distraction page). Never a punitive red "BLOCKED".

`&secs=` overrides the breath length (default 8). Missing `&mode=` falls back to `breath`
(loss-resistant — an older lane without `walls` still renders sensibly).

## Safari (later — wrapper deferred, shared layer ready)

The `web-ext/` JS/HTML/manifest is the shared layer and is **Safari-compatible as-is**
(declarativeNetRequest + `blocked.html` + MV3). What differs is **transport**: Safari has no
Chrome-style `connectNative` host manifest — native messaging goes through the **containing
app's `SafariWebExtensionHandler`** (`browser.runtime.sendNativeMessage`), so the live-lane
bridge is per-browser. Runbook when we pick it up:

1. `xcrun safari-web-extension-converter web-ext/` → generates an Xcode app wrapping this folder.
2. Sign with your team; in Safari enable **Develop → Allow Unsigned Extensions** (dev) and turn
   the extension on in Settings → Extensions.
3. Port the lane push: the bridge's job moves into the `SafariWebExtensionHandler` (read
   `lane.json`, push to the extension) — `background.js`/`blocked.html` stay shared, unchanged.

## Files

- `manifest.json` — MV3; `declarativeNetRequest` + `storage`; host access scoped to the
  three dev domains only (privacy-minimal).
- `background.js` — asks the bridge for the live lane (falls back to the dev set), renders
  it as DNR session rules, auth carve-out, toolbar re-sync/toggle, reconcile-on-startup.
- `blocked.html` — the science-grounded interstitial (breathing orb; off-ramp hero; locked voice).
- `icons/` — toolbar/store icons (16/32/48/128), generated from the pine·coral master.
- `native/` — the Native Messaging host manifest template + `register.sh` (installs it).

The Swift side of the bridge is `Sources/intentful-bridge/main.swift` (Package target
`intentful-bridge`).
