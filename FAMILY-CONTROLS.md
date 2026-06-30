# FAMILY-CONTROLS.md — true "app won't open" tier (TODO, execute later)

> **⛔ INVALIDATED 2026-06-30 by the feasibility spike — DO NOT EXECUTE this plan.**
> Family Controls / ManagedSettings app-shielding is **`@available(macOS, unavailable)`**
> — it does **not** work on macOS (native *or* Mac Catalyst); it's iOS/iPadOS only.
> Proof + re-orientation: **`spike/family-controls/FINDINGS.md`** (run
> `spike/family-controls/run-probe.sh` to reproduce). On macOS the only true no-flash
> app block is **Endpoint Security** (the hard EDR road); otherwise it's the **host-safe
> maximum** (hide + re-hide + quit-on-fresh-launch). The plan below is kept as the record
> of what was considered — the *Family Controls* mechanism is dead on macOS; the host-safe
> Interim section is still valid and the recommended next step.

**Status: ⛔ INVALID (Family Controls is macOS-unavailable).** Original intent below.
Decision trail 2026-06-30. Companion to `ENFORCEMENT.md`. Touches `ADR-0003`
(dangerous-tier VM/watchdog) and `ADR-0017` (the wall).

---

## Goal

Make a **block-list / set-aside (wall) app truly not open** — ideally no window
flash at all. Today the host actuator (`Enforcement.swift` `AppActivationWatcher`)
lets the app launch, then `app.hide()`s it — so it flashes, then disappears, then the
island says it's hidden. The founder doesn't want the flash; they want "it just
doesn't open."

## The decision: **Family Controls, not Endpoint Security**

We evaluated both macOS mechanisms for truly preventing app launch and chose
**Family Controls (Screen Time API)** — `ManagedSettings` app shielding.

### Why Family Controls (the chosen path)
- It's the API Apple **built for exactly this** (Screen Time; what Opal / one sec /
  Jomo use). Legit focus/parental apps get the entitlement routinely.
- **Development entitlement is self-serve in Xcode** — no request form, no
  notarization, **full shielding power locally**. Distribution entitlement (for
  shipping to testers) needs the form + notarize, later.
- **No root, no system extension, no SIP-off, no VM-brick risk.** In-process
  framework + standard signing.

### Why NOT Endpoint Security (rejected — don't re-litigate)
- ESF (`com.apple.developer.endpoint-security.client`, deny `ES_EVENT_TYPE_AUTH_EXEC`)
  is the only thing that **guarantees zero-flash**, but it's the security-vendor /
  EDR road: **Organization account + DUNS**, the entitlement is hard to get and
  **may be denied for a focus app**, requires a **root system extension**, signing +
  **notarization**, and dangerous **SIP-disabled VM** testing (a misfiring exec-denier
  can stop *every* app from launching). Multi-week, high-risk, positioning mismatch.

### The honest tradeoff we accepted
- Family Controls **may not be perfectly no-flash** on macOS, and macOS app-shielding
  has historically **lagged iOS**. Must verify on macOS 26 (see Feasibility spike).
- If a *literal* zero-flash guarantee turns out to be a hard product requirement and
  Family Controls can't deliver it, ESF is the only fallback — revisit then.

---

## Notarization vs entitlement — don't conflate (clarified 2026-06-30)

- **Notarization** = Apple's *automated* malware scan (minutes, free, no human) for
  apps distributed **outside the App Store**. It makes *other people's* Macs trust a
  downloaded app. It **does not grant entitlements** and is **not needed to run
  locally**.
- What gates the **capability** = **code signing + a provisioning profile that
  includes the entitlement** — separate from notarization.
- ⇒ **You can dogfood locally with full Family Controls power, no notarization, no
  approval form**, via the **development** entitlement + a dev provisioning profile +
  the paid account, signed and run on your own Mac. Notarization + the distribution
  entitlement only enter when handing a build to *other* testers.

---

## Prerequisites checklist

- [x] **1. Paid Apple Developer membership** ($99/yr) — *done.*
- [x] **2. Apple Development signing cert + Mac registered to the team** — *done.*
- [ ] **3. App ID + development provisioning profile with Family Controls.**
      Don't hand-build in the portal (Family Controls is fiddly there). Let **Xcode
      auto-manage**: with "Automatically manage signing" on + Team selected, ticking
      the **Family Controls** capability makes Xcode register the App ID, enable the
      capability, and generate the dev provisioning profile. ~3 clicks once the signed
      app target exists. (Implementer sets up the target so the boxes are there to tick.)
