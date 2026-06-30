# intentful — Phase E: website friction **and** block (research + recommended architecture)

_Deep-dive companion to `ENFORCEMENT.md` (the dangerous-tier plan). Created
2026-06-27 from a six-stream research fan-out (macOS mechanism taxonomy · how
real blockers work · cross-browser extension reality · DoH/ECH/QUIC · instant +
never-stuck toggle · the SSO-redirect principle). Sources at the bottom; the
load-bearing uncertain claims are flagged **VERIFY**._

> **Why this doc exists.** The founder has used **Freedom** for years and it
> fails him in two specific ways. (1) **Unreliable toggle** — sometimes blocking
> stays *stuck on* after he closes the app; sometimes he turns it on and it
> *doesn't engage*. (2) **SSO breakage** — blocking `youtube.com` breaks "Sign in
> with Google" (the login flow redirects *through* YouTube to set a cookie),
> forcing him to disable the block and then forget to re-arm it. Both are
> **symptoms of mechanism + UX choices**, not one-off bugs. This doc finds the
> deeper method so intentful doesn't inherit them.

---

## TL;DR (the verdict)

1. **The documented Phase E plan — "MV3 extension + loopback `NWListener`
   bridge" — is the right *friction layer* but the wrong *robustness floor*, and
   the loopback bridge is the wrong transport.** An extension is inherently
   partial (per-browser, per-store, user-disableable, off in incognito, blind to
   browsers you didn't ship for and to Electron web-content apps). That *is*
   Freedom's "browser-specific & leaky" weakness — building it the same way
   reproduces the same complaint.
2. **The robustness floor should be a `NEFilterDataProvider` system content
   filter** (NetworkExtension), paired with a **`NEDNSProxyProvider`** name
   oracle. It's **browser-independent** (every browser *and* non-browser app at
   once), its disable is **atomic and residue-free** (the single biggest cause of
   "stuck on" disappears), and on **macOS** the content-filter entitlement is
   **self-serve** (no MDM/supervision — unlike iOS). **VERIFY** the exact
   entitlement path for a consumer Developer-ID app and the fail-open behaviour,
   both in the Tart VM.
3. **The two layers are complementary *by what they can see*, and the engine
   stays the single brain.** The system filter sees only **IP + TLS SNI host** —
   not the URL path or HTTP headers. The extension sees **everything** (path,
   navigation type, frame role, `Sec-Fetch-*`). So the precise "is this a real
   visit or just auth plumbing?" work happens in the extension; the system filter
   is the coarse, unbypassable net. `SessionEngine.decide(Target)` arbitrates
   both — actuators only render.
