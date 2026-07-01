# intentful — architecture decisions

_The canonical, in-repo log of decisions we want to persist and their **why**.
Newest at the bottom; append, don't rewrite history. This file (not an agent's
private memory) is the source of truth for "why is it built this way."_

Format per entry: **context → decision → why → consequences/status.**
Earlier product/architecture decisions also live in `PLAN.md` (the status board),
`ENFORCEMENT.md` (the dangerous-tier plan), and `SCIENCE.md` (coaching-copy authority).

---

## ADR-0001 — Default to zero third-party runtime dependencies _(2026-06-27, accepted)_

**Context.** intentful is welcomed *deep* into people's computers and behaviour
and will eventually run with real teeth (Network Extension, accessibility /
`CGEvent`, a system extension). In that position every third-party runtime
dependency is attack surface, an unauditable supply-chain risk, and an invisible
trust delegation the user can't see. It is a trust/privacy product first.

**Decision.** Default to **zero third-party runtime dependencies.** Prefer Apple
first-party frameworks (Foundation, SwiftUI, AppKit, Network.framework,
NetworkExtension, FamilyControls, FoundationModels, Virtualization.framework) —
on Apple platforms these *are* the robust, mainstream, audited option. Add a
third-party SwiftPM runtime dep only when **all** hold: no first-party
equivalent · genuinely necessary · extremely mainstream + actively maintained ·
permissive license · small enough to audit or vendor. Dev/tooling deps are held
to a lower bar than runtime deps, because they never ship inside the user's
binary.

**Why.** For a product whose entire pitch is trust + 100% on-device, minimal
deps keep the whole thing auditable by one person and shrink the blast radius of
any compromise. SwiftPM has no `dependencies`/`devDependencies` split — make a
dep "dev-only" by attaching it solely to a test target or tooling executable so
it never links into the shipping app.

**Consequences / status.** As of 2026-06-27 the project is at **zero third-party
deps** — every `import` is a local target or an Apple framework; no
`.package(url:)` in `Package.swift`, no `Package.resolved`. Keep it there;
adding a package is a decision that must be justified here.
**Tart** (the VM tool) is **not** a dependency: it's standalone dev tooling
(Homebrew CLI) that never ships and wraps Apple's `Virtualization.framework`.

---

## ADR-0002 — Friction and block are one decision, two renders _(2026-06-27, accepted)_

**Context.** "Slow it down" (warm timed pause) and "block it altogether" (won't
open this session) felt like two features to build. They aren't.

**Decision.** Model both as the **same `SessionEngine.decide(Target)` result**,
rendered by the **same actuator** with a different end-of-countdown policy:
`.wait(s)` → interrupt, pause, **auto-release**; `.block` → interrupt, "not this
session" card, **hold** until session end / 🎟️ ticket / panic. Build both
together at every enforcement tier. Sequence work by enforcement *strength*
(overlay → host-side hide/quit → true shield → OS filter), easiest/safest first,
**not** by friction-then-block. Full plan: `ENFORCEMENT.md`.

**Why.** The marginal cost of `.block` over `.wait` is one enum case + one
branch. The real difficulty axis is the mechanism tier, so that's what we
sequence on.

**Consequences / status.** `AccessDecision` gains `.block`; the per-session "not
this session" set, the always-block list (kryptonite), and `.hard` whole-session
intensity all resolve to `.block`. Product invariant: even `.block` is *"not
this session,"* never an inescapable cage — 🎟️ and ⌃⌥⌘-Esc always dissolve it.
**Block's default action is `hide`** (reversible, no data loss; quit opt-in), and
its UX is expected to be tuned *heavily* — the goal is "you're doing great," not
"some program is nagging me," so the actuator keeps copy/timing/dim/layout
tweakable rather than hardcoded.

---

## ADR-0003 — Disruptive enforcement is developed behind a "dev guard" (armed allowlist + shadow log) _(2026-06-27, accepted)_

**Context.** The actuator (hide/quit/shield apps + sites) is disruptive by
design. While iterating on its *feel*, a single toggle that enforces against
every app on the machine is dangerous — even with a panic key, it's a bad way to
develop, and one wrong default could lock the developer (and later, users) out of
their own apps.

**Decision.** Gate all real enforcement behind a **dev guard**: only targets on a
small **armed allowlist** actually get friction/block. Everything else that
`decide()` would enforce is **shadow-logged** (deduped + counted, surfaced in the
debug screen) and otherwise left completely alone — no disruption, no
notification spam. The guard is **armed by default**; removing it ("enforce all")
is a deliberate, clearly-warned switch. Implemented in `DevGuard.swift` +
`SessionViewModel` and enforced at the `frictionCheck` choke point.

**Why.** Develop the scary part with a deliberately tiny blast radius. Shadow
mode also doubles as a "what *would* this do?" preview — you can watch which apps
would have been paused/blocked before ever arming them. This same pattern
protects Phases D (shield) and E (sites).

**Consequences / status.** First piece of Phase B; built before any hide/block
behaviour exists. Seeded armed set: Preview, Calendar, Steam · youtube /
instagram / x. Promote-from-shadow ("arm") lets you test one app at a time.