- [ ] **4. App Sandbox + authorization.**
      - *Authorization* — trivial: one `AuthorizationCenter.shared.requestAuthorization(for: .individual)`
        at launch → one-time system prompt, approve once. (Implementer's code.)
      - *App Sandbox* — **the one real gotcha.** macOS Family Controls generally
        requires the app to be **sandboxed**, which may collide with the host-side work
        the rest of the product depends on. **Must be verified before restructuring the
        build** (see Feasibility spike).

---

## ⚠️ Feasibility spike — DO THIS FIRST (before touching the build system)

Read-only research + a tiny probe. De-risks the sandbox question before any
restructure:

1. **Does macOS 26 Family Controls require App Sandbox** for the main app, or can
   shielding live in a separate sandboxed component while the main app stays
   unsandboxed?
2. **Does App Sandbox break the existing host-side enforcement?** Specifically under
   sandbox, can intentful still:
   - `hide()` / graceful `terminate()` **other** apps (`NSRunningApplication`) — the
     host-safe actuator + clear-space rely on this;
   - read the installed-apps catalog (Spotlight / `AppCatalog`) — needs verifying under
     sandbox;
   - reach `~/Library/Application Support/intentful/` for `state.json` + `lane.json`
     (sandbox relocates these into the app container — the **bridge** is a separate
     process and must agree on paths).
3. **Does macOS app-shielding actually deliver the no-flash block** the founder wants
   on macOS 26 (vs iOS), and how crisp is the shield UI?

**Possible outcome:** if sandbox breaks host enforcement, isolate Family Controls
shielding into its own **sandboxed target** (e.g. a small helper / `DeviceActivityMonitor`
component) and keep the main app's host-side powers intact — rather than sandboxing the
whole app.

---

## Build plan (after the spike)

1. **Engine → shield bridge.** Drive `ManagedSettings` `shieldApplications` from the
   engine's decision: wall targets (`decide() == .block` — kryptonite/blocklist +
   per-session holds) get OS-shielded; lifted on session end / 🎟️ / panic. Keep the
   spine pure — `decide()` stays the brain; this is just another actuator rendering
   `.block`.
2. **Authorization flow** — `requestAuthorization(for: .individual)` once; handle
   denied/again.
3. **Signing + capability wiring** — Xcode-managed app target carrying the Family
   Controls + App Sandbox capabilities; entitlements plist. Aligns the bundle id with
   the App ID.
4. **Build-structure change (notable):** the signed Family-Controls GUI build goes
   through **Xcode/xcodebuild**; `swift build` / `swift test` / `intentful-snapshot`
   stay as-is. Keep all code in the SwiftPM package as the source of truth; the Xcode
   target just owns signing/capabilities. Update `bundle-app.sh` / `CLAUDE.md` dev-loop
   notes accordingly.
5. **Keep the host-safe layer beneath it** as the dev-guard fallback (armed set) +
   the layer that works without the entitlement (see Interim).
6. **Safety invariants carry over** (ADR-0003): ⌃⌥⌘-Esc panic + the dev-guard armed
   set still bound it; fail-open (a hang never strands a shield); session-end self-expiry.

## Distribution (later, when handing to testers)
- Request the **distribution** Family Controls entitlement (the form — human review;
  routine for focus apps).
- **Notarize** the Developer-ID build (automated).
- Until then: local dogfood only, dev entitlement.

---

## Interim (not blocked on any of this) — ship now

The **host-safe maximum** is a separate, immediately-shippable improvement and the
correct fallback layer beneath the OS shield:
- hide instantly + **re-hide aggressively** on every re-activation;
- for the **wall only**, graceful-`terminate()` an app the wall **just launched this
  activation** (fresh launch ⇒ no unsaved work) so it doesn't linger hidden — never
  quit an already-running app (reversible hide only, zero data loss).

This gives real "more drastic" blocking today while Family Controls is set up. (Also in
scope this session and unrelated to this tier: clear-space robustness, the bigger gray
one-breath island, and the ADR-0017 web block page.)

---

## On execution: record as an ADR
When built, write a `DECISIONS.md` ADR capturing: the unpause of the dangerous tier,
the ESF→Family-Controls choice + rationale above, the sandbox-isolation outcome from the
spike, and update the `CLAUDE.md` dangerous-tier hard rule (currently says VM work is
PAUSED) to reflect the Family-Controls app-shield path + its host-safe fallback + the
retained panic/armed-set/fail-open invariants.