4. **Instant + never-stuck is an architecture, not a setting.** Never store
   `blocked = true` as a live flag enforced by a running process (Freedom's bug).
   Store the **session end-time as the source of truth**, put it **inside the
   enforcer** so it **self-expires** even if the UI dies, and use mechanisms whose
   teardown is **atomic** (NE `isEnabled=false`; DNR **session** rules that
   auto-purge on browser shutdown). Add a heartbeat/dead-man's switch +
   reconcile-on-launch. This is exactly how **SelfControl** never gets stuck.
5. **The SSO fix is a principle, not a YouTube patch: "gate the consumption
   surface; always pass the plumbing."** Block a *top-frame, user-initiated
   navigation to a content path*; always pass transient redirect hops, OAuth
   `authorize`/callback bounces, and subresource cookie-syncs. Policy is
   **per-(path × intent), not per-apex.** An always-pass **identity/auth
   allowlist sits above any block** and a hard block can't override it.

---

## 1. The mechanism landscape (and the encryption reality that breaks the naïve answers)

Every way a native macOS app can interpose on web traffic, and the one fact that
reshapes the whole design:

**The modern-encryption reality.** Plain DNS- and SNI-based blocking is dying.
- **DoH (DNS-over-HTTPS)** is default-on in Firefox and graduating to default in
  Chrome/Edge → the browser resolves names over HTTPS you can't see, so
  `/etc/hosts` and DNS interception are **bypassed by default in Firefox today**.
- **ECH (Encrypted ClientHello)** is default-on in Firefox/Chrome and ubiquitous
  behind Cloudflare → encrypts the SNI, so on-path SNI sniffing eventually fails.
- **QUIC / HTTP-3** is the default for Google/YouTube/Meta/Cloudflare — i.e.
  exactly the distraction sites — and rides UDP/443.

The robust answer is **active, not passive**: a system filter can **force traffic
into channels it can see** — *drop UDP/443* (browsers fall back to TCP+TLS where
SNI is readable pre-ECH) and *drop the well-known DoH endpoints* (browsers fall
back to system DNS your DNS-proxy sees). Setting **system encrypted DNS** also
makes Chrome show "Secure DNS disabled on managed browsers" and trips Firefox's
DoH canary — neutralising browser DoH. Against ECH specifically there is **no
on-path SNI recovery**; you fall back to **block-by-IP using the name→IP map you
built by forcing classic DNS.** intentful is a *consistency* tool, not adversarial
DLP — a determined power-user can still escape, and that's acceptable.

### Mechanism comparison (macOS)

Legend: ✓ yes · ✗ no · ~ partial/conditional. "Sees host (all browsers)" = can get
the destination hostname even for Chrome (which hands the filter only an IP).

| Mechanism | Sees host (all browsers) | Survives DoH | Survives ECH | Browser-independent | Covers non-browser apps | Entitlement / privilege | Instant clean disable | Crash/quit residue | Bypass difficulty |
|---|---|---|---|---|---|---|---|---|---|
| `/etc/hosts` sinkhole | ✗ (name-map only) | ✗ (Firefox bypasses) | n/a | ~ (DNS-honoring only) | ✓ | root (helper) | ✗ (rewrite + cache flush) | **High — stays blocked** | Trivial |
| Local proxy + PAC (`127.0.0.1`) | ✓ (CONNECT host, even DoH+ECH) | ✓ | ✓ | ✗ (proxy-honoring apps only) | ~ | admin (set proxy) | ✗ (revert; needs app alive) | **Worst — all web breaks** | Easy |
| PF (`pfctl` anchor) | ✗ (IP/port only) | port-block only | port-block only | ✓ (name-blind) | ✓ | root | ✗ (flush) | **High — stuck rules** | Moderate |
| `NEPacketTunnelProvider` ("fake VPN" — Freedom-style) | ~ (DIY packet parse) | ~ | ~ | ✓ | ~ (no per-app) | sysext + **installs VPN config** | ~ | **High — stuck VPN/route** | Easy (disable VPN) |
| **`NEDNSProxyProvider`** | ~ (classic-DNS names only) | ✗ | ✓ (name pre-TLS) | ✓ (DNS scope) | ✓ | dns-proxy sysext (**self-serve**) | ✓ **atomic** | Med (sysext lingers) | Moderate |
| **`NEFilterDataProvider`** (content filter) | ~ (IP-only for Chrome; +SNI pre-ECH; **+ paired DNS proxy = names**) | ✓ (below DNS) | ~ (loses SNI → use DNS/IP) | **✓ full** | ✓ | content-filter sysext (**self-serve, no supervision on macOS**) | ✓ **atomic, no net residue** | Med (sysext lingers; rare fail-closed — test) | Hard-ish (admin to disable) |
| `NETransparentProxyProvider` | ~ (you resolve/read SNI yourself) | ✓ | ~ | **✓ full** | ✓ | app-proxy sysext (self-serve) | ✓ atomic | Med | Hard-ish |
| MV3 browser extension (DNR) | ✓ **full URL + path + headers** (per browser) | ✓ | ✓ | ✗ **(only browsers you ship)** | ✗ | none (store listing) | ✓ **session rules, atomic** | **None (session rules auto-purge)** | Easy (incognito / other browser / disable) |
| `NEURLFilter` (macOS 26 URL Filter) | ✓ (WebKit/URLSession; **not Chrome**) | ✓ | ✓ | ✗ (opt-in for non-WebKit) | ~ | **Apple-approved + PIR server + OHTTP relay** | ✓ | Med | Hard |

**Rejected for intentful** (with reason):
- **`/etc/hosts`, PF, local proxy** — all leave *active residue* if the process dies (sites stay blocked, or *all* web breaks). This is the "stuck on" class of bug. Ugly HTTPS UX; DoH-bypassed; trivially escaped.
- **`NEPacketTunnelProvider` "VPN"** — Apple explicitly says *don't use packet tunnels for content filtering*; it installs a VPN config that gets *stuck routing* (the canonical Freedom failure), gives no per-app attribution, and forces you to reassemble TCP/TLS by hand.
- **`NEURLFilter`** (the shiny macOS-26 URL filter) — looks perfect (full-URL, all WebKit traffic, privacy-preserving) but **is not on-device**: it mandates a **developer-run PIR server** + an **Apple-approved Oblivious-HTTP relay**, and Chrome traffic isn't auto-covered. Violates "100% on-device." **Do not build on it.** (Don't confuse it with `NEFilterDataProvider`, which *is* the self-serve, on-device workhorse.)

---

## 2. The recommended architecture: two renderers, one brain

```
                       ┌──────────────────────────────────────┐
   browser navigation  │  SessionEngine.decide(Target.site)   │  ← the single brain
   ───────────────────▶│   → .open | .wait(s) | .block        │    (pure IntentfulCore)
   (path + nav-type)   └──────────────────────────────────────┘
            │                    ▲                  ▲
            │ Native Messaging   │ host/SNI         │
            ▼                    │                  │
   ┌─────────────────┐   ┌───────┴────────┐  ┌──────┴──────────────┐
   │ MV3 extension   │   │ NEDNSProxy     │  │ NEFilterDataProvider │
   │ (FRICTION layer)│   │ (name oracle)  │  │ (ROBUSTNESS floor)   │
   │ full URL/path/  │   │ name→IP map    │  │ IP+SNI only;         │
   │ Sec-Fetch/frame │   │ blocks DoH     │  │ all browsers + apps  │
   │ DNR session rules│  └────────────────┘  └─────────────────────┘
   └─────────────────┘
```

