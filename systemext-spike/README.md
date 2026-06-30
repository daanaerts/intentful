# systemext-spike — Phase E2 feasibility scaffold

_Reference scaffold from the **2026-06-27 Phase E2 feasibility spike**. **Not a
build target** (the repo is SwiftPM; a signed system extension needs an Xcode
project — see Gaps). Full design: [`../PHASE-E.md`](../PHASE-E.md); decision:
`../DECISIONS.md` ADR-0004._

## Verdict: **GO** (~90% confidence)

A **consumer Developer-ID, notarized, unsandboxed, NON-MDM** macOS app **can** ship
a NetworkExtension **system-extension** content filter (`NEFilterDataProvider`) +
DNS proxy (`NEDNSProxyProvider`) to normal Macs. The capability is **self-serve**
in the Developer portal — **no Apple approval, no MDM, no supervision**.

- **Apple's canonical statement** (DTS, [forum 67613](https://developer.apple.com/forums/thread/67613)): *"Any developer can now use the Network Extension provider capability like they would any other capability"* — explicitly covering "Content filters via `NEFilterDataProvider`." The old email/request gate is retired. (Only `app-push-provider`, Hotspot Helper, and the macOS-26 URL-filter **OHTTP-relay add-on** still need Apple approval.)
- **No macOS supervision gate** — [TN3134](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)'s supervised/managed restrictions are the iOS/tvOS/visionOS rows, not the macOS system-extension rows.
- **Existence proofs:** **LuLu** (Objective-See, open source) ships this exact stack; its `App.entitlements` = `content-filter-provider-systemextension` + `com.apple.developer.system-extension.install` + app group, **no `app-sandbox` key**. Little Snitch (commercial) and AdGuard corroborate.

## Verified on this host (macOS 26.5.1 · Xcode 26.2 · Swift 6.2.3 · 2026-06-27)

- The Swift in this dir **type-checks clean, 0 warnings** against the MacOSX26.2 SDK:
  `xcrun swiftc -typecheck -target arm64-apple-macos26.0 *.swift`
- `NetworkExtension` + `SystemExtensions` frameworks present in the SDK.
- The filter flow exposes `remoteHostname` (SNI), `remoteFlowEndpoint` (IP — the
  modern, non-deprecated property), and `sourceAppAuditToken` (per-app) — exactly
  the "host/SNI + per-app, IP-only-for-Chrome" model in PHASE-E.md.
