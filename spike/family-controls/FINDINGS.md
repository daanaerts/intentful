# Spike findings — Family Controls on macOS (2026-06-30)

## ⛔ VERDICT: Family Controls / ManagedSettings **cannot block apps on macOS.**

The entire app-shielding stack is `@available(macOS, unavailable)`. It is **iOS /
iPadOS only**, and there is **no Mac Catalyst escape hatch** either. The frameworks
*ship in the macOS SDK* (so cross-platform code can reference them), but every type you
need to actually shield an app is unavailable when targeting macOS.

This kills the plan in `../../FAMILY-CONTROLS.md` as written: the "easy middle path" that
exists on iOS **does not exist on macOS at all.**

## How tested (reproducible, no signing needed)

`./run-probe.sh` — typechecks the real shield API surface (`availability-probe.swift`)
against the macOS SDK and the Mac Catalyst SDK. The answer lands at the
**API-availability gate**, so no entitlement, provisioning, or signed app was required —
a signed spike app would simply fail to compile.

- Toolchain: Xcode 26.6, Swift 6.3, macOS SDK 26.5, target `arm64-apple-macosx26.0`.

## Evidence

**1. Native macOS — the shield types are unavailable / not in scope:**
```
error: 'AuthorizationCenter' is unavailable in macOS
error: cannot find 'FamilyActivitySelection' in scope
error: 'ApplicationToken' is unavailable in macOS
error: 'ManagedSettingsStore' is unavailable in macOS
error: cannot find 'FamilyActivityPicker' in scope
```

**2. The SDK swiftinterfaces explicitly mark them unavailable on macOS:**
- `FamilyControls` macOS interface: **15** `@available(macOS, unavailable)` marks
  (incl. `AuthorizationCenter`). Note: `FamilyActivitySelection` / `FamilyActivityPicker` are
  not *among* those marks — they're compiled out of the macOS module entirely (hence "cannot
  find in scope" above), which is an even stronger form of unavailable.
- `ManagedSettings` macOS interface: **54** `@available(macOS, unavailable)` marks
  (incl. `ManagedSettingsStore`, `ApplicationToken`, `ShieldSettings`, the shield
  action handler).

**3. Mac Catalyst is not a workaround:**
```
[catalyst] error: no such module 'FamilyControls'
```
`FamilyControls` has **no `*-macabi` swiftinterface** in the SDK — it can't even be
imported under Catalyst. (`ManagedSettings` has a macabi interface, but without
`FamilyControls` there's no authorization and no app tokens, so it's moot.)

**4. Contrast — what IS macOS-native for true exec-blocking:** `EndpointSecurity`
(`<SDK>/usr/include/EndpointSecurity/EndpointSecurity.h`, the C `libEndpointSecurity`).
ESF's `ES_EVENT_TYPE_AUTH_EXEC` → `ES_AUTH_RESULT_DENY` is the macOS mechanism that
truly prevents launch (no flash). It is the hard EDR path (see below).

## What this means for "truly block apps on macOS"

There is **no easy OS-blessed app-blocker on macOS.** The realistic options collapse to:

| option | true no-flash block? | cost | verdict |
|---|---|---|---|
| **Host-safe maximum** — `hide()` + aggressive re-hide + graceful-quit-on-fresh-launch | ❌ brief flash; bypassable | none — host, no entitlement, ships now | **pragmatic default** |
| **Endpoint Security** — deny `AUTH_EXEC` | ✅ true, no flash, unbypassable | **hard**: org account + DUNS, special entitlement (Apple may **decline** a focus app), root **system extension**, signing **+ notarization**, dangerous **SIP-off VM** dev/testing | only if no-flash is a hard product requirement |
| **MDM / supervised config** | ✅ OS-level | requires device enrollment/supervision — **not** a consumer self-serve app | not viable |
| ~~Family Controls~~ | — | — | **impossible on macOS** (this spike) |

So the earlier "pivot ESF → Family Controls" decision is **moot on macOS** — there was
never a Family Controls option here. On macOS the real fork is: **host-safe (good enough,
ships now)** vs **Endpoint Security (the hard EDR road)**. Nothing in between.

## Recommendation

1. **Ship the host-safe maximum now** (hide + re-hide + graceful-quit-on-fresh-launch for
   the wall). Real "more drastic" blocking today, zero entitlement, zero risk.
2. **Pair it with the strong web blocking** (the ADR-0017 block page + lane work) — sites
   are where the leverage is, and the extension path is robust.
3. **Treat true no-flash app exec-prevention as Endpoint-Security-only**, and only pursue
   it if dogfooding proves host-safe isn't enough. Go in eyes-open on the EDR cost +
   rejection risk. Keep the ADR-0003 VM/watchdog/panic/fail-open invariants.
4. **iOS is where Family Controls shines** — if/when intentful has an iOS app, app-shielding
   there is the easy, intended path. Just not on the Mac.

## Files
- `availability-probe.swift` — the shield API surface we tried to use (the repro source).
- `run-probe.sh` — reproducible typecheck → verdict.
- `FINDINGS.md` — this file.