- **The engine stays the only decision-maker** (spine unchanged). Both the
  extension and the filter are **actuators that render** `decide()`'s result, just
  like the app-side hide/quit actuators. The auth-allowlist (§5) lives in the
  engine/catalog so both layers honour it identically.
- **Extension = the warm friction surface** where the user actually is 80% of the
  time (Chrome). It has full fidelity, so it does the *precise* consumption-vs-
  plumbing classification and renders the warm interstitial / "not this session"
  card in-browser.
- **System filter = the floor** that can't be casually bypassed and covers
  browsers you never shipped an extension for. It's coarse (host/SNI), so it does
  *hostname-level* policy only.

### Why the system filter needs the DNS proxy (the Chrome problem)
`NEFilterDataProvider` hands you per-flow **`remoteHostname` only for WebKit/Safari
(and Firefox); for Chrome/Brave/Edge/Arc you get only the IP address.** So to
block by *domain* across all browsers you must **map IP→name yourself** — that's
the `NEDNSProxyProvider`'s job (it sees every classic-DNS query, pre-encryption).
Pair them; force browsers off DoH so the DNS proxy stays fed.

---

## 3. Instant **and** never-stuck (pain #1, solved at the architecture level)

**Diagnosis of Freedom's two bugs (root cause, from the research):**
- **"Stuck on after I quit."** Freedom (default mode) sets the **system web proxy
  to `127.0.0.1:7769`** and runs a resident helper, with **session state
  authoritative on Freedom's servers**. If the helper crashes or the app is
  trashed, the **proxy pointer lingers with no listener → all proxied web traffic
  fails**, which *looks* like "still blocked / internet broken," fixable only by
  manually clearing the proxy or reinstalling. And a server-side "session active"
  re-applies on next sync. Enforcement state lived in a *mutable side-effect* and
  on a *server*, not in a local self-expiring truth.
- **"Turned it on, didn't engage."** The "start" is server-coordinated; if the
  sync didn't reach the local proxy, the blocklist stays empty until you hit "Sync
  Freedom." And browsers that ignore the system proxy (Firefox, anything on DoH)
  bypass it entirely. Enforcement lived *only in a running userland process* —
  "won't block unless the app is left open."

**SelfControl is the opposite, and the model to copy** (open-source; read its
daemon). Its anti-stuck idea: **"blocked" is not a toggle — it's a pure function
of `now` vs a stored `BlockEndDate`**, and a privileged daemon continuously
reconciles the live system to that function and **self-unloads when idle**. It
namespaces every mutation (a dedicated `pf` anchor `org.eyebeam`; a sentinel-fenced
`/etc/hosts` region) so teardown is *surgical*, idempotent, **verified against the
real system** (not a flag), and dual-path. It ships a gated panic killer.

**intentful's instant + never-stuck design:**
1. **Source of truth = the session end-time**, not a boolean. Live blocking state
   is a deterministic projection of it. (We already model this; keep it pure in
   `IntentfulCore`.)
2. **Put the end-time *inside each enforcer* so it self-expires** even if the UI
   process dies:
   - **System filter:** store the session deadline in the sysext; the provider
     stops dropping at `T` regardless of the app, and reconciles on next launch.
     The sysext is a *separate daemon*, so it keeps enforcing if the UI is
     force-quit (fixes "didn't engage") — but **self-expiry stops "stuck on."**
   - **Extension:** use **DNR `session` rules** (in-memory, **auto-purged on
     browser shutdown**) for the live block set — *never* `dynamic` rules (those
     persist across restart = the stuck-blocked failure). Worst case clears on
     next browser launch.
3. **Atomic, residue-free toggle** — the decisive advantage over hosts/proxy/PF/
   VPN:
   - System filter: `NEFilterManager.shared().isEnabled = false` /
     `removeFromPreferences()` → filtering stops immediately, **no file to
     restore, no proxy to revert, no route to unstick.**
   - Extension: one `updateSessionRules({addRules})` to engage / `{removeRuleIds}`
     to release — **effective on the very next navigation, no reload, no restart.**
4. **Heartbeat + dead-man's switch.** The extension pings the engine (via Native
   Messaging) every N s; if unreachable for > T it **auto-clears its own session
   rules** (loss-of-app ⇒ release). The sysext self-expires on its deadline.
5. **Reconcile-on-launch** from the end-time truth, so a stale block is never
   resurrected.
