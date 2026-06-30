# intentful — build plan & status

_Living status board. Updated 2026-06-28._

**What it is:** a native macOS (later iOS) app that gates the computer at the
session boundary — you name your intent, *shape* which apps/sites are part of it,
and everything else gets graduated friction (a warm timed pause, never a wall).
Primary user: ADHD / executive-function. 100% on-device. Consistency over streaks.

**The spine (unchanged):** everything routes through the pure
`SessionEngine.decide(Target) → .open | .wait(s)`. The on-device LLM only
*understands* (kind + minutes); rules + catalog + your picks (+ learning) *build
the lane*; the actuators only *render* `.wait` as friction.

Legend: ✅ done & verified · 🔜 next (safe-tier, on host) · 🔒 dangerous-tier (build in a VM) · 🍎 needs Apple entitlement / signing

---

## ✅ Done

**Core engine (`IntentfulCore`) — 28 tests green**
- ✅ `Target` (app=bundleID / site=domain) + `TargetMatcher` (bundleID + subdomain matching)
- ✅ `SessionEngine`: `decide()`, `setIntent(text)` & `setIntent(intent:plan:)`, timebox → taper (5/2/1) → gentle lock, `finish()`, `allow/disallow/addToSession`, `bumpUsage`
- ✅ `Settings` (frictionDelay 30 / kryptoniteDelay 90 / learned / appUsage), `Consistency` (reclaimed time, best week, X-of-7 — **no losable streak**), `StateStore` (readable JSON), injectable `Clock`

**Intelligence (`IntentfulIntelligence`)**
- ✅ `AppCatalog` (installed incl. Utilities, real icons, running apps), `SiteCatalog`, `Snapper`
- ✅ `HybridIntentParser` — on-device LLM for kind+minutes, rules own the lane, full fallback (**verified end-to-end, ~0.3–0.8s**)

