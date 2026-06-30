# intentful — enforcement build plan (friction **and** block)

_Detailed plan for the 🔒 dangerous-tier. Companion to `PLAN.md`. Created 2026-06-27._

## The thesis: friction and block are one decision, two renders

"Slow it down" (warm timed pause) and "block it altogether" (won't open this
session) are **not two features**. They are the **same `decide(Target)` result
rendered by the same actuator** with a different policy on the end of the
countdown:

| policy | what `decide` returns | what the actuator does |
|---|---|---|
| **friction** | `.wait(s)` | interrupt → warm pause → **auto-release** after `s` |
| **block** | `.block` | interrupt → "not this session" card → **stays held** until session end / 🎟️ ticket / panic |

So the answer to "is one more important than the other?" is: **build them
together at every tier** — the marginal cost of `.block` on top of `.wait` is a
single enum case + one branch in the actuator. What actually differs in
difficulty is **not friction-vs-block** — it's the **enforcement-mechanism
tier**. That's the axis we sequence on (easiest/safest → hardest/most-dangerous).

**Product invariant (non-negotiable, from the locked voice):** even `.block` is
_"not this session,"_ never a literal inescapable cage. The 🎟️ get-out-of-jail
card and the ⌃⌥⌘-Esc panic key **always** dissolve any hold. We enforce hard; we
never trap. Words stay warm + lowercase; never punitive.

---

## The mechanism ladder (each rung renders BOTH friction and block)

| tier | mechanism | apps | sites | lockout risk | where built |
|---|---|---|---|---|---|
| **0** | floating overlay panel (current) | ✅ soft nag | — | none | host (done) |
| **1** | **app-side interrupt** — `hide()` / graceful `terminate()` on activation | ✅ real | — | none (never covers screen irreversibly) | **host, safe** |
| **2** | **true shield** — `CGShieldingWindowLevel` (+ optional `CGEvent` hotkey-swallow) | ✅ strong | — | **HIGH** | **VM only** |
| **3** | **browser extension** (MV3) + loopback bridge | — | ✅ real | low–med | host + careful bridge |
| **4** | **system filter / Apple shield** — `NEFilterDataProvider` (sites), Family Controls `ShieldConfiguration` (apps) | ✅ OS-level | ✅ OS-level | med | VM + 🍎 entitlement |

Key realization from the recon: **tier-1's tech already ships in the codebase.**
`applyClearOnStart()` already does `hideOthers()` (suspend) and graceful
`terminate()` (quit) as a one-time sweep at session start
(`SessionViewModel.swift:211`). Tier 1 is mostly **promoting that one-shot sweep
into the continuous activation watcher** — and the data model already carries
the policy fields (`EnforcementIntensity.hard`, `kryptonite`/`blocklist`,
`suspendList`) "stored-but-not-yet-enforced." So the easiest, safest, most
impactful next step gives us **real blocking AND biting friction for apps, on
the host, reusing proven code.**

---

## Phase A — spine: teach `decide()` to say "block" (pure, host, ~zero risk) — ✅ DONE (2026-06-27)

_Shipped: `AccessDecision.block`; `Plan.blocked` lane (defaulted + tolerant decode);
`decide()` returns `.block` for kryptonite, `plan.blocked`, and `.hard` off-lane;
`blockForSession()` holds, `allow()` lifts; `finalize()` routes kryptonite →
`blocked`. CLI `describe()` + `frictionCheck()` handle `.block` (UI shows it as the
strongest pause until Phase B). **26 tests green**, whole package builds, friction
path unregressed._

> **Superseded for the standing list by ADR-0008 (2026-06-28).** The standing
> rabbit-hole list (`kryptonite`) now resolves to a **strong warm pause**
> (`.wait(kryptoniteDelay)`), not `.block`, and `finalize()` no longer routes it
> into `Plan.blocked` — the science default (escapable friction, not a wall). The
> `.block` render itself is unchanged and still reached via `plan.blocked` (per-session
> "not this session" holds) and `.hard` intensity; it's the future opt-in escalation
> for standing rules. **27 tests green.**

The shared abstraction both renders read from. Small, deterministic, fully
unit-tested — no system APIs.

- `IntentfulCore/Models.swift`: `AccessDecision` gains `.block` →
  `enum AccessDecision { case open; case wait(TimeInterval); case block }`.