6. **The 🎟️ get-out-of-jail card and ⌃⌥⌘-Esc panic** force-clear all artifacts at
   both layers (SelfControl's "killer," but warm) — already a product invariant.

**First-run caveat (be honest in the UX):** the *very first* activation of a
system extension requires a one-time user approval in System Settings (admin) — so
the first enable is a deliberate setup step, not instant. **Every subsequent
session toggle is sub-second.** Two NE hazards to **test in the Tart VM** before
trusting: (a) **"Deletion Impossible"** — on macOS 26, trashing the app often does
*not* remove the sysext; ship an explicit in-app **deactivate** that calls
`OSSystemExtensionRequest.deactivationRequest`; (b) **fail-closed outage** — a
crashed/"untrusted" filter sysext has been reported to wedge *all* networking;
the intended model is fail-**open** — **measure it under the panic + watchdog.**

---

## 4. Cross-browser reality (why the extension is a layer, not the floor)

- **One MV3 codebase covers all Chromium browsers** (Chrome, Edge, Brave, Opera,
  Vivaldi, Arc, Dia) as the *same package* — but needs **separate store listings**
  (Chrome Web Store, Edge Add-ons) and packaging. **Firefox** = minor manifest
  deltas + AMO signing. **Safari** = a *converted* web extension that must be
  **bundled inside a notarized macOS app** (Developer-ID off-store is fine).
  **Orion** (WebKit) claims Chrome+Firefox-extension support (~70% of the API) —
  best-effort, test before trusting. → **~1 codebase, but 3 build/sign/submit
  pipelines.**
- **The unfixable gap:** an extension can't enforce "block all browsers" because
  it doesn't *know which browsers exist*. A user under friction will rationally
  open whatever browser you didn't cover — and blocking silently doesn't apply,
  with no signal to you or them. Plus **incognito (extensions off by default),
  guest profiles, disable-the-extension, and Electron apps** (Slack/Notion/Discord
  embed Chromium web content but run no extensions). **Extension-only blocking is
  a soft, cooperative friction layer — position it as friction, never as the
  guarantee.** The guarantee is the system filter.
- **Transport: use Native Messaging, not the loopback `NWListener`.** Reasons: (a)
  it's the **only clean Safari path** (localhost from a Safari extension is
  sandbox-hostile); (b) its `allowed_origins` allowlist means **arbitrary web
  pages and other apps can't reach it** (a raw `127.0.0.1` listener can — needs
  token + Origin hardening, DNS-rebinding defence); (c) **Chrome 142's Local
  Network Access** permission now gates public→loopback traffic (extension
  exemption is **VERIFY**-grade). The native-messaging host is a thin stub that
  forwards `decide(host)` to the running engine over XPC — *the engine still
  decides.* This **supersedes the `NWListener` bridge in the original Phase E
  plan.** (Keep a localhost bridge only as a prototype shortcut.)