**Update (2026-06-27): enforcement is now always-on during a session — the manual
"friction enforcement" menu toggle was removed.** Rationale: with the blast radius
locked to the armed set, a remember-to-enable switch is friction in the wrong
place (you'll forget to turn it on). `enforcementEnabled` defaults `true` and
`start()` re-arms it every session; **panic (⌃⌥⌘-Esc) becomes a _per-session_
escape** (drops friction for the current session, re-arms next `start()`) rather
than a global off-switch. The menu shows a status line, not a toggle. The eventual
*shipping* posture (onboarding / opt-in for real users, vs the armed-set dev
default) is still a separate later decision.

**Update (2026-06-28): the same pattern now gates the E2 web filter (sites) — and
it's a strong enough blast-radius limiter to develop the content-filter *logic* off
the VM.** While developing the website system extension, the *only* domains even
**eligible** to be blocked are a hardcoded armed set (`x.com`, `instagram.com`,
`facebook.com`; **`youtube.com` deferred 2026-06-28** — its Google-SSO redirect hop
is the one that could break the dev's own login, so it returns later behind the auth
carve-out); the `NEFilterDataProvider`'s default verdict is
**always `.allow()`**, so every uncertainty — unknown host, Chrome's IP-only flows,
a logic bug — biases to **allow**. The over-block radius is therefore provably ≤
those domains (+ subdomains, minus the auth carve-out), so a mistake **cannot take
the machine's network down**. Born-safe in `systemext-spike/FilterDataProvider.swift`
(the guard is the first thing `handleNewFlow` does, ahead of an auth-host pass so
blocking a brand never breaks its SSO once youtube returns). **Scope:** this contains the *runtime
over-block* danger that made E2 "VM-only". It does **not** cover the sysext
**lifecycle** risks — macOS-26 "Deletion Impossible" (un-removable sysext) and the
rare fail-closed-if-the-extension-crashes — but both are *recoverable*
(`systemextensionsctl uninstall <team> <bundle>` / disable in System Settings /
reboot), not catastrophic. **Resolved (2026-06-28): VM work is dropped for now.**
Develop the content filter on the host behind the default-`.allow()` guard; the
**shield + `CGEvent`** tier stays VM-only (the guard can't bound a screen-covering
shield). Phase C (VM substrate) is **paused until one of us flags it's needed
again** — for tier D, or to harden the sysext install/uninstall lifecycle. The
CLAUDE.md hard rule is updated to match. (Build order: **E1 browser extension
first** — host-safe, no cert/SIP/notarization — then E2.)

---

## ADR-0004 — Website blocking: a system-filter floor + an extension friction layer, never-stuck by design, gating consumption not plumbing _(2026-06-27, accepted; full research in `PHASE-E.md`)_

**Context.** Phase E (website friction + block) was planned as an MV3 browser
extension + a loopback `NWListener` bridge. A six-stream research fan-out (see
`PHASE-E.md`) — grounded in the founder's two long-standing Freedom pains
(unreliable on/off; "Sign in with Google" broken by blocking YouTube) — showed
that plan is the right *friction* layer but the wrong *robustness floor*, and the
loopback bridge is the wrong transport.

**Decision.**
1. **Two renderers, one brain.** A **`NEFilterDataProvider` system content filter**
   (paired with a **`NEDNSProxyProvider`** name oracle) is the **browser-
   independent robustness floor**; an **MV3 extension** is the **warm friction
   layer** on the dominant happy path. Both only *render* `SessionEngine.decide`
   — the engine stays the single brain (spine unchanged). They are complementary
   **by visibility**: the filter sees only IP + TLS-SNI host; the extension sees
   full URL/path/navigation-type/`Sec-Fetch`/frame-role.
2. **Transport = browser Native Messaging, not a localhost listener.** It's the
   only clean Safari path, its `allowed_origins` allowlist authenticates the
   caller (a raw `127.0.0.1` listener is reachable by any process/web page), and
   it sidesteps Chrome 142 Local Network Access. **This supersedes the
   `NWListener` bridge** in the prior Phase E plan (keep it only as a prototype).
3. **Instant + never-stuck is architectural.** Never persist `blocked = true` as a
   live flag enforced by a running process (Freedom's bug — a stranded system-proxy
   pointer + server-authoritative state ⇒ "stuck on" / "didn't engage"). Persist
   the **session end-time** as the source of truth; put it **inside each enforcer**
   so it **self-expires** even if the UI dies. Use mechanisms whose teardown is
   **atomic/residue-free**: NE `isEnabled=false`/`removeFromPreferences()`, and DNR
   **session** rules (in-memory, auto-purge on browser shutdown — never `dynamic`).
   Add heartbeat/dead-man's-switch + reconcile-on-launch; 🎟️ and ⌃⌥⌘-Esc force-clear
   both layers. (SelfControl's open-source model: blocked = `now > endDate`,
   reconciled by a self-unloading daemon.)
4. **Gate the consumption surface; always pass the plumbing.** A block targets a
   **top-frame, user-initiated, committed navigation to a content path** — never
   the transient auth machinery (redirect hops, OAuth `authorize`/callback bounces,
   subresource cookie-syncs). **Policy is per-(path × intent), not per-apex.** An
   always-pass **identity/auth allowlist sits above any block and a hard block
   cannot override it** (seed list in `PHASE-E.md` §5). Concretely: block
   `www/m/music.youtube.com`, **never blanket `*.youtube.com`**, always-allow
   `accounts.youtube.com`/`accounts.google.com`/`oauthaccountmanager.googleapis.com`
   — so "Sign in with Google" completes its YouTube cookie-bounce untouched.

**Why.** The extension alone reproduces Freedom's "browser-specific & leaky"
weakness (per-browser, per-store, user-disableable, off in incognito, blind to
un-shipped browsers and Electron web content) — so it can't be the floor; the
system filter covers every browser + app at once and disables atomically. The
filter alone is too coarse (host/SNI only — can't tell `youtube.com/watch` from
`youtube.com/signin`, and hands Chrome only an IP) — so the precise consumption-vs-
plumbing classification must live in the extension. The SSO breakage and the
Chrome-IP-only problem are the *same* truth (system layer is coarse, extension is
precise) — which is exactly why you need both, arbitrated by the engine. Browser
privacy engines (Firefox Bounce-Tracking Protection, WebKit ITP) already validate
"classify on intent + dwell, not apex."

**Consequences / status.** Phase E and the old Phase F (`NEFilter`) merge into one
two-renderer plan; resequenced in `PHASE-E.md` §6 (E0 dev-guard-for-sites → E1
extension, host-safe → E2 system filter, VM + entitlement). No `IntentfulCore`
change beyond seeding the auth allowlist; the engine already decides sites
type-agnostically (Phase A `.block`). **VERIFY before building the floor:** the
`NEFilterDataProvider` consumer Developer-ID entitlement path, fail-open behaviour,
and the macOS-26 "Deletion Impossible" deactivation path — all in the Tart VM.
**Rejected:** `/etc/hosts`, PF, local proxy, `NEPacketTunnelProvider` "VPN" (all
leave active residue ⇒ "stuck on"); `NEURLFilter` (macOS-26 URL filter — needs a
developer PIR server + Apple-approved OHTTP relay ⇒ violates 100%-on-device, ADR-0001).

**Update (2026-06-27): E2 feasibility spike — GO (~90%).** The load-bearing VERIFY
(consumer Developer-ID, no-MDM, self-serve entitlement) is **resolved GO**: the NE
content-filter capability is self-serve (Apple DTS forum 67613), has no macOS
MDM/supervision gate (TN3134), and **LuLu** (open source) ships the exact stack as
an existence proof. The full provider + container-app skeleton **type-checks clean
on the macOS 26.2 SDK**; scaffold + drop-in entitlements in `systemext-spike/`,
recipe in `PHASE-E.md` §6b. Two expected gaps before E2 ships: a **Developer ID
Application cert** (paid program; host has only an Apple Development cert) and an
**Xcode project** (SwiftPM + `bundle-app.sh` can't sign/provision a
`.systemextension`). Residual risk is VM-operational only: macOS-26 "Deletion
Impossible" deactivation, the LuLu-style filter-attach regression on 26.2, and
fail-open behaviour — all to be measured in the Tart VM under the panic + watchdog.

---

## ADR-0005 — Apps are always represented by their real icon, never text-only _(2026-06-28, accepted)_

**Context.** Across screens, mockups, and the new enforcement UI, apps were shown
inconsistently — sometimes the real icon (shaping grid, lane tiles, toast, dev
guard, clear-space), sometimes a text name with a glyph stand-in (`✦`) or nothing
(standing-list chips, the add-target search, the "allowed" chip).

**Decision.** **An app is always rendered with its real macOS icon** (compose
`AppIcon(target:)`), never text-only and never a glyph placeholder — everywhere it
appears, in the app and the mockups. Sites (no reliable favicon) are represented by
the globe. An icon may pair with a name label, but the icon is never omitted.

**Why.** Icons are instantly recognizable, especially for ADHD/executive-function
users; consistency makes the whole product feel coherent and trustworthy. A name
alone forces reading + parsing where a glance should do.

**Consequences / status.** Fixed 2026-06-28: standing-list chips (`Settings.swift`),
`AllowedChip` and the add-target search (`Screens.swift`) now use `AppIcon`. Already
compliant: shaping grid, lane tiles, block toast, dev guard, clear-space, debug. The
bypassed overlay card (`Friction.swift`) refers to the app in prose; add the icon if
it's ever revived.

**Amendment (2026-06-30, ADR-0020).** "Sites (no reliable favicon) → globe" is relaxed:
sites now show their **real favicon when one resolves**, falling back to the globe
otherwise. The globe is no longer the canonical site mark — it's the *pending/unknown*
state. Single source of truth: `AppIcon(target:)` routes `.site` to `SiteTileIcon`
(the tile arm, e.g. the island wall/gray block + lane grids), and bespoke globe-wells
use `SiteGlyph(host:size:)` (settings lists, inline chips, omni rows, dev guard) —
both read `FaviconStore`. See ADR-0020 for the fetch/privacy model.

---

## ADR-0006 — Warm, not coddling: no "i've got you" caretaker signaling _(2026-06-28, accepted)_

**Context.** The locked voice is warm + lowercase. But some copy crossed from warm
into **parental/coddling** — e.g. the standing-rule capture "always block this —
i've got you" and "want me to handle YouTube for you." The founder flagged the
"i've got you" signaling as wrong.

**Decision.** Warm **≠** coddling. **No parental "i've got you" / "let me handle it
for you" caretaker signaling.** Treat the user as a capable adult whose agency we
*facilitate* — intentful is a tool they wield, not a nanny protecting a fragile
person. (Consistent with the block UX, where we *facilitate* a contained lapse
rather than take over.) No-shame framing for lapses (e.g. "taking 15, that's okay")
is **fine and different** — it removes judgment, it doesn't coddle.

**Why.** Caretaker framing makes the user passive/dependent and is faintly
patronising; agency-facilitating framing builds durable self-efficacy, which is the
actual goal (consistency + growth, not reliance on the app).

**Consequences / status.** Fixed the flagged copy in `standing-rules.html`
(2026-06-28). Adjacent candidates to review with the founder (not yet changed):
"take a breath — this one's a rabbit hole for you" and the 🎟️ card's "15 min, no
questions." Rule added to `CLAUDE.md` so it governs all future copy.

---

## ADR-0007 — Two visual registers: branded "destination" vs native "ambient" _(2026-06-28, accepted)_

**Context.** intentful's look is one branded world: a full-bleed forest-green
gradient, coral warm-gradient accents, white "glass," rounded SF, the breathing
Orb. That world is *right* for the screens you go to on purpose — but the same
saturated, custom-chrome treatment is wrong for the surfaces that appear **over
the user's live macOS workspace** (the floating capsule, the block toast, the
friction/block cards). Over someone's desktop, a branded panel reads as "a
third-party app is interrupting me" — the exact feeling B2 is trying to avoid —
and, for a trust-first product, over-branded software that intercepts your apps
drifts toward adware optics. (Prompted by the founder: capsule "too branded,
should look a lot more like mac/iOS — like the Dynamic Island.")

**Decision.** Split the visual language into **two registers**, chosen by where a
surface lives:
1. **Destination / ritual** — Gate, Shaping, Focus, Done. These are places you
   *enter deliberately*; the branded green world stays, untouched. It's the
   environment shift that makes a focus session feel like crossing a threshold.
2. **Ambient / citizen** — capsule, block toast, friction/block cards. These
   intrude into the user's workspace, so they must read like **native macOS/iOS
   system surfaces** (Dynamic Island, notification banners, alerts): real
   `.regularMaterial`, system label colors (`.primary`/`.secondary`), default SF
   (`Theme.ui`, not `.rounded`), and exactly **one** restrained brand accent
   (flat `Theme.accent` coral). Warm copy and the 🎟️ ticket survive — identity is
   carried by *words and the one accent*, never by impersonating the OS (see the
   earlier "native in craft, distinctly intentful in identity; never disguise as
   the OS" call). The capsule specifically adopts a Dynamic-Island treatment
   (opaque near-black pill, white text, coral ring).

**Why.** Be a guest where you're in someone's workspace, a destination where they
came to you. Native materials in the intrusive moments reduce the "nagging app"
feeling and the malware-adjacent optics, and respecting the platform (light/dark,
reduce-transparency, reduce-motion) is table stakes for "a capable adult's tool"
(ADR-0006), not a wellness "experience." Model: Raycast — unmistakably branded,
yet feels carved out of the OS.

**Consequences / status.** `Theme.swift` gains an **ambient register**:
`Theme.accent` (flat coral), `Theme.island`, `Radius.banner`/`Radius.island`,
`Theme.ui(_:_:)`, the `.ambientCard()` modifier (material over a faint solid base
— so it's true vibrancy at runtime *and* still legible in `ImageRenderer`
snapshots; honours reduce-transparency), and `AmbientButtonStyle`. `ProgressRing`
gains a `tint`/`track`/`ink` so the ambient cards use the flat accent.
Redesigned: `CapsuleHUD` (Dynamic Island), `BlockToastView` (notification
banner), `FrictionInterstitialView` (material alert — drops the full-green
`.screen()` and the breathing Orb for a calm static SF-symbol badge). `Orb` now
honours reduce-motion. The branded `Theme.warm`/glass tokens and the destination
screens are unchanged. **Removed:** `Theme.capsuleBg` (superseded).

---

## ADR-0008 — The standing "rabbit-hole" list is a strong friction pause, not a wall _(2026-06-28, accepted; **SUPERSEDED by ADR-0017** 2026-06-30)_

> **Superseded.** The standing list is now a **hard wall** ("set aside"), not a 90s
> pause — see ADR-0017 for the re-decision and its science justification (the
> commitment-device case the *founder* explicitly chose for *their own* designated
> list; self-chosen neutralizes the reactance ADR-0008 worried about). The
> born-in-flow capture, the create paths, and the three-tier `StandingTier` plumbing
> below survive; only the *mechanism* (pause → wall) and the *name* (rabbit-hole →
> set aside) changed.


**Context.** The always-block standing list (`Settings.kryptonite`) resolved to
`.block` — a hard wall, escape only via 🎟️/panic (ADR-0002). When we built the
*create* path for it (born-in-flow capture + a Settings add-picker), the founder
asked whether the science prefers a block or friction. It prefers friction:
`SCIENCE.md` §1 / `science/03-friction-and-the-wall.md` — a self-chosen list of
rabbit-holes is the most evidence-backed *restriction* (commitment device, Ariely
2002), but the *mechanism* should be **escapable friction** (*one sec*, PNAS 2023:
~57% fewer opens; the escape "did the most work"); rigid walls provoke reactance
and get circumvented. Guidance: *"default to escapable friction, not walls."*

**Decision.** A standing rabbit-hole renders as the **strong warm pause**
(`.wait(kryptoniteDelay)`, 90s — "this one's a rabbit hole for you"), escapable by
waiting it out or the 🎟️ ticket. **Not a wall.** `decide()` checks the kryptonite
list *first* (it still wins over the lane + safelist — a rabbit-hole is always
slowed), but returns `.wait`, and `finalize()` no longer routes kryptonite into
`Plan.blocked`. The hard wall (`.block`) is **retained as a future opt-in
escalation**, reachable today via `EnforcementIntensity.hard` and per-session
`blockForSession` holds — never the default for a standing rule. UI/voice: the
tier is renamed **"🐇 Rabbit-holes"** (not "block"); in-flow capture is
**"🐢 always slow this down"**.

**Why.** Amends ADR-0002's "standing always-block → `.block`": the marginal-cost
argument stands, but the *default* mechanism for a standing rule should be the one
the evidence supports. Block stays one branch away for the few who pre-commit to
the wall.

**Consequences / status.** `SessionEngine.decide()`/`finalize()` changed; engine
tests updated (rabbit-hole → strong pause, escapable; not in any plan lane) — 28
green. New: `SessionViewModel.addToStanding(_:tier:)` / `alwaysBlock(_:)` /
`promoteClearApp(_:to:)`, `StandingTier`; the Settings `StandingAddSheet`
(tier-scoped add-picker, replaces the `＋ add 🚧` stub); the rabbit-hole pull
capture now lives on the live **island** actuator (`IslandBlock.onAlwaysBlock`;
`BlockToast`/`FrictionInterstitialView` retain it as legacy/snapshot surfaces).
The clear-space `⋯` offers **all three tiers** (`promoteClearApp`). **⏸ suspend is
now enforced**: `suspendStanding()` auto-hides suspend-listed apps at session start
(per-app, regardless of clear-on-start) and `offLaneRunningApps()` skips them, so
the suspend tier is no longer stored-but-dead (test: `decide()` still ignores
suspend — it's a start-time hide, not an access gate). Remaining follow-on: a
per-rule "make this a hard wall" opt-in that re-introduces `.block` for chosen
rabbit-holes.

---

## ADR-0009 — The home is a cultivated "shelf" of favourites, with banked-credit time _(2026-06-28, accepted)_

**Context.** The gate ("what are you here to do?") was calm but thin: a single
input + three transient recents, no persistent starting positions and no view of
what a session *allows*. The founder wanted the home to show your **main moves of
the day** as durable, cultivated items — each with a big pickable glyph, the
member app icons, and time spent — plus recents in the *same* visual language, and
a more discoverable settings entry (the old gear was a tiny top-right glyph).
Three directions were mocked (`mockups/home-{a-shelf,b-tiles,c-launcher}`); the
**shelf** (full-width rows) won over the grid/orb-rail because rows give room for
name + caption-less app icons + time without reading as a dashboard (the anti-feed
ethos), and scale cleanly as favourites grow. Deleted B/C; the survivor is
`mockups/theme-a-spotlight-full.html`.

**Decision.** A new persisted concept **`Favourite`** (`IntentfulCore`): `id`,
`glyph` (user-picked emoji), `name`, `intentText`, `targets: [Target]` (mixed
apps+sites, real bundle ids). Stored as `Settings.favourites` (tolerant-decode,
additive — no version bump, per backend conventions). The home (`GateView` →
`HomeContent`) renders favourites as rows: glyph tile · name · member icons (real
icons via `AppIcon`, globe for sites — **no captions**, ADR-0005) · today's time.
**Tapping a favourite starts a session straight into its lane** (`startFavourite`,
mirrors `start()`), skipping the shaping screen — favourites are one-tap starting
positions; the `⋯` menu edits/removes; the input's "shape it →" still routes to
Screen B for ad-hoc intents. Recents ("pick up where you left off") use the same
row, dimmed/↺, and **exclude intents already pinned as favourites** (`homeRecents`)
so the two sets never echo. Settings/debug/🎟️ move to a **labelled bottom bar**.

**Time = banked credit, never a target.** Per ADR-0006's "warm ≠ coddling" and the
no-shame voice, time-spent shows as additive earned minutes ("6 min today",
`minutesToday(for:)` = sum of today's completed sessions matching the favourite's
name) — **no "X of Y" denominator, no progress bar** (those read as a shortfall);
a favourite with no time today shows **no number at all**. (Mockup explored a
week-total and a live-only-ring variant; founder chose today's banked credit.)

**Why.** Favourites turn the gate from a blank prompt into a cultivable home that
answers "what allows what" at a glance, and one-tap start removes the
"settings-screen-every-time" friction the shaping flow imposed (the deeper fix is
`AI-SHAPING.md`). The spine is untouched: a favourite is just a pre-built `Plan`
fed to the same `setIntent`/`decide()`.

**Consequences / status.** `Favourite` + `Settings.favourites` (tolerant decode);
`SessionViewModel`: `favourites`, `homeRecents`, `minutesToday`, `addFavourite`/
`updateFavourite`/`removeFavourite`, `startFavourite`, `favouriteGlyphs`,
`previewSeedFavourites`. `Screens.swift`: `GateView` rewritten to `HomeContent`
(public, for the snapshot) + `FavouriteRow`/`RecentRow`/`AddFavouriteRow`/
`MemberIcon`/`UtilPill`/`ChipButton`/`AddFavouriteSheet`/`PickTile`. Snapshot
`1d-home` (seeded). Whole package builds; **28 core tests green**. Follow-ons: a
"save as favourite" entry from the Done/shaping screens; an emoji-keyboard picker
(today's glyph set is a fixed palette); per-favourite duration; and wiring the
inline AI-shaped float (`AI-SHAPING.md`) so typing flows to a lane without Screen B.

---

## ADR-0010 — Inline shaping + per-intent learning: a confident lane under the input, not a settings screen _(2026-06-29, accepted)_

**Context.** Shaping (Screen B) was a settings-like grid you re-picked every
session — "it feels like going through a settings screen every single time"
(founder, 2026-06-28). `AI-SHAPING.md` worked out the fix: shape the lane **inline**
under the home input so the default action is just `start`, and **learn per-intent**
so session 2+ needs no model at all. Build slices S1 (inline shape) + S2 (per-intent
learning) + S3 (fuzzy reuse) — see that doc for S4/S5 (deferred).

**Decision.**
- **The resolver is `IntentfulCore`-pure.** `ShapedLane{intent, plan, confidence,
  source}` + `LearnedLookup.resolve(base:kind:summary:learned:)`. Layers, strongest
  wins: exact per-intent → fuzzy per-intent → per-kind learned → static kind base.
  No catalog/model inside it (catalog-resolved targets pass in), so it's fully
  unit-tested.
- **Per-intent learning rides the SAME `[LearnedMapping]`** — additive, no schema
  bump. Per-kind keys stay `IntentKind.rawValue`; per-intent keys are
  `"intent:" + normalizeSummary(summary)` (lowercase → strip punctuation → drop a
  tiny stopword set → collapse whitespace). On a shaping edit we write **both** keys
  (per-kind keeps new intents warm; per-intent sharpens this exact one).
- **Fuzzy reuse = Sørensen–Dice over normalized token sets, threshold τ = 0.6.**
  Order-insensitive; below τ a stored intent is a different task. A fuzzy hit reads
  as `.medium` confidence, an exact hit or a learned kind as `.high`, a bare
  known-kind base as `.medium`, an unknown-kind base as `.low`.
- **The lane never blocks on the model.** `shapeInstant` paints rules+learned
  synchronously; a debounced (`350ms`) `shape` then refines under the existing
  `raceWithTimeout(2.0)` ceiling, and only lands if the draft is unchanged and the
  user hasn't edited the picks (`inlineUserEdited`, mirroring `userShapedGrid`).
- **UI:** the inline card shows "✦ shaped this" (copy bends to confidence — §6),
  real app icons + site globes (ADR-0005), a hero `start intentful session →`, and
  `shape it →` as the deliberate Screen-B escape. The shelf recedes while a draft is
  in flight. Voice stays locked (warm, lowercase).

**Why.** Kills the "settings-screen-every-time" friction without touching the spine
— it's still `understand → build lane → decide → render`, just a smarter
"build lane". The model stays a last resort for app picks (it never emits bundle
IDs); rules + memory cover every repeat and every common kind. Per-intent learning
is the highest-ROI piece and needs zero model work, because `LearnedMapping.key` was
already a free string.

**Consequences / status.** New `Sources/IntentfulCore/LearnedLookup.swift`
(`ShapedLane`/`Confidence`/`LaneSource`, `LearnedMapping.intentKey`/`normalizeSummary`,
`LearnedLookup`). `HybridIntentParser` gains `shape`/`shapeInstant -> ShapedLane`
(old `prepare`/`prepareInstant` now thin wrappers; `applyLearned` removed → routed
through `LearnedLookup`). `SessionViewModel`: `inlineLane`/`inlineApps`/`inlineSites`,
`refreshInline`/`removeInlineApp`/`removeInlineSite`/`startInline`; `learn(from:)`
writes both keys. `Screens.swift`: `HomeContent.inlineShape` + `InlineToolChip`.
Snapshot `1e-inline-shape`. **34 core tests green** (+6 for normalize/exact/fuzzy/
override/confidence/Dice). **Open:** tune τ against real intent pairs; carry inline
edits into Screen B on `shape it →` (today it re-derives from the draft). **Deferred
to AI-SHAPING S4/S5:** category-tag cold-start + the native-LLM "feel" (streaming
reveal, Apple-Intelligence glow, reconciled with ADR-0007); site recall (needs
per-intent site history — not yet recorded).

---

## ADR-0011 — Show, don't tell: the UI demonstrates, it never narrates itself _(2026-06-29, accepted)_

**Context.** While reworking the visual language (the paper / command-field
direction), the founder flagged copy like **"intentful shaped this for you"**
sitting above the shaped lane. The lane
*is* the shaping — the label just narrates what the screen already shows, and it
makes the product congratulate its own cleverness. This is the copy-equivalent of
the visual "AI tells" we're designing against: announcing instead of demonstrating.
(Same family as the marketing-voice tics LLMs default to — "seamlessly", "we've got
you covered", explaining a feature in the feature.)

**Decision.** **Show, don't tell.** The interface demonstrates its value through
what it does; it does not describe, label, or take credit for that value in words.

Concretely:
- **No self-narration / no crediting the product.** Drop "intentful shaped this for
  you", "✦ AI picked these", "we've prepared…". The shaped lane, the chosen apps,
  the duration — shown — say it without a sentence.
- **Don't restate what's already visible.** If a "45 min" chip is selected and three
  app icons are present, don't add "45 minutes · 3 apps in your lane" beneath them.
- **Don't explain the mechanism in the moment it's happening.** A countdown ring
  reading `0:12` does not also need "it opens in 12 seconds." Let the affordance carry it.
- **Earn words for meaning, not mechanics.** Copy is spent on the *human* reframe
  ("you came here to write the Q3 memo"), never on describing the plumbing.
- **The one allowed "label" is status, not narration** — the locked "focusing on"
  names the subject; it doesn't describe what intentful did.

**Why.** Showing builds trust; telling asks for it. Self-congratulatory product
voice is precisely the texture that reads as generic/AI-generated, and it adds
cognitive load by making the user read a sentence to learn what a glance already
told them. A capable-adult's tool (ADR-0006) states things plainly and lets the
work speak — it doesn't perform competence.

**Consequences / status.** Mockup copy stripped of self-narration
(`mockups/theme-a-screens.html`): removed "intentful shaped this for you", trimmed
the redundant lane summary, cut the countdown's restated timing. Governs all future
copy alongside the locked voice; added to `CLAUDE.md`. Adjacent earlier flag from
ADR-0006 ("15 min, no questions") already removed during the rework.

---

## ADR-0012 — In-session controls + retiring the ambiguous word "pause" _(2026-06-29, accepted)_

**Context.** The focus screen had two ghost buttons: "pause" and "end session".
"Pause" is dangerously ambiguous — it conflates two *opposite* user intentions:
(1) **life happened** — "bathroom / doorbell / a call, back in a sec"; and
(2) **the urge / caving** — "i need 10 minutes of doomscrolling." These deserve
different behavior and different feeling, so one word for both is wrong. The founder
also asked for a clearer control set (one primary with icon+text, the rest icon-only)
and to think through what a person mid-session actually needs.

**Decision.**

**1. Retire the word "pause" in user copy.** Split it into two distinct,
clearly-named actions:
- **"step away"** (icon: the ⏸ glyph = *hold*). A brief real-life interruption.
  **Holds the timer**, keeps you *in* the session, off-lane stays closed, no shame,
  and it doesn't burn focus minutes. Returns via `resume`. (The pause *glyph* is fine
  here — it literally halts the clock; it's the *word* "pause" that was ambiguous.)
- **"get out of jail free" / take a break** (the 🎟️ card). A *chosen* off-lane
  window — contained and timed (default ~10–15 min); friction/blocks relax, then
  intentful nudges back. This is the "caving" case, handled with grace, kept slightly
  set-apart in the footer (it's the escape hatch, not a primary action).

The visual distinction reinforces it: **step-away = ⏸**, **break = 🎟️** — never the
same glyph, never the same word.

**2. In-session control set** (situations a person actually has, mid-session):
- **`i'm done`** — finished what they came for → completion/bloom. **The primary**
  (icon + text, filled accent): ending should be a clean, owned, *celebrated* act,
  not buried. Serves "finished" and "stopping early" alike (no judgment either way).
- **`more time`** — in flow, clock running low → popover **+5 / +10 / +15 / custom**.
  Icon-only (clock-plus).
- **`step away`** — the life-interruption hold above. Icon-only (⏸).
- **🎟️ break** — the off-lane escape above. Footer.
- *Foreseen, deferred:* **`change focus`** (wrong/changed intent → re-shape) belongs
  in an overflow `⋯`, not a top-level button, so it doesn't compete.

**3. Time's-up variant (noted, not yet drawn).** When the timer reaches zero the
screen should re-weight: **`more time`** becomes the primary and `i'm done` the calm
secondary — the question flips from "still going?" to "keep going, or wrap up?"

**Why.** One word for two opposite intentions makes the user mis-tap and muddies
what the app *means* by a break. Distinct words + distinct glyphs + distinct behavior
remove the confusion and keep the no-shame, agency-facilitating stance (ADR-0006):
life interruptions are free and honest; a chosen break is contained, not punished.
Making `i'm done` the loud, dignified primary treats finishing as the win
(growth-not-streaks) rather than something to sneak out of.

**Consequences / status.** Focus screen redrawn in `mockups/theme-a-screens.html`
(03 · focusing): circular **countdown progress ring around the breathing aperture**,
remaining-time mono readout, and the new control row (primary `i'm done` + icon-only
`more time` w/ popover + `step away`); 🎟️ stays in the footer. Language rule ("never
'pause' in user copy; step away ≠ take a break") to fold into `CLAUDE.md` voice and
`Theme.swift`/component naming when the direction ports. **Open:** draw the time's-up
variant and the `resume`-from-step-away state; decide whether a chosen break pauses
the focus clock (proposed: yes — keeps "reclaimed minutes" honest).

---

## ADR-0013 — Visual language: "paper + command field" (replaces "warm calm" green) _(2026-06-29, accepted; IMPLEMENTATION HANDOFF)_

**Context.** The founder found "warm calm" (full-bleed forest-green gradient, glowing
breathing coral orb, warm-gradient CTAs, "glass") **"too not classy — glowy/gradient
isn't classy,"** and asked for a matter-of-fact, editorial look "like Anthropic." We
explored three directions (paper / slate / sage), chose **paper**, and honed it across
many rounds. Separately we researched the documented **"AI design fingerprint"** (the
"16 slop patterns": Inter-everywhere, serif-italic accent words, centered hero, badge-
over-H1, emoji-as-UI, all-caps labels, gradients, glows, purple/indigo) and
deliberately designed *against* it — that is now a first-class constraint, not a nicety.

This **supersedes the destination palette** of ADR-0007, but **keeps ADR-0007's
two-register principle**: a *destination* register (the app's own screens) and an
*ambient* register (surfaces over the user's workspace). Only the skins change:
destination green→**paper (light)**; ambient stays **black**, restyled to the new
language. ADR-0005 (real app icons), ADR-0006 (warm-not-coddling), ADR-0010 (inline
shaping), ADR-0011 (show-don't-tell + plain language), ADR-0012 (in-session controls +
no "pause") all stand and are folded in.

**The visual source of truth is the mockups** (open them; they are pixel-accurate to
intent):
- `mockups/theme-a-spotlight-full.html` — home, full-bleed (command field + list)
- `mockups/theme-a-screens.html` — all destination screens, scroll-snap: **home ·
  shaping · focusing · friction · block · complete**
- `mockups/theme-a-typing.html` — the **assemble-on-type** moment + the **motion tokens**
- `mockups/theme-a-island.html` — the **Dynamic Island** (compact · expanded · nudge)
- `*-blue.html` siblings — the accent under evaluation (see Open decisions)
- earlier/divergent: `theme-proposals.html`, `theme-a-refined.html`, `theme-b-editorial.html`, `theme-c-fieldnotes.html`

**Decision — the language.**

*Palette (light/destination).* Flat **paper** ground `#F2EFE6`, **card** `#FBF9F3`,
**ink** `#211E1A`, **ink2** `#524D44`, **muted** `#8A8479`, **faint** `#B8B2A6`,
hairlines `rgba(33,30,26,.10)`/`.16`, **tile** `#ECE7DA`. One **flat accent** (see
Open). Semantic: **allow** `#3C6140`, **block** `#A8492F`. No gradients. No colored
glows — only neutral soft shadows, and only to *lift* the command field.

*Palette (dark/ambient — the island).* `#000` ground, warm-white ink `#F4F1EA`, muted
`rgba(244,241,234,.55)`, hairline/fill on white at low alpha, accent = the **brightened**
variant of the chosen accent.

*Type.* A **committed, non-default pairing** (the single biggest de-AI lever): mockups
use **Hanken Grotesk** (UI) + optionally **Newsreader** (the app's serif *voice*, upright,
used as a *system* — never a one-word italic accent). Ship with **SF** or a licensed
grotesque (Söhne / Untitled Sans). **Mono** (SF Mono) for all figures/time. Sentence
case — **never all-caps** labels.

*Geometry & motion.* Squared, small radii (~7–12px); the **command field is the one
soft shape** (~16–18px); pills mostly retired for rectangles. Motion tokens (in
`theme-a-typing.html`): `ease-calm cubic-bezier(.22,.61,.36,1)` (entrances),
`ease-soft cubic-bezier(.4,0,.2,1)` (state changes), durations `160/300/440ms`,
`breath 6.5s`, reveal `stagger 90ms`. Entrances = 9px **rise + fade**, no spring/
overshoot; the accent animates **only on state change**; the **breath is the only
perpetual motion**; honour `reduce-motion`.

*Signature patterns.* (1) **Command field** as the home hero — placeholder *is* the
question, `start ↵` affordance, field+list share one column, the session **assembles
itself on type** (show-don't-tell, never "intentful shaped this for you"). (2) **Compact
ledger rows** — icon tile · name · app/site marks · dotted leader · right-aligned mono
figure. (3) **Breathing aperture** — flat disc + *static* thin ring (replaces the glowy
orb); the brand mark. (4) **Countdown ring with the time inside** (focusing/friction/
island). (5) **Dynamic Island** (black): compact / expanded (full focus controls) /
nudge (off-lane banner). (6) Shaping splits **applications** and **websites** (sites =
globe + domain, per ADR-0005).

**Token migration map (`Sources/IntentfulUI/Theme.swift`).** Theme.swift is still the
single source of truth; this is what changes:
- `Theme.bg`: green `LinearGradient` → flat paper `Color` (destination ground light).
- `Theme.warm` (gradient): **retire**; introduce a **flat accent** (the chosen color).
  Everything that referenced `warm` (CTA, selected, ring tint) uses the flat accent.
- `Theme.text` white → ink near-black; `muted`/`faint` → warm greys; add `card`,
  `tile`, `line`/`line2` tokens.
- **Glass is gone:** `GlassSurface`/`.glassCard`/`.glassPill` (white-opacity on green)
  → solid `card` on `paper` + hairline ink borders. Audit every call site.
- `Radius`: add `field` (~16–18); lower the default roundness; keep small chip/tile.
- Fonts: `Theme.rounded` (SF rounded) → the committed grotesque; add a **mono** token
  for figures. `Theme.ui` stays for the ambient/native font fallback.
- `Orb`: drop the RadialGradient highlight **and** the orange glow `shadow`; flat fill,
  static ring overlay, breathe scale `0.9↔1.0`.
- `ProgressRing`: already parameterized — default `tint` to the flat accent; support
  **time-inside** (it already centers a label).
- `JailFreeCard`: subtitle "15 min, no questions" already cut (ADR-0011); keep 🎟️.
- New `Theme.Motion` (eases + durations) honouring `reduce-motion`.
- Island: stays `Theme.island` black; restyle to the new accent/type; add compact/
  expanded/nudge; `i'm done` primary + `more time` (popover) + `step away` (ADR-0012).

**Why.** The product can't look like the attention economy it protects you from, and
"glowy gradient" reads as both un-classy *and* generically AI-generated. A flat,
committed, editorial system with one scarce accent and one repeated primitive is the
documented opposite of slop — and it ages better than trend chrome.

**Consequences / status (IMPLEMENTED 2026-06-30).** Ported across the whole app in
`Sources/IntentfulUI`, not just tokens. **Accent resolved → muted steel-blue
`#2F5D8A` (light) / `#5B93CC` (bright, on the black island), soft `#2F5D8A14`** —
chosen over terracotta because terracotta's hue collides with the semantic `block`
red `#A8492F`, and steel-blue also dodges the AI indigo-500 tell. Done: **(1)** tokens
(flat paper palette, `Motion`, lowered radii + `field` ~17, `rounded` → SF grotesque,
`mono` for figures); **glass fully removed** — `GlassSurface` + `.glass*` deleted,
replaced by `SolidSurface`/`.paperCard`/`.paperPill`; the legacy
`bg`/`warm`/`text`/`inkOnWarm`/`selected`/`Surface` aliases are gone (no compat shims
remain). **(2)** `Orb` flat (breathing core + static ring, no glow). **(3)** home
(command field w/ soft lift, ledger rows, assemble-on-type — no "shaped this for you"
narration, ADR-0011). **(4)** shaping (apps/sites, `applications`/`websites` divider
rules, flat-accent monogram fallback — no blue→purple gradient). **(5)** focusing
(accent ring-with-time, ghost/accent controls). **(6)** island + capsule (black,
`accentBright` ring + buttons w/ `onAccentBright` ink, mono time). **(7)** friction/
block stay ambient (system material). **(8)** complete (big accent-mono figure,
ghost+accent buttons — killed the all-caps "YOU DID IT" + orange-glow check). All
Title-Case / ALL-CAPS user copy lowercased to the locked voice. **App icon + logo
replaced:** coral-orb-on-green → the flat steel-blue aperture on paper (`AppIconArt`,
rendered 1024 via the snapshot harness → `Resources/AppIcon.icns` + `.appiconset` +
`web-ext/icons`). `swift build` clean (0 warnings) · 34 tests pass · `intentful-snapshot`
re-baselined. **Still open:** ② destination dark-mode (light-only for now); ③ the
licensed shipping typeface (SF stands in); ④ does a chosen 🎟️ break pause the focus
clock (ADR-0012, proposed yes). **Harness caveat:** ImageRenderer can't rasterize
AppKit-backed views (`TextField`, the island's `HoverProbe`) — they show as a yellow
placeholder in snapshots only; the running app renders them normally.

---

## ADR-0014 — Keyboard-first: every action has a ⌘-shortcut, the field is always focused _(2026-06-30, accepted)_

**Context.** With the Home becoming a command field (you type your intent and press
↵), the founder asked to lock in a **power-user, keyboard-driven dogma** across the
app — "make everything extremely shortcutty" — and to pick best-practice bindings
(e.g. ⌘D for duration, ⌘R for recall, plus add/settings).

**Decision — the dogma.**
1. **Keyboard-first, mouse-optional.** Every action reachable by click is also
   reachable by a shortcut. The mouse is never the *only* path.
2. **The command field is always focused** on Home, so **bare keys type the intent**
   and **every command is ⌘-modified** — no modes, no conflicts. **Return = the act**
   (start the session). **Esc = dismiss/cancel** (close a popover, clear the field).
3. **Honor macOS law** — never reassign a system-sacred shortcut: **⌘,** = Settings,
   **⌘.** = cancel/stop, **⌘/** = the shortcut cheat-sheet. (These aren't ours to pick.)
4. **Self-teaching discoverability — three macOS-native layers, no webby hover tooltips.**
   (a) The **menu bar** is primary: every command + its key, via a SwiftUI
   `Commands`/`CommandGroup` (free, expected, where Mac users look). (b) **Hold ⌘ to
   reveal** — while the modifier is down, each affordance fades in its key *in context*
   (a badge under/over the control), gone on release; no permanent clutter, no slow
   help-tags. A faint persistent "⌘ hold for shortcuts" hint teaches the trick itself.
   (c) **⌘/** opens a full cheat-sheet overlay. Bindings sit on `.keyboardShortcut()`;
   the inline `start ↵` affordance pattern stays.
5. **Mnemonic where possible** — the binding should *say* what it does.

**The binding map (v1).**

| scope | key | action |
|---|---|---|
| global | **⌘,** | settings _(macOS law)_ |
| global | **⌘/** | keyboard cheat-sheet overlay |
| global | **⌃⌥⌘⎋** | panic _(exists; global hotkey)_ |
| home | _type_ | the intent (field always focused) |
| home | **⏎** | start the session — the act |
| home | **Esc** | clear field / dismiss popover |
| home | **⌘D** | duration popover (5 · 15 · 30 · custom) |
| home | **⌘K** | add an app or site (omni-add; the command-palette idiom) |
| home | **⌘R** | recall recent / saved intents (**↓** in an empty field does the same) |
| home | **⌘⌫** | remove the last-added tool _(reserved)_ |
| in-session | **⌘.** | step away _(ties to ADR-0012)_ |
| in-session | **⌘J** | get out of jail (break) |
| dev | **⌘⇧D** | debug screen |

**Why these.** ⌘K is the de-facto "quick-add / command palette" key (Linear, Slack,
Notion, VS Code) and our omni-add *is* a mini palette — instant familiarity. ⌘D/⌘R/⌘J
are mnemonic (Duration, Recall, Jail). ⌘R's usual "reload" meaning is moot — a native
gate app has nothing to reload — so we reclaim it for Recall. ⌘⇧D keeps Debug off the
prime ⌘D slot.

**Consequences / status.** Mockup `theme-a-home.html` wires **⌘D**, **⌘K**, **Esc**
live + shortcut tooltips; the rest are reserved (no functionality yet, per founder).
Governs the SwiftUI port: bindings via `.keyboardShortcut()` + a `CommandGroup`, every
affordance labelled with its key, and a ⌘/ cheat-sheet screen. Interacts with ADR-0012
(in-session controls) for the ⌘. / ⌘J bindings.

---

## ADR-0015 — Developer ID / non-sandboxed distribution (locked) _(2026-06-30, accepted)_

**Context.** Distribution model was an open 🍎 line item (`PLAN.md`: "App Store vs
Developer ID → Developer ID"), previously justified only as a *consequence of
enforcement* (closing other apps and the system-extension/`CGEvent` tier can't run
inside the App Store sandbox). A second, independent driver has since emerged:
**personalization wants to read browser history** to learn what a user's intents
actually map to ("plan holiday" → *this* user's real Skyscanner + travel doc, not a
generic catalog guess). The sandbox forecloses both. The founder has now **locked
non-sandboxed / Developer ID** as the direction, so this is promoted from a plan line
to an ADR with its full rationale.

**Decision.** intentful ships as a **Developer ID-signed, notarized, non-sandboxed**
app distributed **outside the Mac App Store**. The App Store / MAS sandbox is ruled
out for v1.

**Why — two independent pillars, either sufficient on its own.**
1. **Enforcement.** The dangerous-tier mechanisms require host capabilities the sandbox
   denies: terminating/hiding other apps, a NetworkExtension content filter, and the
   shield + `CGEvent` tier (ADR-0003, ADR-0004). None are reachable from a sandboxed
   MAS build.
2. **Personalization (history reading).** Learning intent→tools from real behavior
   needs to read the browsers' on-disk history:
   - **Chrome / Brave** — SQLite at `~/Library/Application Support/.../History`. **Not**
     TCC-protected: a non-sandboxed app reads it with **no permission prompt** (copy the
     file aside while the browser holds its lock). The zero-friction personalization win.
   - **Safari** — `~/Library/Safari/History.db`, behind **Full Disk Access** (TCC).
     Reachable *only* by a non-sandboxed app after the user grants FDA. No Safari-history
     entitlement exists; FDA is the only door. A sandboxed app cannot get there at all.
   Reads stay 100%-on-device (SQLite → on-device LLM); nothing is exfiltrated — a story
   a cloud competitor structurally can't match.

**Consequences / trade-off.**
- **No Mac App Store presence** for v1 — we forgo MAS discovery/billing and accept
  manual Developer ID + notarization in the release pipeline.
- Unlocks the full enforcement ladder (ADR-0003/0004) and the history-seeded
  personalization path (browser history = **cold-start** the LearnedMappings;
  the `web-ext/` extension = **sustain** them — two writers, one store).
- **Permission asymmetry to design around:** Chrome/Brave history is free; Safari needs
  an FDA prompt. Onboarding should treat the history scan as an explicit, confirmable
  **one-time onboarding step** ("here's what we learned — edit it"), not a silent
  background read on a timer (honest, gives a confirmation surface, avoids creepiness).
  *(History-import UX — onboarding scan vs ongoing — is still open; flagged for its own
  ADR when the personalization session lands the design.)*

---

## ADR-0016 — Home is a command field, intent-first (supersedes ADR-0009's favourites shelf) _(2026-06-30, accepted)_

**Context.** ADR-0009 made Home a cultivated **shelf** of favourites (full-width
rows you browse and tap). The product thesis then shifted: Home should not be a menu
that *entices* you to do something — it should be a **command field** that asks you
to **declare** an intent ("what are you here to do?"), you type, you press ↵. A shelf
of pickable starting positions is itself a small attention surface (a thing to scan
and choose among); the command field removes that — there is one thing to do, and it
is to say what you came for. The interaction was prototyped and approved in
`mockups/theme-a-home.html` (open it; hold ⌘ for the reveal). This builds on the
paper/command-field visual language (ADR-0013) and the keyboard-first dogma (ADR-0014),
and keeps the inline-shaping spine (ADR-0010) intact.

**Decision.** Home is a single **command field**, centered, the hero. The session
**assembles itself under the field as you type** (show-don't-tell, ADR-0011 — the
chips ARE the shaping, no narration, no card box), and **↵ starts it**. Favourites &
history survive only as **technical concepts — recall + learning — never as a
browsable shelf.**
- **Command field** (one soft shape, soft neutral lift): placeholder *is* the question;
  `start ↵` affordance on the right that lights only once a lane exists. Every keystroke
  → `refreshInline()` (ADR-0010).
- **The assembled lane** under the field (no box): a reflowing row of a **clickable
  duration chip** · real app-icon tiles (ADR-0005) · site globe-well chips · a dashed
  `＋`. Per-chip remove on hover.
- **Duration popover** (⌘D / click the chip): presets 5 · 15 · 30 · custom; sets
  `durationChoice`, the chip reflects it live.
- **Omni-add** (⌘K / the ＋): one little command line with a **unified type-ahead over
  installed apps (real icons) AND common sites (globe)**; ↑↓/↵ pick, Esc cancels.
  **The only add path from Home** — Screen B's grid is no longer reached from Home
  (`ShapingView` stays in the codebase for now but is unlinked here).
- **History as quiet autocomplete** (recall, not a shelf): typing completes past intents
  (`favourites` + `homeRecents`) inline; a saved favourite shows a "saved" marker; ↓ in
  an empty field (or ⌘R) surfaces recents. Selecting one restores the **exact lane** via
  the per-intent `LearnedMapping` and pins its saved targets so the debounced refine
  can't yank them (ADR-0010). No misleading per-row duration figure (we only store
  *achieved* minutes, not a *planned* one — showing it would restate data we don't honor).
- **Corners**, plain (no frame/pill): `debug` bottom-left, `get out of jail free` (ticket
  SF Symbol) bottom-right, a faint `⌘ shortcuts` hint bottom-center. The favourites/history
  shelf + its bottom utility bar are **removed from Home**.
- **Keyboard layer** (ADR-0014): the field is always focused so bare keys type the intent;
  every command is ⌘-modified, exposed in a menu-bar `Commands`/`CommandMenu` (↵ start ·
  Esc dismiss · ⌘D duration · ⌘K omni-add · ⌘R recall · ⌘J jail · ⌘, settings · ⌘/
  cheat-sheet · ⌘⇧D debug), with a **hold-⌘ reveal** (key badges fade in on each affordance)
  and a ⌘/ cheat-sheet overlay. Arrow/return/esc navigation over the always-focused field +
  the omni list is driven by an `NSEvent` local key monitor (because `onKeyPress` on a
  focused `TextField` is unreliable for arrows/return); hold-⌘ uses a `.flagsChanged` monitor.

**Why.** The command field embodies the product thesis better than a shelf: declaring
an intent is the act, and a blank field that asks the question is the most honest, lowest-
attention surface for it (it doesn't sell you on options). Favourites-as-learning still
pays off — the inline lane is warm on repeats — without a feed-shaped browsing surface the
app is supposed to free you from. The spine is untouched: still *understand → build lane →
decide → render*; only "Home" changed shape.

**Why these mechanics (the non-obvious bits).** Volatile Home UI state lives in a
`HomeKeys` reference type, not view `@State`, so the long-lived event monitors read/write
*live* values rather than a stale captured snapshot. A `recalling` guard suppresses the
draft's `onChange` re-entry when a recall selection sets the field programmatically — else
SwiftUI's `onChange(of: draft)` would re-derive the lane over the restored one and re-open
the dropdown. Duration/omni popovers restore field focus on close (a popover takes key
window) so the keyboard layer keeps working, and the menu commands that open them are
gated on a present lane so they can't strand an anchorless, invisible popover state.

**Consequences / status (IMPLEMENTED 2026-06-30).** New
`Sources/IntentfulUI/Home.swift` (the whole command-field Home: `GateView`, `HomeKeys`,
`HomeContent`, command field, assembled lane, `InlineToolChip`, `InlineFlow`,
`OmniAddPopover`/`OmniRow`, `DurationPopover`, `RecallDropdown`, `HomeTopBar`,
`CheatSheetOverlay`, `KeyBadge`/`Kbd`, the key monitor). `Screens.swift` slimmed to the
in-session/nav screens; the favourites-shelf views (`FavouriteRow`/`RecentRow`/
`AddFavouriteRow`/`AddFavouriteSheet`/`PickTile`/`MemberIcon`/`UtilPill`/`ChipButton`/
`FavSheet`) removed. `Theme.swift`: `BrandMark` (ringless 16s 4-phase breathing logo,
honours reduce-motion). `SessionViewModel`: `addInlineApp`/`addInlineSite`/`omniResults`/
`inlineDurationMinutes`/`inlineDurationLabel`/`recallItems`/`recall`/`pendingHomeCommand`/
`showCheatSheet`/`HomeCommand`/`RecallItem`. `IntentfulApp`: the menu-bar `Commands`.
Snapshots re-pointed (`1-gate` / `1b-gate-typed` / `1d-home` render the new `GateView`).
`swift build` clean (0 warnings) · **34 core tests green** · real app launches clean.
A 4-dimension adversarial review (16 agents) ran against the port; its 8 confirmed
findings (recall lane-clobber, stranded ⌘K/⌘D state, popover-close focus loss, recall
re-open, stale omni query, raw-opacity halo, misleading duration hint) are all fixed.
**Supersedes ADR-0009** (the favourites shelf): `Favourite` the model + the VM methods
remain (recall reads them; a future "save as favourite" can repopulate them), but the
**browsable shelf UI is retired**. **Still open:** the favourites *creation* entry point
(deferred with the shelf — there is no in-app way to make a favourite now, so the "saved"
recall marker is forward-compatible until a Done/shaping "save as favourite" lands);
per-chip staggered entrance (the lane fades as a whole today); the ⌘/ cheat-sheet copy and
the reserved ⌘⌫ binding.
- iOS later is a separate sandbox regime entirely; this ADR is macOS-scoped.


## ADR-0017 — Three deterministic zones (open · one-breath · wall); friction is behavior, not a user dial _(2026-06-30, accepted; supersedes ADR-0008, amends ADR-0002/0012)_

**Context.** The model sat *between* two stances: an off-lane reach resolved by a
user-set `EnforcementIntensity` dial (`gentle`/`friction`/`hard`), the standing
list was a 90s *pause* (ADR-0008), and the generic friction was 30s/90s — numbers
SCIENCE.md flags as adages, not findings. The founder, re-reading the science,
collapsed this to a sharper thesis: stop asking the user to *tune* friction. Make
access a deterministic function of **which of three zones** a target is in, where
the zones are the only thing the user curates.

**Decision.** `decide()` resolves a target to exactly one of three zones, by list
membership, with **no intensity dial**:

1. **open (white)** — `safelist` (always-open essentials) ∪ the session's
   `plan.openFreely` (the intent's apps & sites). Opens instantly, no friction.
2. **one-breath (gray)** — *everything else off-lane.* A single **8-second** warm
   pause (≈ one deep breath). This is **behavior, not a setting** — there is no list
   and no dial for it. The reach you didn't plan but didn't forbid (checking tomorrow's
   weather mid-email) gets one breath, then opens. _(Impl note, 2026-06-30: the breath
   is the canonical constant `SessionEngine.oneBreath = 8`, **not** the stored
   `Settings.frictionDelay` — that field drifted to 30 in old state.json and is now
   legacy/never-read, like `EnforcementIntensity`. Friction is fixed; the constant
   guarantees it can't drift again.)_
3. **wall (black)** — the standing **"set aside"** list (`Settings.kryptonite`, the
   list the VM already exposes as `blocklist`). A **hard `.block`** for the whole
   session — *not* the 90s pause ADR-0008 made it. The things you've decided don't
   belong in your sessions. Escapable only by **ending the session** or the
   **⌃⌥⌘-Esc panic** — **not** by the 🎟️ break and **not** by step-away (the wall
   stays a wall during a break; the break frees only the gray zone). The per-session
   manual hold (`plan.blocked`, "not this session") also resolves `.block`.

Order: **wall first** (a set-aside target wins over any lane/safelist), then open,
then the gray one-breath default. `EnforcementIntensity` is **removed from the
Settings UI and from `decide()`** (the field stays in the model for tolerant-decode /
loss-resistance, ADR-backend, but is dead — never read).

**The gray pause UX (the science correction, locked).** The dismantling of *one sec*
(PNAS 2023) found the **escape did the most work**, the **time-delay worked**, and the
persuasive "reflect on this" copy added little. So on the one-breath surface:
- the **hero is the escape** — a prominent **"← back to {intent}"**;
- the **"open anyway" button is disabled and *breathing* for the full 8s**, then
  enables (the time-delay, made visible — honors reduce-motion);
- the reflective line — *"is this part of {intent}?"* — is a **quiet subtitle**, never
  the hero (the science says it can't carry the weight; the escape does).

**Naming (science-grounded).** The black list is **"set aside"** in all user copy —
never "blacklist"/"blocked"/"rabbit-hole". Rationale (science/03 reactance + autonomy,
science/06 self-compassion, ADR-0006): the label must read as **an act a free, capable
person took** (curation), not a craving being policed. "done with these"/"quit"/"swore
off" are recovery-speak that center the *struggle with the substance* — the addict's
frame, not the free person's. "set aside" is agentic, present, literally accurate
(per-session, editable between sessions), and shame-free. Wall-moment copy:
**"you asked to keep this shut."** (The retired ⏸-suspend tier is unaffected — it's a
start-time *cue-clear* (science §4), orthogonal to the open/breath/wall access spectrum.)

**Why.** A user-tuned intensity dial is the wrong locus of control: people won't (and
shouldn't have to) calibrate friction seconds. Autonomy lives in **what goes on the
lists**, not in a slider — and *list-authorship* is exactly the self-chosen property
that neutralizes reactance (science/03). The wall is now honest to the
commitment-device evidence (Ariely 2002): a self-designated set-aside list, bound for
the session, un-flippable mid-break — that's the device that actually works, and the
reactance ADR-0008 feared is answered by "you chose this list yourself." The 8s breath
is *better* supported than the old 30/90s (the *one sec* study used a short breath; our
old numbers were adages). Three zones the user curates > a dial the user tunes.

**Consequences / status (IMPLEMENTING 2026-06-30).** Spine: `SessionEngine.decide()`
returns wall/open/breath (intensity branch deleted); `Settings.frictionDelay` default
8; `kryptoniteDelay` retired from the decision path. Surfaces: (1) **block page** /
interstitial → the set-aside wall + one-breath variants; (2) **notch island** actuator
→ gray = 8s breathing-disabled "open anyway" + escape-hero, black = wall (no open
button); (3) **Settings** → intensity dial removed, lists reframed to "always open" +
"set aside" (+ the suspend cue-clear tool); (4) **zone logic** as above. Voice:
"set aside" + "you asked to keep this shut" fold into CLAUDE.md. Engine tests updated
(set-aside → `.block`; gray off-lane → `.wait(8)`; no dial). **Supersedes ADR-0008**
(pause → wall), **amends ADR-0002** (the standing list now genuinely uses `.block`, as
ADR-0002 originally modeled before ADR-0008 softened it) and **ADR-0012** (clarifies the
🎟️ break frees gray only, never the wall).

**AMENDMENT (2026-06-30) — naming: "set aside" → "block list"; and the third list is cut.**
After building the settings mockup (`mockups/theme-a-settings.html`, the UI source of
truth), two refinements:
1. **The black list is named "block list" in all user copy, not "set aside."** On reflection
   the science argument for "set aside" doesn't hold: reactance/autonomy (science/03) argues
   for *self-authorship* (the user builds the list), **not** for a particular word — and a
   self-built "block list" is self-chosen by definition. "block list" is plain (ADR-0011),
   honest, and matches how the founder actually thinks ("crap I never want to visit again").
   The anti-addict-framing rule still stands, but it only ever banned *recovery-speak*
   ("done with these" / "quit" / "swore off"), which centers the craving — "block list" is
   neutral tooling language, not that. **The split that matters:** the *list/noun* is plain
   ("block list" / "add to block list" / "block this"); the *in-the-moment wall copy stays
   warm and self-authored* — **"you asked to keep this shut,"** never a punitive red "BLOCKED."
   The positioning risk (block = the vocabulary of Freedom/Cold-Turkey) is answered by keeping
   the *experience* warm, not by euphemizing a settings label. ("blacklist" stays banned — jargon.)
2. **The standing `suspend` tier is removed** (UI + `Settings.suspendList` + `suspendStanding()`
   + `StandingTier.suspend`). The settings page is now exactly **two curated lists**
   (always allowed / block list); the grey one-breath zone is **not surfaced** (it's behavior,
   a consequence of the two lists — ADR-0011 show-don't-tell; the earlier "how a session holds
   the line" explainer card is also dropped). Cue-clearing survives as the per-session
   **clear-space screen** (`ClearOnStart` — `.suspend`/`hideOthers()` kept), which is the right
   home for it (it acts on what's open *now*, not a standing list). Dropping the field is
   loss-resistant (an old `suspendList` key just isn't decoded). Timing moved to a footer line;
   the "what intentful remembers" + "when you start" cards are not in the mockup (model/data
   retained, just unsurfaced — re-addable). `StandingTier` is now `{allow, block}`.

**AMENDMENT (2026-06-30) — the wall's OS-enforced "won't even open" tier is a macOS dead end (Family Controls); the host-safe actuators that render the zones (apps + web).**
The wall (block list → `.block`) raised the obvious question: can we *truly prevent* an
off-lane app from launching — no window flash — beyond the reversible `hide()`? Resolved after
a feasibility spike (`spike/family-controls/`, reproducible via `run-probe.sh`):

1. **Family Controls / ManagedSettings app-shielding does NOT exist on macOS.**
   `AuthorizationCenter`, `ApplicationToken`, and `ManagedSettingsStore` are
   `@available(macOS, unavailable)`; `FamilyActivitySelection` and `FamilyActivityPicker` are
   absent from the macOS module entirely (the probe reports "cannot find in scope"). Either way
   the whole app-shielding stack is unusable on macOS (15 + 54 `@available(macOS, unavailable)`
   marks in the SDK's own swiftinterfaces, plus the missing selection/picker types); Mac Catalyst
   is no escape — `FamilyControls` has no `macabi` interface. It's **iOS/iPadOS only.** So the
   easy, Apple-blessed app-blocker that makes iOS focus apps simple is unavailable to a native
   macOS app — full evidence + re-orientation in `spike/family-controls/FINDINGS.md`. This
   **amends ADR-0003**: the "unpause the dangerous tier for apps" path the founder flagged reduces,
   on macOS, to exactly two options — **host-safe** (no true exec-prevention) or **Endpoint
   Security** (deny `ES_EVENT_TYPE_AUTH_EXEC`, the only consumer-self-serve / non-MDM macOS API
   that gives a true no-flash block — but the hard EDR road: org account + DUNS, the special
   entitlement Apple may decline for a focus app, a root system extension, signing + notarization,
   SIP-off VM testing). Nothing self-serve in between (MDM/supervised config could also shield but
   needs device enrollment — not a consumer app). ESF stays parked ("later, only if
   host-safe proves insufficient"); `FAMILY-CONTROLS.md` is marked INVALID with this verdict.

2. **The app actuator renders the wall host-safely (the maximum without an entitlement).**
   `AppActivationWatcher.handle()` hides instantly + re-hides on every re-activation, and for a
   **wall** target that was a **fresh launch** (the `didLaunch` notification — it just opened, no
   unsaved work yet) it also graceful-`terminate()`s it, so it doesn't linger hidden. It **never**
   quits an already-running app (reversible `hide()` only → zero data-loss), and stays bounded by
   the dev-guard armed set + the ⌃⌥⌘-Esc panic. This is ENFORCEMENT.md tier-1, now the standing
   app-wall render (ESF would be the tier on top, if it ever lands). The remaining brief flash is
   the documented macOS limitation only ESF removes.

3. **The gray one-breath app surface grew up.** The island's gray-blocking state is now the
   LARGEST state: the **intent is the anchor** (big "focusing on …"), the app is named, the
   reflective **"is {app} part of this?"** is a quiet subtitle, the **"← back to {intent}"** escape
   is the filled hero, and **"open anyway" breathes-disabled for the 8s**, then enables. The wall
   state stays compact ("you asked to keep this shut", escape only). (Science unchanged — the
   escape + delay do the work; the question stays quiet.)

4. **The web renders the same zones, per-host (realizes ADR-0004's extension layer (E1) with
   these zones; the NEFilterDataProvider system-filter floor (E2, VM + entitlement) is still
   future — so this is the warm friction layer, not yet the robustness floor).** The lane
   (`LaneFile`/`syncLane`) now carries `walls` ⊆ `block`: a host whose `decide()` is `.block` is
   the wall, a `.wait` host is the gray breath. The bridge forwards `walls`; `web-ext/background.js`
   bakes `&mode=wall|breath` into the redirect; `web-ext/blocked.html` (rewritten to the ADR-0013
   paper language — the legacy pine/coral orb retired) renders the **wall** ("you asked to keep
   this shut", escape only, no "open anyway") vs the **breath** (intent anchor + quiet subtitle +
   an 8s breathing "open anyway", then it opens via the worker's `allowOnce`). Loss-resistant: an
   older lane without `walls` renders every blocked host as the breath. A host moved into the wall
   mid-session has its prior "open anyway" exception pruned, so the priority-1 wall redirect isn't
   silently overridden by a stale priority-3 allow (background.js). **Safari:** the `web-ext/`
   JS/HTML is shared and Safari-compatible as-is; only the native-messaging transport differs (the
   containing app's `SafariWebExtensionHandler`, not Chrome `connectNative`) — wrapper deferred,
   runbook in `web-ext/README.md`.

(Orthogonal but shipped alongside: the per-session clear-space screen — ENFORCEMENT.md / the
`ClearOnStart` cue-clear, science §4 — no longer naively assumes a graceful quit worked; it
confirms actual termination and surfaces an app that's still holding a save dialog, and the
activation watcher suppresses parking for an app being triaged on that screen so you can bring it
forward to save. That's cue-clearing, not the access zones — recorded here only for proximity.)

---

## ADR-0018 — App/site selection is behavioural, not LLM-driven: cold start = an on-device usage ensemble; the model only translates _(2026-06-30, accepted; **inverts AI-SHAPING §4**; evidence: `eval/personalization/`)_

**Context.** AI-SHAPING §4 put the on-device LLM at the centre of app-picking: classify
the intent into category tags, resolve tags → installed apps. The founder's reframe
(and a head-to-head spike — `eval/personalization/`, 15 methods on the same simulated
users, then an independent 5-critic adversarial audit) showed that's the wrong frame.
**The hard part isn't understanding the words — it's that the right app-pick is
*unknowable* from the words or `/Applications`.** "code the parser" → Xcode looks right
and is dead wrong; the real stack is VSCode + Claude Code (CLI). The signal lives in the
person's *behaviour over time*, not the sentence. So this is a **cold-start
personalization problem, not an NLP problem**, scored on the brutal behavioural metric
**corrections-to-convergence**, not accuracy-on-a-label. Verified on Daan's machine:
`kMDItemUseCount` reads **VSCode 162 vs Xcode 14** — the trap dies cold, zero sessions,
zero LLM. (Full evidence + numbers in `FINDINGS.md`; the plain-language case in
`STRATEGY.md`. Both are the durable record — read them, not this summary.)

**Decision.** App/site selection contains **no generative LLM.** Two clocks:

1. **Cold start (first sighting of an intent)** → the **on-device behavioural ensemble
   prior**, not the famous-app base table (the spike proved the base table *hurts*:
   it confidently shows famous-but-wrong apps the user then deletes — cold 3.43 vs the
   dumb baseline 2.66). The prior is `UsagePrior` (pure `IntentfulCore`): a keyword→
   category read of the *words* (`CategoryInference`, never the LLM), then the user's
   most-used **installed** apps in that category, ranked by an **ensemble** —
   `kMDItemUseCount` + `kMDItemLastUsedDate` recency + currently-running + our own
   activation counter (`Settings.appUsage`). Not one attribute: ≈half of apps read a
   null use-count, so the ensemble fills the gaps; when behaviour is silent the single
   most-famous installed app is the honest floor. Top pick + co-tools within 50%.
2. **Repeats** → the watch-loop: the lane the user **confirmed** last time, retrieved
   and replayed (recency-weighted), converging to zero edits by sighting 2–3. Loop 1
   (`LearnedMapping` / `LearnedLookup` / `SessionViewModel.learn`) **already ships
   this**; sharper recency-weighted retrieval is **Rung 2 (deferred)**.

The generative LLM keeps **only the fields where the signal IS in the words**: `minutes`,
`kind`, and exclusions ("no slack"). It **never names an app.** (An optional first-party
*encoder* — Apple `NLEmbedding`, not a generative model — is a ~11% repeat-matching
booster, **Rung 5, deferred**, taken only if the replay log proves it's worth it.)

**A measurement spine, from day one (Rung 4).** Loop 2 — improving the *method* without
experimenting on the user — needs ground truth, so every shaped session writes one
private, on-device `SessionLogEntry` `{when, tod, rawUtterance, summary, kind, source,
confidence, predicted, confirmed}` (`PersistedState.sessionLog`, additive + tolerant-
decode, never transmitted). `intentful export-log` (and a 🛠 debug button) dump it as JSON
that `eval/personalization/replay.py` replays through the exact spike harness, answering
the two named falsifiers on real data: (1) does real `kMDItemUseCount` rank the
*confirmed* tool first? (2) how often does the user name the tool in the utterance
(≥~75% ⇒ a substring extractor wins — still no LLM)? Favourite/recall starts are excluded
(restores, not predictions).

**Why.** A generative model can only reach for *"the famous app for this kind of task"*
— wrong for anyone with their own stack, and it never improves (its 50th guess = its
first). Watching is wrong at first too but reaches zero edits in 2–3 sessions and stays
there: **compounding beats cleverness.** The spike is unambiguous (cum normalized to the
dumb baseline=1.00, lower better): every generative-FM-as-picker variant loses — fame-
ordered 0.88, *fairly* modelled with true population-modal world-knowledge 0.81 — to every
behavioural/retrieval method; the zero-dep champion `Lex+Use` scores **0.56**. At cold
start a free `kMDItemUseCount` read **ties** the best-possible prompt (both ≈1.99); on
repeats watching wins decisively (converges by sighting 2 vs the FM's 5, with 30%+ of
intents never converging under it). The audit overturned exactly one overclaim ("no model
anywhere beats a perfect embedder" — a realistic *encoder* wins the repeat path by ~11%,
which is why the encoder is left open as Rung 5, not killed); the **product** claim — no
generative FM in the pick, behaviour owns cold start — survived every critic. 100% on-
device isn't privacy theatre; it's a structural moat a cloud competitor can't copy.

**Scope of validity (the honest boundary).** Holds for **idiosyncratic makers**
(`obvious_frac ≈ 0.35`, recurring intents, reasonably reliable use-count). It weakens
toward the baseline — but **never inverts to an FM win** — at high novelty / high intent-
count / high drift; under a cost that punishes confident-wrong picks the FM only *edges*
the champion at `obvious_frac = 1.0` (everyone uses the famous app), which is not the
beachhead. The cold-start prior also can't see CLI tools (no `.app` → no use-count) — that
blind spot is the watch-loop's job from session 1, by design. The replay log exists to
catch it if real usage falls outside this box.

**Consequences / status (Rung 1 + Rung 4 SHIPPED 2026-06-30).** New pure-core
`UsagePrior.swift` (`IntentCategory`, `CategoryInference`, `UsageCandidate`, the ranker)
and `SessionLog.swift`; `LearnedLookup.resolve` gains a `usageCandidates:` param and a new
`LaneSource.coldStartUsage` (fires only when nothing learned applies — a learned
correction always wins); the system reader `IntentfulIntelligence/UsageSignals.swift`
(`@MainActor` snapshot + `nonisolated` off-main metadata reads, warmed at launch so typing
never blocks); `HybridIntentParser` threads candidates through; `SessionEngine`/
`PersistedState` carry `sessionLog`; CLI `export-log` + the debug export + `replay.py`.
Pure-core tests pin "a fresh 'code …' suggests VSCode, not Xcode." **Deferred:** Rung 2
(recency-weighted retrieval), Rung 5 (`NLEmbedding` encoder) — both gated on the replay
log proving them. **This ADR inverts AI-SHAPING §4**, which is rewritten around the two-
clock model; `personalization-spike` memory and AI-SHAPING are updated to point here.

## ADR-0019 — The block list is a standing always-on wall; intentful is a menu-bar/notch resident (⌘Q hides, doesn't quit) _(2026-06-30, accepted; amends ADR-0017's "for the whole session"; relates ADR-0003 dev guard, ADR-0007 ambient island)_

**Context.** Two gaps surfaced from dogfooding. (1) The **block list** (`kryptonite`) only
bit *inside a session*: `decide()` short-circuited to `.open` whenever `phase !=
.focusing/.expired`, so with no intent set — or in companion mode — your hand-curated "never
here" list did nothing. That's backwards: the block list is the one rule you've decided holds
*regardless* of what you're doing. (2) The ambient island + menu-bar anchor (the product's
always-on presence, ADR-0007) shared the window app's process, so **⌘Q killed them** along with
the window — the resident part of a resident app died when you closed the incidental part.

**Decision.**
1. **The block list is a STANDING wall, not a session-scoped one.** `decide()` checks
   `kryptonite` **before** the phase guard, so a block-list target resolves to `.block` even
   idle / in companion mode; everything else still flows freely with no session (the gray
   one-breath stays session-scoped — it's friction for *this* intent's off-lane, which only
   exists mid-session). `operatingMode` was never an enforcement gate (companion ≠ "off"), so
   "even in companion mode" falls out for free.
2. **intentful is a menu-bar/notch resident.** `AppDelegate.applicationShouldTerminate`
   cancels ⌘Q (and `applicationShouldTerminateAfterLastWindowClosed → false`): closing the
   window orders it out and drops to `.accessory` (no Dock icon), and the single process keeps
   the `MenuBarExtra`, the morphing island, the activation watcher, **and the now-always-on
   block list** running. The real exit is **"quit intentful"** in the menu bar (`requestQuit()`
   sets a flag → `.terminateNow`). The window is a single `Window(id:)` scene so the menu/island
   can summon it back (`openWindow` / `makeKeyAndOrderFront`, with an `.intentfulReveal` fallback
   for the closed-window case).

**Why.**
- *Always-on wall.* A focus tool whose hard "no" evaporates the moment you're between sessions
  isn't a floor, it's a suggestion. The wall is self-authored curation (ADR-0017) — making it
  standing matches the user's mental model ("I told it never, so it means never") and is the
  precondition for intentful being trustworthy enough to lean on. It stays escapable by
  ⌃⌥⌘-Esc (the documented panic), never the 🎟️ break.
- *Resident lifecycle.* For a menu-bar/notch app the window is incidental and the ambient
  presence is the product. Tying the latter's lifetime to ⌘Q on the former is the bug. The
  standard menu-bar-app pattern (intercept terminate, explicit quit) makes the presence durable
  across ⌘Q and window-close.
- *Kept dev-guarded (ADR-0003 still holds).* The always-on wall rides the **dev guard**: only
  *armed* block-list targets actually hide/quit; the rest shadow-log ("would block"). The guard
  bounds the disruptive actuator's blast radius while it's built, and an *idle* wall that hides
  apps host-wide is exactly the radius to keep bounded for now. The always-on path is real and
  observable (idle wall hits show in the shadow log); it bites once you arm an item or disarm
  the guard. (Chosen deliberately over "block list bypasses the guard.")

**Explicitly deferred — the watchdog daemon.** A separate always-running agent (its own target,
cross-process state + IPC, a `LaunchAgent` with `KeepAlive`) would make the wall survive
**force-quit and crashes**, not just ⌘Q. We chose the in-process intercept now because (a) it
fully meets the stated need (⌘Q stops killing the notch/menu bar), (b) it's ~1 file, reversible,
and doesn't destabilize the pure spine, and (c) a force-quit-resistant auto-relaunching enforcer
pulls against the *bounded/dev-guarded* stance above and brushes the dangerous-tier/watchdog work
that's currently **paused** (ADR-0003 / CLAUDE.md). The intercept is not throwaway: a future
daemon reuses the same `SessionViewModel.shared` hub and lifecycle semantics. Revisit when
force-quit resilience is actually wanted.

**Consequences / status (SHIPPED 2026-06-30).** `SessionEngine.decide` lifts the `kryptonite`
check above the phase guard; `SessionViewModel.frictionCheck` drops its blanket phase guard so
`.block` is honored idle (the `.wait` gray path keeps its own session guard), still dev-guarded.
`IntentfulApp` gains the terminate-intercept + a `Window(id:)` scene; `MenuPanel` swaps `onOpen`
for an internal `reveal()` + a "quit intentful" action; new `IntentfulWindow.main`,
`Notification.Name.intentfulReveal`, and `RevealReceiver` (menu-bar-mounted) carry the reveal.
The island back-hero shows "← okay" for an idle wall hit (no session intent to go "back to").
Pure-core test pins "the block list bites with no active session." **Not changed:** the 🎟️ break
still frees only the gray zone (never the wall); panic (⌃⌥⌘-Esc) still drops enforcement for now.

**Amendment (2026-06-30, same day — dogfood overturned "keep it dev-guarded").** Live testing showed
the dev guard (ADR-0003) made the user's *real* curated block list **inert**: with `devGuardArmed`
on, only the tiny dev-armed set (Preview/Calendar/Steam/youtube/instagram/x) actually bit; a
hand-blocked app like WhatsApp got silently shadow-logged, so the always-on wall looked broken. The
guard's purpose — bounding *accidental* over-block while building the actuator — doesn't apply to a
deliberately-curated list. **Decision (option B, "no guard until further notice"):** the dev guard is
**off** — `SessionViewModel.devGuardArmed = false` (apps), and `syncLane` now feeds the browser layer
the user's **full block-list sites** instead of the 3-site `webArmedSites` subset (which is deleted).
The block list (and the gray friction) now enforce for real, for every target; the 🛠 debug toggle
still flips the guard live if we want the bounded set back. **Trade-off accepted:** with the guard
off, an *active session* frictions every off-lane app (enforce-all), and the per-site gray
one-breath enumeration is retired (the gray zone is the open-web/allow-list model, not a host list).
**Sites are always-on too (DONE + verified in Chrome, same day).** Block-list **sites** now enforce
with no session — full parity with the app wall (the original "even with no sessions" ask). It took
four coordinated layers, each of which carried a copy of the dev-armed subset: (1) `syncLane` writes
the user's full block-list sites as walls **always** (not `focusing`-gated) + keeps the heartbeat
fresh while any wall is held; (2) `intentful-bridge` gates `block`/`walls` by **freshness** (TTL),
not by `focusing` — a dead app still empties them → fail-OPEN, so the **never-stuck** guarantee is
intact; (3) the extension's `active` gate drops its `focusing` requirement (blocks whenever walls
exist); (4) the web-ext **manifest `host_permissions`** was `*://x.com/* | instagram | facebook`
only — broadened to `<all_urls>`, because MV3 `declarativeNetRequest` **redirect** rules need host
access to the matched URL and the block list is user-defined (the ext has no content scripts; this
is redirect capability only). Verified live: with no session running, navigating Chrome to a
block-listed site (youtube.com / slither.io) redirects to the wall. The bridge was also **registered
for Chrome** (`web-ext/native/register.sh`, the manifest was absent — Chrome had been on the
fallback set, which is why it differed from Safari). **Safari parity** still pending: the `.appex`
carries its own copy of `manifest.json` + the bridge, so it needs the same `host_permissions`
broadening + an Xcode rebuild.


---

## ADR-0020 — Site favicons: fetched directly + ephemerally, never via an aggregator _(2026-06-30, accepted; amends ADR-0005, softens the "100% on-device" identity within ADR-0001's spirit)_

**Context.** Sites were always the globe glyph (ADR-0005) — no per-site recognition,
which matters most for ADHD glance-parsing. The ask: show real favicons in the
block list / safelist and everywhere a site is depicted. But favicons require
network egress, and the **block list is the user's most sensitive list** (it can
reveal what someone struggles with) — so *how* we fetch is the whole decision.

**Decision.** Fetch each site's favicon **directly from that site**, never via a
third-party favicon aggregator (Google `s2/favicons`, DuckDuckGo `icons.duckduckgo`).
An aggregator would hand the user's entire block/safe list to one company in one
place — the worst outcome for the sensitive list. Direct fetch, with guards:
- **ephemeral `URLSession`** — no cookies, no history, no shared URL cache — so a
  favicon GET can't be correlated to the user's browsing identity;
- **on-disk cache** (`Caches/eu.intentful/favicons/`) — each host fetched at most
  once, then served locally;
- **best-effort + async** — globe until/unless an icon resolves; offline / 404 /
  non-image / SVG-only just stays the globe. In-memory negative cache per launch.
- fetch order: conventional `/favicon.ico` first (cheap, usually present), then
  parse the homepage `<link rel="…icon…">` (catches higher-res `apple-touch-icon`);
  http icon URLs are upgraded to https (ATS blocks plain-http loads anyway).

**Why this over the alternatives.** Two were rejected: (a) **aggregator** — simplest +
best coverage but leaks the whole list to a third party; (b) **read browser favicon
caches on disk** — truly zero-network but fragile (per-browser DB formats, profile
paths, permissions) and only covers already-visited sites. Direct-ephemeral keeps it
Apple-first-party (no new dep, honors ADR-0001), never reveals the list as a *set* to
anyone, and the only cost is a single direct GET per listed domain. The strict
"100% on-device" claim is softened to "on-device for everything that matters; favicons
are a direct, cookieless, cache-once fetch" — a deliberate, bounded trade for
recognizability. Founder chose this fork explicitly over keeping the globe.

**Consequences / status (SHIPPED 2026-06-30).** New `Sources/IntentfulUI/Favicons.swift`:
`FaviconStore` (`@MainActor ObservableObject`, `cached(_:)` pure read + `prefetch(_:)`
driven from each view's `.task`), `SiteTileIcon` (fill-the-frame tile arm) and
`SiteGlyph(host:size:tint:)` (fixed-size glyph for bespoke wells). `AppIcon` routes
`.site` → `SiteTileIcon`, so the island wall/gray block + lane grids get favicons free;
settings lists, inline chips, omni rows, and the dev guard swap their hand-rolled globe
for `SiteGlyph`. Verified live: youtube.com (`/favicon.ico`), slither.io (HTML-parse →
png, http→https), slither.com (no DNS → globe). **Not done:** snapshot harness renders a
single frame so it shows globes (async fetch hasn't landed) — not a regression; iOS port
will need the same store.