- `IntentfulCore/SessionEngine.swift` `decide()`:
  - per-app **rabbit-holes** (today's `kryptonite`) → `.wait(kryptoniteDelay)`, a
    strong warm pause (ADR-0008 default). `.block` is the future per-rule opt-in
    "hard wall" escalation, not the default.
  - whole-session **`.hard`** intensity → every off-lane target returns `.block`
    instead of `.wait(frictionDelay)`.
  - new per-session **"not this session"** set (the card's product home) → `.block`.
- Tests in `IntentfulCoreTests`: block beats wait beats open; safelist still
  overrides; `.hard` blankets off-lane; panic/ticket clears a block (engine-level
  `allow()` already does this — add coverage).

**Decision knobs (defaults chosen; flip in settings):**
- **blocklist = true block** (not 90 s wait) once block-capable. _Default on._
- **`.hard` intensity = whole-session block.** _Default off; `.friction` stays default._
- **block default action = `hide`, not `quit`** — reversible, no data-loss; quit
  is opt-in (consistent with PLAN's open decision "auto-close = hide, leaning hide").

Risk: none (pure). Reversible: trivially. **Do first, regardless of tier.**

---

## Phase B — tier 1 actuator: real app enforcement on the host (safe)

**B0 — dev enforcement guard (blast-radius limiter) — ✅ DONE (2026-06-27).**
Before any hide/block behaviour exists, enforcement is gated so it can only ever
disrupt an **armed allowlist** (seeded: Preview, Calendar, Steam · youtube/
instagram/x). Everything else that `decide()` would pause/block is
**shadow-logged** — deduped + counted, shown in the 🛠 debug screen, never acted
on (no hide, no panel, no notification spam). One-tap arm/disarm; an "enforce all
(disarm)" switch removes the guard only when deliberately chosen. Lives in
`DevGuard.swift` + `SessionViewModel` (`devGuardArmed`, `armedTargets`,
`shadowLog`, gated inside `frictionCheck`). This is how we build every disruptive
tier safely (B/D/E) — see ADR-0003.

**B1 — hide-on-activation + the two cards — ✅ DONE (2026-06-27).** `frictionCheck`
now returns a `Friction` result (`.pause(seconds,strong)` / `.hold`); the watcher
hides the off-lane app (`app.hide()`, reversible) and presents the **pause card**
(ring + countdown → auto-release via `unhide`) or the **"not this session" hold
card** (`presentHold`: no ring, no "add to session", held — escapes are 🎟️/back/
panic). One shared `FrictionInterstitialView` (new `held` mode). All gated by B0,
so it only ever fires on the armed set. Snapshot: `8b-not-this-session`.
**B2 — the block FEEL: park + native notification (the central interaction) — 🚧 EXPLORING (2026-06-27).**
Dogfooding the overlay surfaced that it's the *wrong model* for the most central,
most emotionally-charged moment (the dopamine grab): the app **opened then got
nagged** (hit lands first, then we annoy), "back" returned you to the bad app, and
alt-tab wouldn't clear the modal. Reframe into **two layers**:
- **Enforcement** (what happens to the app): **park it** — `hide()` instantly so it
  never really opens, focus snaps back to your work on its own. Reversible, **never
  `terminate()`** (zero data-loss risk, even mid-launch).
- **Communication** (how we tell you): a **native macOS notification**, not a
  screen-stealing overlay — you're never trapped; switching away is fine.

Core principle: **never let the user eject from intentful and spiral.** Both
options live on *our* surface so we stay in the loop even during a lapse —
"you ate the snack, it's okay, let's contain it," not rage-quit. **Options (STILL
EVALUATING, marked in code):** ① _allow this session_ (legit — it belongs to the
intent) · ② _just 5 min_ (a **contained** indulgence: counted as an honest detour,
auto re-parks after the window). Open: 3×-in-a-row follow-up, timing, escalation.

**⚠️ V1 (native notification) is DEAD for our use case — macOS/iOS Focus suppresses
notifications, and our users are almost always in a Focus while working.** A
focus app can't announce via the very channel Focus mutes. Key learning: **our own
window is Focus-immune; a notification is not** (the floating capsule already proves
a panel floats over everything, Focus or not). `BlockAnnouncer.swift` deleted.

**Now building V2 (primary): a branded soft-toast we draw ourselves** —
`BlockToast.swift` (`BlockToastController` reuses the capsule's all-Spaces /
full-screen-aux floating panel → Focus-immune) + `vm.indulge`. Transient (~7 s;
the *park* enforces, the toast just notices + offers options), top-center under the
capsule, two chips (allow this session · just 5 min) + dismiss. Snapshot:
`8c-block-toast`. The timed-pause + hold OVERLAYS (`presentPause`/`presentHold`)
stay as alternative building blocks but are bypassed. _V3 (gentlest): silent park +
a capsule "n parked" tally — still on the table if the toast feels too present._

Upgrade `AppActivationWatcher` + `FrictionPanelController`
(`IntentfulUI/Enforcement.swift`) from "show our panel over our window" to
"actually interrupt the off-lane app," rendering **both** policies:

- **friction (`.wait`)**: on off-lane activation → `app.hide()` (so the
  distraction physically leaves the screen — the pause now *bites*) → warm
  countdown → on expiry `app.unhide()`/reactivate (the honest auto-release that
  already counts a detour).
- **block (`.block`)**: on off-lane activation → `app.hide()` (or graceful
  `terminate()` if the user opted into quit) → **"not this session"** card
  (warm, with the 🎟️ ticket as the sanctioned escape). Re-activation re-hides.
  No countdown — it holds.

Reuse the **existing, proven** helpers — don't reinvent: `hideOthers()` pattern,
graceful `terminate()` (never `forceTerminate()` — the codebase's stated rule so
apps can still prompt to save), the safelist/Finder/self exclusions, the detour
accounting, `bumpUsage`.

New UI: a **"not this session" card** — a sibling of `FrictionInterstitialView`
with no ring, block copy, and only 🎟️ + "← back" (no "add to session" when the
app is on the blocklist; offer "allow just this once" only for `.hard`-blanket
blocks, not for deliberate blocklist entries).

Safety: **no lockout possible** — we never cover the whole screen irreversibly;
the menu-bar toggle, ← back, 🎟️, and ⌃⌥⌘-Esc panic all stay live; hide is
reversible; quit is graceful. Ship behind the **existing default-off** toggle.

Verify on host: snapshot the new card (`intentful-snapshot`); live-run
(`IntentfulApp`), toggle enforcement on, switch to an off-lane app → it hides +
pause/card; confirm panic + ticket + toggle-off all release.

**This phase alone delivers the user's ask — friction _and_ block for apps —
safely, first.** Everything below is "stronger / wider," gated on the VM.

---

## Phase C — VM substrate (infra; safe to build; the gate to tier 2+)

Stand up the disposable macOS VM so the lock-you-out mechanisms are built where
a bug costs a `tart delete`, not a reboot.

- **Tart** (Apple-Silicon native, free for personal use). Host verified ready:
  brew ✅, 1.2 TB free ✅, arm64 ✅, macOS 26.5.1 ✅. (Install kicked off.)
- **Golden image** → `tart clone` **per test** (immutable base; throw clones away).
- **SSH lifeline**: even with the screen fully shielded inside the VM, SSH in and
  `pkill IntentfulApp`. The VM can't trap us.
- **Panic + watchdog** baked into every dangerous build before it runs:
  - ⌃⌥⌘-Esc global panic (`PanicHotKey` already exists, permission-free Carbon
    hotkey) tears down **any** shield/tap unconditionally.
  - **Dead-man's-watchdog**: a separate lightweight process that drops the shield
    if the app stops heart-beating (so a hang never = a stuck shield).
- Scripts: `vm/golden.sh` (build base), `vm/spawn.sh` (clone + boot + mount repo
  + ssh), `vm/run-dangerous.sh` (build inside clone, run with watchdog).

Risk: building it is safe (infra). It exists **specifically** to de-risk D.

---

## Phase D — tier 2 actuator: the true shield (DANGEROUS — VM only)

Promote the hold from a dismissable panel to a real shield, rendering both
policies:

- `CGShieldingWindowLevel()` window above the menu bar that can't be
  clicked/cmd-tabbed behind.
  - **friction**: shield auto-dismisses on countdown (same timing/copy as tier 1
    — it *inherits* the validated feel).
  - **block**: shield holds until session end / 🎟️ / panic.
- _Optional, extra-dangerous:_ `CGEvent` tap to swallow ⌘-Tab/⌘-Q while shielded
  — **must** never swallow the panic combo; auto-disables on timeout; watchdog
  mandatory.

Hard invariants (enforced in code, asserted in tests/manual matrix): panic always
wins; watchdog always wins; shield self-expires if the session object goes nil.

**Build/test ONLY inside the Phase-C VM.** Never run an un-watchdogged shield on
the host.

---

## Phase E — tier 3: website friction **and** block (sites reach app parity)

Sites are the other half of distraction; same two-policy render (the engine stays
the single brain). **Revised 2026-06-27 after deep research — full detail in
`PHASE-E.md`, decision in DECISIONS ADR-0004.** The headline change: an extension
alone reproduces Freedom's "browser-specific & leaky" weakness, and a loopback
`NWListener` is the wrong transport — so Phase E becomes **two renderers of one
decision** (and merges with the old Phase F):

- **System content filter = the robustness floor.** `NEFilterDataProvider`
  (paired with a `NEDNSProxyProvider` name oracle) is **browser-independent**
  (every browser + non-browser app at once), disables **atomically/residue-free**,
  and is **self-serve on macOS** (no MDM/supervision — VERIFY the consumer
  Developer-ID path in the VM). It sees only IP + TLS-SNI host, so it does
  **hostname-level** policy only.
- **MV3 extension = the warm friction layer** on the 80% happy path (Chromium →
  Firefox → Safari-web-extension-in-app). It has full URL/path/nav-type/`Sec-Fetch`
  fidelity, so it does the **precise** consumption-vs-plumbing classification and
  renders the in-browser pause/"not this session" card. **Instant + never-stuck
  via DNR `session` rules** (in-memory, atomic add/remove, auto-purge on browser
  shutdown — never `dynamic`).
- **Transport = browser Native Messaging, not `NWListener`** (only clean Safari
  path; `allowed_origins` authenticates the caller; sidesteps Chrome-142 LNA). The
  host is a thin stub forwarding `decide(host)` to the engine over XPC.
- **Never-stuck (the founder's pain #1):** persist the **session end-time** as
  truth and put it **inside each enforcer** so it **self-expires** even if the UI
  dies; heartbeat/dead-man's-switch + reconcile-on-launch; 🎟️/panic force-clear
  both layers. (SelfControl's model; the opposite of Freedom's stranded
  system-proxy + server-authoritative state.)
- **Gate consumption, pass plumbing (the founder's pain #2 — SSO):** block a
  top-frame user-initiated navigation to a **content path**, never the transient
  auth machinery; an always-pass **auth allowlist sits above any block** (seed list
  in `PHASE-E.md` §5). Block `www/m/music.youtube.com`, **never `*.youtube.com`**;
  always-allow `accounts.youtube.com`/`accounts.google.com` → "Sign in with Google"
  survives a hard YouTube block.
- Engine already models sites type-agnostically (`Target.site(host:)`,
  `TargetMatcher`, Phase A `.block`) — only core change is seeding the auth
  allowlist.

Sequence (PHASE-E.md §6): **E0** dev-guard-for-sites (extend ADR-0003) → **E1**
extension (host-safe, ships first) → **E2** system filter + DNS proxy (VM-built,
fail-open + watchdog + explicit deactivation validated in the Tart VM).

Risk: extension is sandboxed (host-safe); the system filter is dangerous-tier
(VM + the macOS-26 "Deletion Impossible" / fail-closed hazards — test under panic
+ watchdog before any host run).

---

## Phase F — tier 4 (later, 🍎 entitlement): OS-level, browser-independent

The Apple-blessed, hard-to-bypass versions of the **same two policies**:
`NEFilterDataProvider` system content filter (sites, any browser) and Family
Controls `ShieldConfiguration` (apps). Needs Network-Extension / Family-Controls
entitlements + system-extension approval + notarization → Developer ID. Build in
VM. Deferred — A→E deliver the product feel first.

---

## Sequence (easiest/safest first, both policies at each rung)

1. **A** — `.block` in the engine + tests. _(pure, now)_
2. **B** — tier-1 app interrupt: friction **and** block for apps, on host. _(safe, the big win)_
3. **C** — Tart VM substrate. _(infra; image downloading in background during A/B)_
4. **D** — tier-2 true shield in the VM: stronger friction **and** block for apps. _(dangerous)_
5. **E** — browser extension + bridge: friction **and** block for sites. _(medium)_
6. **F** — `NEFilterDataProvider` / Family Controls. _(later, entitlement)_

Friction and block are never split across phases — each phase ships both. The
phases are rungs of enforcement **strength**, not a friction-then-block order.

## Open decisions (defaults picked; easy to flip)
- block action: **hide** (default) vs quit (opt-in). _leaning hide._
- rabbit-holes (kryptonite): **strong warm pause** (default, ADR-0008) vs a future per-rule hard-wall opt-in.
- `.hard` whole-session block: **off by default** (`.friction` stays the default feel).