- **Enterprise force-install** (`ExtensionInstallForcelist`) *can* pin an
  un-removable extension — but on a consumer Mac it requires a configuration
  profile that is **indistinguishable from malware** ("Managed by your
  organization" banner, flagged by security tooling) and is per-browser. **Don't
  ship it.** The Apple-blessed "user can't casually turn it off" is the system
  filter.

---

## 5. The SSO principle (pain #2): **gate consumption, pass plumbing**

**Why YouTube breaks Google login.** `youtube.com` is a *different registrable
domain* from `google.com`, so a `.google.com` cookie can't carry the session
there. Google's identity service (Gaia, `accounts.google.com`) therefore **bounces
the login top-level through `accounts.youtube.com`** (endpoints in the
`SetSID`/`RotateCookies`/`CheckCookie?checkedDomains=youtube` family) to set the
`SID`-family cookies in YouTube's own jar. Block `youtube.com` and that hop fails →
the whole sign-in stalls. **This is permanent, not transitional:** it's the same
"bounce" technique that *survives* third-party-cookie deprecation, so identity
providers will rely on it *more* over time.

**It generalises.** Microsoft (`login.microsoftonline.com` ⇄ `login.live.com`,
LinkedIn), Apple (`appleid.apple.com`/`idmsa.apple.com`), Meta
(`facebook.com/.../dialog/oauth`), Okta/Auth0 tenant domains, Discord — all bounce
a top-level auth flow through a domain a user might otherwise block. Common shape:
OAuth/OIDC `authorize → redirect → callback` across registrable domains, plus
cookie-sync iframes/pixels.

**The core question — transient auth hop vs intentional consumption — and where
each signal is visible:**

| signal | tells you | power | visible to **extension** | visible to **system filter** |
|---|---|---|---|---|
| top-frame vs subresource (`main_frame` vs `sub_frame`/`image`/`xhr`/`ping`) | cookie-syncs are invisible subresources; consumption is a top doc | very high | ✓ | ✗ |
| navigation transition type (`typed`/`link`/`form_submit` vs `auto_subframe`) | a person chose it vs machinery | high | ✓ | ✗ |
| redirect qualifier (`server_redirect`/`client_redirect`; HTTP 3xx `Location`) | arrived via redirect, not a click | high | ✓ | ✗ (encrypted) |
| `Sec-Fetch-User: ?1` + `Sec-Fetch-Site: none` | real user activation on a top-level visit | very high | ~ (observational only in MV3) | ✗ |
| **URL path** (`/watch`,`/feed` = consume; `accounts.*`,`/signin`,`/o/oauth2` = plumb) | the single best content-vs-auth tell | very high | ✓ | **✗ (TLS hides path)** |
| **subdomain / SNI** (`accounts.*`/`login.*`/`auth.*` vs `www.*`/`m.*`) | auth lives on its own hostname | high — **the only high-power signal the filter keeps** | ✓ | ✓ (SNI; IP-only for Chrome) |
| OAuth-shaped URL (`response_type`,`client_id`,`redirect_uri`,`?code=&state=`) | an auth handshake | high | ✓ | ✗ |
| dwell / immediate bounce-out (< N ms) | a millisecond visit = a bounce | med-high | ✓ | ~ (noisy) |

**The decisive asymmetry:** every high-power discriminator **evaporates at the
system layer** — it sees only host/SNI. So the precise work *must* live in the
extension; the filter does hostname policy only. This is the same reason the
extension and filter are complementary, not redundant.

**Validated by prior art.** Browser privacy engines solve the identical "transient
bounce vs real visit" problem: **Firefox Bounce-Tracking Protection** purges
redirector cookies but **exempts sites the user interacted with**, explicitly to
"avoid interfering with SSO / identity federation"; **WebKit ITP** keeps federated
login working via user-activation + the Storage Access API. They classify on
**intent (activation + dwell), not apex.** Enterprise filters (Zscaler, Umbrella)
ship **always-allow IdP-domain lists**; DNS filters (Pi-hole, NextDNS) maintain
community auth-allowlists. intentful should do the same, warmly and by default.

### The principle (record in DECISIONS as ADR-0004)
> **Gate the consumption surface; always pass the plumbing.** A block targets *the
> destination a human chose to dwell on* — a **top-frame, user-initiated,
> committed navigation to a content path** — and **never** the transient machinery
> that authenticates or identifies the user (redirect hops, OAuth
> `authorize`/callback bounces, subresource cookie-syncs). **Policy is per-(path ×
> intent), not per-apex.** An always-pass **identity/auth allowlist sits above any
> block and a hard block cannot override it**; an allowlisted `authorize`/login
> endpoint may open a short **auth-grace** window so the cross-domain cookie bounce
> completes.

### Concrete dual-layer policy
- **Extension (full fidelity):** precedence ladder — (1) **always-allow** the auth
  allowlist by host+path (highest DNR priority; no block may outrank it); (2) pass
  all non-`main_frame` subresources and any `server_redirect`/`client_redirect`
  top-frame hop; (3) evaluate the block *only* on a `frameId==0` +
  user-initiated (`typed`/`link`/`form_submit`) commit to a **consumption path**
  (`^https://(www|m|music)\.youtube\.com/(watch|feed|shorts|results)`), which by
  construction does **not** match `accounts.youtube.com` or `/signin`/`/o/oauth2`;
  (4) optional 30–60 s auth-grace after an allowlisted authorize endpoint commits.
- **System filter (host/SNI only):** block the **consumption hostnames**
  (`www.youtube.com`, `m.youtube.com`, `music.youtube.com`, `i.ytimg.com`) —
  **never blanket `*.youtube.com`**; **hard, non-overridable allow** for the auth
  SNIs (`accounts.youtube.com`, `accounts.google.com`,
  `oauthaccountmanager.googleapis.com`, + the cross-provider set). This single
  carve-out fixes the founder's case at the layer that can't see paths.

### Starter always-allow identity/auth allowlist (seed `IntentfulCore`)
*(host carve-outs apply at both layers; path rules apply at the extension layer)*
- **Google/YouTube:** `accounts.google.com`, `accounts.youtube.com`,
  `accounts.google.<cctld>`, `oauthaccountmanager.googleapis.com`,
  `www.googleapis.com`, `ssl.gstatic.com`; paths `/o/oauth2/*`, `/signin/*`,
  `/gsi/*`, `/ServiceLogin`, `/AddSession`, `/CheckCookie`, `/RotateCookies`,
  `/accounts/SetSID`, `/ListAccounts`.
- **Microsoft:** `login.microsoftonline.com`, `login.live.com`,
  `login.windows.net`, `login.microsoft.com`, `*.msauth.net`, `*.msftauth.net`,
  `aadcdn.msauth.net`, `aadcdn.msftauth.net`.
- **Apple:** `appleid.apple.com`, `idmsa.apple.com`, `gsa.apple.com`,
  `gsas.apple.com`, `appleid.cdn-apple.com`.
- **Meta:** `www.facebook.com/v*/dialog/oauth`, `facebook.com/x/oauth`,
  `connect.facebook.net`, `graph.facebook.com`.
- **Okta / Auth0:** `*.okta.com`, `*.oktacdn.com`; `*.auth0.com` + custom tenant
  domains; paths `/authorize`, `/u/login`, `/login/callback`.
- **Generic catch-all (so it's not a forever-maintained list):**
  - host regex `^(accounts|login|auth|authn|signin|sso|oauth2?|idp|id|secure)\.`
  - path regex (extension) `/(oauth2?|authorize|signin|sso|saml2?|login/callback|openid)(/|\?|$)` or `/\.well-known/openid-configuration`
  - query regex (extension): `response_type=` **and** `client_id=` **and** `redirect_uri=`, or a callback bearing `?code=…&state=`.

> **The YouTube edge case, resolved:** a hard block of YouTube blocks
> `www/m/music.youtube.com` consumption; **always passes** `accounts.youtube.com`
> + `accounts.google.com` + `oauthaccountmanager.googleapis.com` at *both* layers;
> and at the extension passes `server_redirect` top-frame hops and `/signin`,
> `/o/oauth2` paths. "Sign in with Google" completes its `SetSID` bounce through
> YouTube untouched — the user never disables the block, so never forgets to
> re-arm it.

---

## 6. Revised Phase E build sequence

The old plan split Phase E (extension) from Phase F (`NEFilter`). The research says
they're **two renderers of one decision** and should be planned together — the
extension is the quick friction win, the system filter is the actual robustness
story (and on macOS its entitlement is self-serve, not the special grant the old
Phase F assumed — **VERIFY**).

- **E0 — dev guard for sites.** Extend the existing `DevGuard` armed-set +
  shadow-log (ADR-0003) to site targets before any real interception. Seed an
  armed site set; shadow-log everything else.
- **E1 — MV3 extension (host-safe, ships first; the 80% friction win).**
  Chromium first (one package), then Firefox (AMO), then Safari (web extension in
  the app bundle). **DNR session rules** for instant/never-stuck + redirect to a
  warm `blocked.html` (or `block` on Safari while the 26.0 redirect regression
  stands). **Native Messaging** to the engine (thin host stub → XPC). Implement the
  full **gate-consumption-pass-plumbing** auth logic here (path/nav/`Sec-Fetch`
  fidelity). Fail-**open** with a short timeout on bridge loss; heartbeat
  auto-clears session rules if the engine vanishes.
- **E2 — `NEFilterDataProvider` + `NEDNSProxyProvider` (VM-built; the floor).**
  Browser-independent coverage; host/SNI auth-allowlist; force-off-DoH +
  drop-UDP/443 tactics; **end-time-in-sysext self-expiry**; explicit
  **deactivation** path; **fail-open + watchdog** validated in the Tart VM.
  Build/test only in the Phase-C VM. **VERIFY** the consumer Developer-ID
  entitlement story before committing.
- The engine and the auth-allowlist stay shared; both layers only render.

---

## 6b. Phase E2 feasibility spike — **GO** (2026-06-27)

A focused spike (host probe + compile-check + entitlement/signing research with
LuLu/Little Snitch as existence proofs) **resolves the load-bearing question: a
consumer Developer-ID, notarized, unsandboxed, NON-MDM macOS app CAN ship the
content-filter + DNS-proxy system extensions.** Confidence ~90%; the residual 10%
is operational risk to measure in the VM (below), not a gate. Scaffold +
compile-verified skeleton + drop-in entitlements: **`systemext-spike/`**.

**Why GO (primary sources):**
- **Self-serve, no Apple approval.** Apple's canonical DTS post (forum 67613):
  *"Any developer can now use the Network Extension provider capability like they
  would any other capability"* — naming content filters explicitly. The old
  email/request gate is retired. (Only `app-push-provider`, Hotspot Helper, and the
  macOS-26 URL-filter **OHTTP-relay** still need approval.)
- **No macOS supervision/MDM gate** — TN3134's managed restrictions are the
  iOS/tvOS rows, not the macOS system-extension rows.
- **Existence proof: LuLu** (Objective-See, open source) ships this exact stack;
  its `App.entitlements` = `content-filter-provider-systemextension` +
  `com.apple.developer.system-extension.install` + app group, **no app-sandbox**.
  Little Snitch + AdGuard corroborate commercially.

**Verified empirically on the host** (macOS 26.5.1 / Xcode 26.2 / Swift 6.2.3):
the full `NEFilterDataProvider` + `NEDNSProxyProvider` + container-app
install/enable/disable/deactivate skeleton **type-checks clean (0 warnings)**
against the MacOSX26.2 SDK; `remoteHostname` (SNI) / `remoteFlowEndpoint` (IP) /
`sourceAppAuditToken` (per-app) and the atomic `NEFilterManager.isEnabled` +
`saveToPreferences` toggle all exist as designed; `systemextensionsctl developer`
**refuses under SIP** → confirms dev iteration belongs in the VM.

**Two gaps to close (both expected, neither a blocker):**
1. **Developer ID Application cert** — host has only an `Apple Development` cert
   (team `NZAQZ23W6H`); distribution needs the **paid $99/yr program** + a Developer
   ID cert (a free Personal Team can't generate NE/SysExt provisioning profiles).
2. **An Xcode project** — SwiftPM + `bundle-app.sh` (ad-hoc sign) can't produce a
   signed/provisioned `.systemextension`. E2 needs an Xcode project: app target + 2
   sysext targets, manual signing, hardened runtime, an **embedded Developer-ID
   provisioning profile in the app AND each sysext** (the NE entitlement is
   *restricted*).

**Build / sign / run recipe:**
1. **Portal** — App ID for the app → enable **System Extension** + **Network
   Extensions** capabilities (check content-filter + dns-proxy). Child App IDs for
   each `.systemextension` (`eu.intentful.filter`, `eu.intentful.dnsproxy`).
   Generate **Developer-ID provisioning profiles** for all three.
2. **Targets** — container app + 2 **system-extension** targets (NOT app
   extensions). Entitlements per `systemext-spike/*.entitlements`. **No App Sandbox.**
3. **Sign** — Developer ID Application cert, manual signing, **hardened runtime on**,
   embed each profile; nest the `.systemextension`s in
   `Contents/Library/SystemExtensions/`.
4. **Notarize** the app (notarytool) + staple; ship a signed/notarized DMG; run from
   `/Applications`.
5. **Runtime** — `activationRequest` → user approves the sysext in **System Settings
   → General → Login Items & Extensions** → `NEFilterManager.saveToPreferences
   (isEnabled:true)` → user **Allows** filtering. (Two unavoidable prompts; cannot be
   auto-approved without MDM — design warm onboarding around them.)
6. **VM dev loop** — disposable macOS-26 VM, `csrutil disable` (Recovery) →
   `systemextensionsctl developer on` → run from the build folder, iterate **without
   per-build notarization**, snapshot between runs, keep the ⌃⌥⌘-Esc panic + watchdog.

**macOS-26 hazards to TEST IN THE VM (the residual 10%):**
- **"Deletion Impossible"** — trashing the app / `deactivationRequest` silently
  fails to remove the sysext on macOS 15.3 + 26 → ship an in-app uninstaller +
  System-Settings guidance; keep Team+Bundle IDs stable across versions.
- **Filter-attach regression** — LuLu 4.2.1's filter reportedly never attaches on
  macOS 26.2 (flow refcount 0). **Confirm our provider actually receives flows** on
  the target build before trusting E2.
- **Fail-open vs fail-closed** on sysext crash; **dev-mode + SIP** exact interaction
  — measure under the panic + watchdog.

---

## 6c. Safari implementation reality — E1-Safari (VERIFIED 2026-06-30)

The Chrome design (DNR session-rule `redirect`, driven live over Native Messaging) **does not
port to Safari**. Two Safari restrictions, both discovered empirically during bring-up, forced a
different *render* of the same engine decision. The brain + lane contract are unchanged.

**Restriction 1 — Safari ignores DNR `redirect`.** The `updateSessionRules` call succeeds and the
rule is present, but Safari never actually redirects the navigation (the regression §7.5 flagged).
Confirmed by proving the whole upstream pipeline worked (worker alive, app-group lane read
correctly with the host in `block`) while the page still loaded. *No error is raised* — a silent
no-op, which is what made it expensive to diagnose. (Whether Safari honors DNR `block` wasn't
separately tested — the content-script path below sidesteps DNR entirely.)

**Restriction 2 — a Safari content script can't navigate the page to an extension URL.**
`location.replace(chrome.runtime.getURL("blocked.html"))` from a content script is ignored (the
page keeps loading). The privileged `chrome.tabs.update(tabId, {url})` from the **background** *is*
allowed to navigate a tab to a `web_accessible_resource` extension page.

**The Safari render (shipped):**
- **Transport:** no `connectNative` push port; the background **polls** the native handler
  (`browser.runtime.sendNativeMessage` → `SafariWebExtensionHandler`), which reads the app-group
  `lane.json` (`LaneFile.writeShared` mirror) with the same TTL fail-open as the bridge. Detect
  Safari by user-agent, **not** by `connectNative` (Safari may define it → wrong branch).
- **Decision in a content script, from a cache:** Safari's MV3 service worker is idle-prone, so a
  live worker round-trip at navigation time was racy (dropped messages) and laggy (~2s). Fix: the
  background writes the lane to `chrome.storage.local` (on every update + a 30s alarm); the content
  script reads **that** at `document_start` (reliable, worker-independent) and decides. Stale cache
  (`ts` older than 90s) → fail open (never-stuck). A retrying `getLane` refreshes the cache and is
  the cold-cache fallback.
- **Navigation by the background:** content script → `{type:"navigateBlock"}` → background
  `chrome.tabs.update(sender.tab.id, blocked.html?host&intent&mode)`; `window.stop()` first.
- **Chrome is untouched:** still DNR session rules over the persistent `connectNative` port. The
  content script is a no-op fallback there (DNR redirects before it runs).

**Project/signing reality (Phase 0):** SwiftPM can't sign a Safari appex, so there's now an Xcode
project (`Intentful/Intentful.xcodeproj`) wrapping the SwiftPM package as a local dependency
(`swift test`/snapshots unchanged). App target = our SwiftUI app (`IntentfulUI` product + the
existing `@main`), **unsandboxed**; appex sandboxed; shared app group `A3WF756PG4.eu.intentful`
(bundle-id scheme moved `com.intentful.*` → `eu.intentful.*`). Run the **signed** build (Xcode ⌘R
or the built `.app`) for Safari — `bundle-app.sh`'s ad-hoc build has no app-group entitlement, so
it can't feed the appex. ⚠️ Both builds share bundle id `eu.intentful.app`; running both at once
makes LaunchServices/Safari resolve the extension to the wrong (appex-less) app — run exactly one.
Setup runbook: `Intentful/SETUP.md`.

_Still open for Safari: engine-owned "open anyway" (DNR `allow` doesn't apply in Safari, so the
gray one-breath needs the content script to honor a per-session exception); and distribution off
the dev "Allow Unsigned Extensions" toggle (notarized → should be automatic)._

## 7. Open questions / VERIFY-before-build

1. **`NEFilterDataProvider` consumer entitlement — RESOLVED (GO, §6b).** Self-serve,
   no MDM, Developer-ID viable; LuLu is the existence proof; the API compiles on the
   shipping SDK. Residual is VM-operational only: the exact macOS-26 dev-mode + SIP
   interaction and that the filter actually receives flows.
2. **Fail-open vs fail-closed** on sysext crash / mark-untrusted — must be measured
   in the VM, not assumed.
3. **"Deletion Impossible"** — implement + test the explicit deactivate path on
   macOS 26.
4. **Chrome 142 Local Network Access** extension exemption — moot if we use Native
   Messaging (recommended), which sidesteps it.
5. **Safari 26.0 DNR `redirect` regression** — verify against the current point
   release; fall back to `block` if unfixed.
6. **PSL / host matching** — `TargetMatcher.normalizedHost` is a "pragmatic
   approximation"; the auth-allowlist + consumption-host lists (and `youtu.be` /
   `googlevideo.com` / `ytimg.com` aliases) want real Public-Suffix-List-aware
   matching to avoid gaps and over-matches.
7. **Live Gaia trace** — capture a current Google login to confirm modern endpoint
   path names before freezing the allowlist path rules.

---

## Sources (most load-bearing)

- WWDC25 S234 "Filter and tunnel network traffic with NetworkExtension" — URL
  Filter PIR/OHTTP, packet-tunnel "not for filtering" — https://developer.apple.com/videos/play/wwdc2025/234/
- WWDC19 S714 "Network Extensions for the Modern Mac" — sysext model, teardown — https://asciiwwdc.com/2019/sessions/714
- Apple Dev Forums 703655 / 662026 — Chrome gives IP-only; hostname only for
  WebKit/Safari/Firefox — https://developer.apple.com/forums/thread/703655
- Apple Support "Filter content for Apple devices" — macOS no-supervision — https://support.apple.com/guide/deployment/filter-content-dep1129ff8d2/web
- obdev "Deletion Impossible 2" — sysext removal fails on macOS 26 — https://obdev.at/blog/deletion-impossible-2/
- Chrome `declarativeNetRequest` — session/dynamic/static rules, atomic, limits — https://developer.chrome.com/docs/extensions/reference/api/declarativeNetRequest
- Chrome Native Messaging — `allowed_origins`, spawn-on-demand — https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging
- Apple "Messaging a web extension's native app" (Safari) — https://developer.apple.com/documentation/SafariServices/messaging-a-web-extension-s-native-app
- Chrome Local Network Access (142 gate) — https://developer.chrome.com/blog/local-network-access
- SelfControl source (pf anchor `org.eyebeam`, hosts sentinel, daemon self-expiry,
  killer) — https://github.com/SelfControlApp/selfcontrol
- Freedom local-VPN/proxy + stuck-config recovery — https://support.freedom.to/en/articles/8283287-the-freedom-profile-vpn-explained · https://support.freedom.to/en/articles/4529907-freedom-troubleshooting-for-mac
- Firefox Bounce-Tracking Protection / SSO exemption — https://developer.mozilla.org/en-US/docs/Web/Privacy/Guides/Bounce_tracking_mitigations
- WebKit ITP "CNAME Cloaking and Bounce Tracking Defense" — https://webkit.org/blog/11338/cname-cloaking-and-bounce-tracking-defense/
- Google login trace + cookies — https://github.com/AndlyticsProject/andlytics/wiki/Developer-Console-v2---Login-Process · https://policies.google.com/technologies/cookies
- Sec-Fetch-Metadata — https://www.w3.org/TR/fetch-metadata/ ; webNavigation transitions — https://developer.chrome.com/docs/extensions/reference/api/webNavigation
- ECH 2026 status — https://packet.guru/blog/ECH-Encrypted-Client-Hello-2026 ; blocking UDP/443 forces TCP — https://groups.google.com/a/chromium.org/g/proto-quic/c/ksokVdwXfQ0
- Zscaler/Umbrella IdP allowlists — https://help.zscaler.com/zscaler-client-connector/domains-add-ssl-bypass-list · https://www.cisco.com/c/en/us/support/docs/security/umbrella/224706-add-required-domains-to-allow-list-for.html