**The flow (SwiftUI)**
- ✅ **Home — the command field** (ADR-0016, supersedes ADR-0009's shelf) — "what are you here to do?" is now a single centered **command field**: you type, the session **assembles itself under it** (duration chip · real app-icon tiles · site globe-chips · ＋), and **↵ starts**. **Clickable duration popover** (5·15·30·custom, ⌘D), **omni-add** (unified app+site type-ahead, ⌘K — the only add path from Home), **history autocomplete** (recall, not a shelf — restores the exact learned lane; ⌘R / ↓), plain corners (debug · 🎟️ · faint `⌘ shortcuts`), full **keyboard layer** (menu-bar `Commands` + hold-⌘ reveal + ⌘/ cheat-sheet, ADR-0014). Favourites/history demoted to **recall + learning** (the `Favourite` model + VM methods stay; the browsable shelf is retired). `Home.swift`; snapshots `1-gate`/`1b-gate-typed`/`1d-home`. Mockup → `mockups/theme-a-home.html`. _Open: a "save as favourite" creation entry (deferred with the shelf)._
- ✅ **Screen B — shaping** — duration rail (+ custom), the **iOS-style app-icon grid** with real macOS icons, pre-pick + **top/running apps default + instant search**, site chips + add, auto-close checkbox, *start intentful session →*. Horizontal slide A↔B.
- ✅ **Focus** — progress ring, done / take-15 / taper, "open right now" allowed-list (add/remove mid-session)
- ✅ **YOU DID IT** (growth, not streaks) · **take 15** (no-shame break) · **friction interstitial** (standard + kryptonite, warm copy)
- ✅ **Persistent HUD** — menu-bar item + floating capsule (both live, shared state)

**Enforcement (app-side, safe-tier)**
- ✅ `AppActivationWatcher` → parks off-lane apps (reversible `hide()`) + the morphing-island notice; **always-on per session**, dev-guard-bounded (see B1.1 — the old menu toggle is gone)
- ✅ `PanicHotKey` ⌃⌥⌘-Esc (global, permission-free) + dismissable panel + usage tracking
- ✅ **Auto-learning** — shaping edits write a per-kind `LearnedMapping`; next session pre-picks your set (verified via probe)
- ✅ **Auto-close = hide** — reversible, no data loss, default-off, excludes Finder/safelist/lane/itself
- ✅ **Detour tracking** — "waited it out" past friction counts a detour (Done screen is honest now)
- ✅ **Standing rules — created, not just shown** — `addToStanding`/`promoteClearApp`; Settings `StandingAddSheet` (tier-scoped add-picker, replaces the `＋ add 🚧` stub); **born-in-flow** capture on the clear-space `⋯` (all three tiers) and the island/friction pull (rabbit-hole). Rabbit-holes (`kryptonite`) render as a **strong warm pause**, not a wall (ADR-0008). **⏸ suspend is now enforced** — `suspendStanding()` auto-hides suspend-listed apps at session start + they're skipped on the clear screen. **28 tests green.** 🔜 per-rule hard-wall opt-in escalation.
- ✅ **Block list is always-on + intentful is a menu-bar/notch resident (ADR-0019, 2026-06-30)** — `kryptonite` is a **STANDING wall**: `decide()` checks it *before* the phase guard, so it bites even **idle / in companion mode** (everything else still flows freely with no session). Still **dev-guarded** — *armed* block-list items actually hide/quit, the rest shadow-log ("would block"). And **⌘Q now HIDES the window** (drops to `.accessory`), it does **not** quit — the menu bar + notch + always-on wall keep running; the real exit is **"quit intentful"** in the menu bar. Single `Window(id:)` scene + `reveal()` / `RevealReceiver`. Force-quit-resistant **watchdog daemon explicitly deferred**. **71 core tests green.**

**Plumbing**
- ✅ Tooling: `intentful-cli`, on-device-LLM probe, snapshot renderer (PNG)
- ✅ Copy: retired "holding the space" → "start intentful session" / "focusing on"
- ✅ Mockups (browse via `mockups/gallery.html`; legacy index/shaping/standing-rules mocks retired, theme-a equivalents TODO), README

---

## 🔜 Next (safe-tier, on host)

- 🔜 **Runtime-verify the activation watcher + auto-close** live (toggle on → off-lane app → friction fires; toggle auto-close → others hide)
- ✅ **Inline shaping + per-intent learning** (AI-SHAPING S1–S3, ADR-0009) — the lane is shaped **inline under the home input** ("✦ shaped this", real icons, one-tap `start`, `shape it →` escape), not a settings screen every time. Learning is now **per-intent** (`intent:<norm>` key) **+ per-kind**, with **fuzzy** (Sørensen–Dice ≥ 0.6) reuse for near-identical intents. `ShapedLane{plan,confidence,source}` resolver in `IntentfulCore` (pure, 6 new tests; **34 green**). Instant rules+learned paint → quiet debounced LLM refine. _Remaining: category-tag cold-start (S4) + the native-LLM feel (streaming reveal); site recall (S5) blocked on per-intent site history._
- 🔜 Onboarding (first-run: pick kryptonite + always-allow, default free-play length)
- 🔜 Weekly reflection view (reclaimed time, lapses by time of day)
- 🔜 Polish: auto-hide the main window when a session starts (capsule takes over), confetti on done

---

## 🔒 Dangerous-tier — friction **and** block together (full detail: `ENFORCEMENT.md`)

**Reframe (2026-06-27):** friction (warm timed pause) and block (won't open this
session) are **one `decide()` result, two renders** — built together at every
tier. The real difficulty axis is enforcement *strength*, not friction-vs-block.
Sequenced easiest/safest → most-dangerous; each rung ships both policies.

- ✅ **A — spine:** `AccessDecision.block` + `decide()` (`.hard`/"not this session" → `.block`); `Plan.blocked` lane (tolerant decode); `blockForSession`/`allow` lift. **28 tests green**, whole package builds, CLI/friction unregressed. _(ADR-0008: the standing rabbit-hole list `kryptonite` now → strong warm pause `.wait(kryptoniteDelay)`, not `.block`; `.block` is the future per-rule hard-wall opt-in.)_
- 🚧 **B — tier 1 (host-safe, the big win):** real friction **and** block for apps via the activation watcher — no lockout risk, reuses proven hide/quit. Tuning the *feel* together is the open work.
  - ✅ **B0 — dev guard (blast-radius limiter):** enforcement can only disrupt an **armed allowlist** (Preview/Calendar/Steam · yt/ig/x); all else is **shadow-logged** in the 🛠 debug screen (deduped, no spam, one-tap arm/disarm). Built *before* any hide/block, so the disruptive work is born safe. `DevGuard.swift`; ADR-0003.
  - ✅ **B1 — hide-on-activation + cards:** off-lane armed app → `app.hide()` (the pause now *bites*) → **pause card** (`.wait`: ring + countdown → auto-release `unhide`) or **"not this session" hold card** (`.block`: no ring, no "add", held; escapes = 🎟️/back/panic). `Friction` result type; `presentPause`/`presentHold` in `Enforcement.swift`. Snapshot `8b-not-this-session`.
  - ✅ **B1.1 — always-on:** removed the manual "friction enforcement" menu toggle — enforcement runs every session (the dev guard bounds it); panic is now a *per-session* escape, re-armed by `start()`. Menu shows a status line. ADR-0003 update.
  - 🚧 **B2 — feel tuning:** dim level, card size vs full-bleed, timing, copy, unhide-and-foreground on release, panic-unhides; the heavy iteration pass.
    - ✅ **native "ambient" register (ADR-0007):** the over-the-work surfaces (capsule, block toast, friction/block cards) now read as macOS system surfaces (Dynamic-Island pill · notification banner · material alert) instead of the branded green world — `Theme` ambient tokens + `.ambientCard()` (reduce-transparency-aware) + `AmbientButtonStyle`; `Orb` honours reduce-motion. Destination screens (Gate/Shaping/Focus/Done) keep the green world. Snapshots: `6-capsule`, `8c-block-toast`, `7-friction`, `8b-not-this-session`.
- ⏸ **C — Tart VM substrate — PAUSED 2026-06-28** (VM work dropped until one of us flags it's needed; the default-`.allow()` dev-guard bounds the content filter safely on the host — ADR-0003). _Image (`intentful-golden`) stays ready for tier-D / sysext-lifecycle work._
- 🔒 **D — tier 2 (VM only):** `CGShieldingWindowLevel` true shield (+ optional `CGEvent` hotkey-swallow) → strong friction **and** block for apps.
- 🔒 **E — tier 3: website friction & block — REVISED 2026-06-27 (deep research → `PHASE-E.md`, ADR-0004).** Two renderers of one decision: a **`NEFilterDataProvider` system filter + `NEDNSProxyProvider`** robustness floor (browser-independent, atomic-disable) **and** an **MV3 extension** friction layer (instant + never-stuck via DNR session rules), over **Native Messaging** (not a loopback bridge). Never-stuck = session-end-time *inside* each enforcer (self-expiry); SSO-safe = "gate consumption, pass plumbing" + an always-pass auth allowlist (fixes the YouTube-blocks-Google-login case). Merges the old site-half of F. Seq: E0 dev-guard-for-sites → E1 extension (host) ✅ **first slice VERIFIED in real Chrome 2026-06-28 — instant, no-lag block + warm interstitial** (`web-ext/`, blocks x/ig/fb via DNR session rules); **the live loop is CLOSED** — app `SessionViewModel.syncLane`→`LaneFile` writes `lane.json` (engine verdicts over the armed set + the active intent); `intentful-bridge` holds a persistent `connectNative` port, watches the file, and pushes changes live (20 s keepalive); the extension renders them. Block page is science-grounded (`science/03`+`09`: off-ramp is the hero, re-anchored to the intent, breathing-orb pause, quiet "open anyway"). Icons shipped. **Never-stuck self-expiry ✅** — app re-stamps a `heartbeat` every 15 s; bridge lifts blocking past a 45 s TTL (fail-open; force-quit auto-unblocks in ~30–45 s). _Remaining: engine-owned "open anyway"._
  - ✅ **E1-Safari — VERIFIED in real Safari 2026-06-30 (solid, consistent block + warm interstitial).** Real **Xcode project** `Intentful/Intentful.xcodeproj` (wraps the SwiftPM package as a local dep; `swift test`/snapshots untouched), generated via `safari-web-extension-converter` referencing `web-ext/` (single source). App target = our SwiftUI app (links `IntentfulUI`, `@main` = `Sources/IntentfulApp/IntentfulApp.swift`), **unsandboxed**; Safari appex sandboxed; both share app group **`A3WF756PG4.eu.intentful`** (team Wildflyer). App mirrors the lane to the app-group container (`LaneFile.writeShared`); `SafariWebExtensionHandler` reads it with the bridge's TTL fail-open. **Two Safari restrictions broke the Chrome design and forced a different render (see PHASE-E §6c):** (1) Safari **ignores DNR `redirect`** — the rule installs but never fires; (2) Safari **blocks a content script from navigating the page to an extension URL**. So Safari enforces via a **content script** that reads the lane from a `chrome.storage.local` cache (worker-independent — Safari's MV3 worker is idle-prone, which made a live round-trip racy/laggy) and asks the **background to navigate the tab with `chrome.tabs.update`** (privileged → allowed) to `blocked.html`. Chrome path (DNR session rules) unchanged. Signed/notarizable; runs from the signed build (not `bundle-app.sh`, which lacks the entitlement). _Remaining: strip the dev "Allow Unsigned Extensions" need at distribution; engine-owned "open anyway" for Safari (DNR allow doesn't apply there)._
  - → E2 system filter (the system-wide floor; VM dev loop — un-paused 2026-06-30). _Field note: **managed Chrome blocks unpacked/3rd-party extension installs entirely** → reinforces E2 as the universal floor (some users can't install the extension at all)._
- 🔒 `SMAppService` launch-at-login (boot-loop risk → VM)
- 🍎 **F — tier 4 (entitlement):** Family Controls `ShieldConfiguration` (apps) — OS-level app shield. _(The site-filter half of F folded into E2 above.)_

---

## 🍎 Entitlement / distribution

- 🍎 Network Extension entitlement + system-extension approval + notarization (ship the web filter)
- 🍎 Safari Web Extension (signed, App Store path)
- 🍎 Family Controls (app-side hard block) — opt-in only, never default
- 🍎 **App Store vs Developer ID** — closing other apps + system extensions rule out the sandbox → Developer ID
- 🍎 **iOS port** — shared `IntentfulCore`; enforcement via FamilyControls/ManagedSettings/DeviceActivity (a *shielded* experience vs mac's *friction*)

---

## Open decisions
- **auto-close = hide (recommended) vs quit** — leaning hide.
- ~~**Learning granularity** — per-kind → per-task~~ **resolved (ADR-0009):** both, with fuzzy per-intent reuse. Open: tune the Dice threshold τ=0.6 against real intent pairs.
- **Distribution** — Developer ID (deep features) vs App Store (limited). Likely Developer ID.

_Full design rationale: the 7-agent synthesis in git history; ongoing notes in the agent's memory. Mockups are the design source of truth; `intentful-snapshot` renders SwiftUI screens to PNG for review._