- `NEFilterManager.isEnabled` + `saveToPreferences` (the **atomic, residue-free**
  toggle — the cure for Freedom's "stuck on") exist as designed.
- `systemextensionsctl developer` **refuses while SIP is enabled** → sysext dev
  iteration **must** happen in the Tart VM (SIP off there; host SIP stays on).

## Gaps to close before E2 ships

1. ~~**Developer ID Application cert**~~ ✅ **created 2026-06-28** —
   `Developer ID Application: Wildflyer B.V. (A3WF756PG4)`, the **org** account and
   the identity intentful ships under (distinct from the personal `NZAQZ23W6H` dev
   team). **→ Register all E2 App IDs, the app group, and the provisioning profiles
   under the Wildflyer team (A3WF756PG4), and set the Xcode project's team to it**,
   so `$(TeamIdentifierPrefix)` (and the `A3WF756PG4.com.intentful` app group) match
   between dev and release. _Back up the cert's private key as a password-protected
   `.p12` — Apple cannot regenerate it, and Developer ID cert slots are limited._
2. **An Xcode project.** SwiftPM + the repo's `bundle-app.sh` (ad-hoc `codesign
   --sign -`) **cannot** produce a signed/provisioned `.systemextension`. E2 needs
   an Xcode project: 1 app target + 2 system-extension targets, manual signing,
   hardened runtime, an **embedded Developer-ID provisioning profile in the app AND
   in each sysext** (the NE entitlement is *restricted*).

## Entitlements (drop-in files here; values confirmed against LuLu)

| file | key bits |
|---|---|
| `App.entitlements` | `system-extension.install`=true · NE=[`content-filter-provider-systemextension`, `dns-proxy-systemextension`] · app-group · **unsandboxed** |
| `FilterExtension.entitlements` | NE=[`content-filter-provider-systemextension`] · app-group |
| `DNSProxyExtension.entitlements` | NE=[`dns-proxy-systemextension`] · app-group |

## Activation UX — two unavoidable prompts (design warm onboarding around them)

1. **Install** the sysext → `OSSystemExtensionRequest.activationRequest` → user
   approves in **System Settings → General → Login Items & Extensions** (admin).
2. **Enable** filtering → `NEFilterManager.saveToPreferences(isEnabled:true)` →
   *"intentful would like to filter network content"* → **Allow**.

Cannot be auto-approved without MDM. Re-enabling within a session is silent.

## macOS-26 hazards to TEST IN THE VM (the ~10% risk — none are gatekeepers)

- **"Deletion Impossible":** trashing the app / `deactivationRequest` **silently
  fails to remove the sysext** on macOS 15.3 + 26 ([obdev](https://obdev.at/blog/deletion-impossible-2/)).
  Ship an in-app uninstaller that calls `deactivationRequest` **and** guides the
  System-Settings removal; keep Team+Bundle IDs **stable across versions**.
- **Filter-attach regression:** LuLu 4.2.1's filter reportedly *never attaches* on
  macOS 26.2 (flow refcount stays 0, [LuLu #825](https://github.com/objective-see/LuLu/issues/825)).
  **Must confirm our `NEFilterDataProvider` actually receives flows** on the target
  26.x build before trusting E2.
- **Fail-open vs fail-closed** on sysext crash; **dev-mode + SIP** exact interaction
  — measure under the ⌃⌥⌘-Esc panic + watchdog.

## Apple Developer setup — exact steps (do this when you start E2)

You're already in the paid **Apple Developer Program** (your shipped iOS app proves
it) — that **same membership** covers everything below (macOS Developer ID + the NE
/ System-Extension capabilities; no second enrollment, no extra fee). You only need
to **mint one new certificate** and **register three identifiers**. Your iOS app
rides an *Apple Distribution* (App Store) cert; macOS-outside-the-App-Store needs a
**Developer ID Application** cert — a different cert type from the same account.

### A. Certificate (one-time, ~2 min)
- Create **Developer ID Application**: Xcode → Settings → Accounts → (your team) →
  **Manage Certificates** → **+** → **Developer ID Application**. (Account-Holder /
  Admin only — that's you on your own team.)
- Keep your existing **Apple Development** cert for the VM dev loop.
- *(Optional)* **Developer ID Installer** cert only if you ship a `.pkg`; a notarized
  DMG doesn't need it.

### B. Three App IDs + capabilities (portal → Certificates, Identifiers & Profiles → Identifiers → +)
Register three **explicit** App IDs; tick these capabilities on each, then **Save**.
After enabling a capability you must **regenerate** that App ID's provisioning
profiles so the new profile carries the `networkextension` entitlement allowlist.

| App ID (bundle id) | role | capabilities |
|---|---|---|
| `com.intentful.app` | container app | **Network Extensions** · **App Groups** |
| `com.intentful.filter` | content-filter sysext | **Network Extensions** · **App Groups** |
| `com.intentful.dnsproxy` | dns-proxy sysext | **Network Extensions** · **App Groups** |

(`com.apple.developer.system-extension.install` is **not** a portal checkbox — it's
added by Xcode's **System Extension** capability on the app target, step D.)

### C. App Group (portal → Identifiers → App Groups → +)
- Create one group matching the `application-groups` value in the `*.entitlements`
  here (`$(TeamIdentifierPrefix)com.intentful`, i.e. `<TeamID>.com.intentful`).
  Assign it to all three App IDs — it's the app↔sysext IPC channel.

### D. Xcode capabilities on the targets (Signing & Capabilities → + Capability)
- **App target:** System Extension · Network Extensions · App Groups.
- **Each sysext target:** Network Extensions · App Groups.

### E. Dev signing for the VM loop — the easy path, use this first
- **Apple Development** cert + **Automatic** signing (Xcode registers the App IDs +
  dev profiles for you).
- Use the **non-suffixed** NE values in dev: `content-filter-provider`, `dns-proxy`
  — **not** the `-systemextension` variants. ⚠️ The committed `*.entitlements` here
  use the **release** (suffixed) values, so keep a dev entitlements variant (or a
  build-config swap). Dev signing **fails** if you point an Apple-Development profile
  at the suffixed values.
- In the VM: `csrutil disable` (Recovery) → `systemextensionsctl developer on` → run
  from the build folder, iterate **without notarizing**, snapshot between runs, keep
  the ⌃⌥⌘-Esc panic + watchdog.

### F. Release signing — Developer ID (the manual inside-out re-sign)
⚠️ **Xcode 26's "Direct Distribution" export does NOT work for an NE system
extension** (Apple bug; fixed in Xcode 27.0b1+). You're on **26.2**, so re-sign by
hand. _(This is purely a build-**tooling** quirk and is independent of the OS you
ship to — the macOS floor is set by the **deployment target**, so 26.2 ships to
macOS 26 and earlier just fine. No need for the beta; just script the re-sign, or
move to Xcode 27 when it's stable for the one-click export.)_ You need the **Developer ID Application** cert, **two** Developer ID
provisioning profiles (one for the app, one for *each* sysext — `.provisionprofile`,
the Developer-ID variant), and the **`-systemextension`** entitlement values (what's
committed here).

```bash
# 1. assemble from the Xcode archive
ditto "Intentful.xcarchive/Products/Applications/Intentful.app" "Intentful.app"

# 2. embed the Developer ID provisioning profiles (app + each sysext)
cp Intentful_DevID.provisionprofile  "Intentful.app/Contents/embedded.provisionprofile"
cp Filter_DevID.provisionprofile     "Intentful.app/Contents/Library/SystemExtensions/com.intentful.filter.systemextension/Contents/embedded.provisionprofile"
cp DNSProxy_DevID.provisionprofile   "Intentful.app/Contents/Library/SystemExtensions/com.intentful.dnsproxy.systemextension/Contents/embedded.provisionprofile"

# 3. re-sign INSIDE-OUT (sysexts first, then any frameworks/helpers, then the app),
#    hardened runtime (-o runtime) + --timestamp + the -systemextension entitlements
codesign -s "Developer ID Application" -f --timestamp -o runtime \
  --entitlements DNSProxyExtension.entitlements \
  "Intentful.app/Contents/Library/SystemExtensions/com.intentful.dnsproxy.systemextension"
codesign -s "Developer ID Application" -f --timestamp -o runtime \
  --entitlements FilterExtension.entitlements \
  "Intentful.app/Contents/Library/SystemExtensions/com.intentful.filter.systemextension"
codesign -s "Developer ID Application" -f --timestamp -o runtime \
  --entitlements App.entitlements "Intentful.app"

# 4. notarize + staple, ship in a signed DMG
xcrun notarytool submit Intentful.dmg --keychain-profile "AC" --wait
xcrun stapler staple Intentful.app
```

(Day-to-day dev stays on Apple Development signing — never use Developer ID for
iteration. When you move to Xcode 27, the manual re-sign in F goes away.)

**Sources:** [forum 67613 — NE entitlements self-serve](https://developer.apple.com/forums/thread/67613) · [Quinn 737894 — Developer-ID NE distribution workflow](https://developer.apple.com/forums/thread/737894) · [Apple — enable app capabilities](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/) · [LuLu entitlements](https://github.com/objective-see/LuLu).

Architecture + recipe context: [`../PHASE-E.md`](../PHASE-E.md) §6b.
