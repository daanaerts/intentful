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

## ADR-0008 — The standing "rabbit-hole" list is a strong friction pause, not a wall _(2026-06-28, accepted)_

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
`mockups/home.html`.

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

**Consequences / status (HANDOFF — not yet in code).** No Swift written; mockups +
this ADR are the spec. Recommended build order: **(0)** read this ADR + the four
`theme-a-*.html` mockups + `Theme.swift`; **(1)** port tokens (palette, type, radii,
motion) + kill glass; **(2)** `Orb` flat; **(3)** home (field + ledger + assemble-on-
type); **(4)** shaping (apps/sites); **(5)** focusing (ring-with-time + controls +
more-time popover); **(6)** island (3 states); **(7)** friction/block; **(8)** complete.
Re-baseline `intentful-snapshot` PNGs as you go. **Open decisions:** ① **accent —
terracotta `#B1472B`/dark `#CF6044` vs muted steel-blue `#2F5D8A`/dark `#5B93CC`**
(the live question; muted-blue chosen specifically to dodge the AI indigo-500 tell —
compare `*-blue.html`); ② destination dark-mode (mockups are light-only); ③ the
licensed shipping typeface; ④ does a chosen 🎟️ break pause the focus clock (ADR-0012,
proposed yes). Updated `CLAUDE.md` design rule + the design-system memory to point here.
