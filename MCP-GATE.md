# MCP-GATE.md — gating AI sessions: block-the-bad vs park-the-good

> **Status: BUILD PLAN for a parked idea (2026-06-30).** Graduates `MCP_EXPLORATION.md` from
> brainstorm to a phased, buildable spec. Nothing is committed until the founder signs off the §6
> decisions; each phase earns an ADR in `DECISIONS.md` when it ships. Every user-facing word obeys
> the `CLAUDE.md` voice lock and the `science/brain_fry.md` science lock. This plan was produced by a
> 6-dimension research fan-out + an adversarial critique; the critique's blocker + majors are folded
> in (see the change-log at the very bottom). Dimension cross-refs tagged **(A)**–**(F)**.

---

## 1. Summary

Extend intentful's intent-gate from apps/sites to **AI sessions**. A local, hand-rolled MCP server
lets intentful *see* drift inside Claude — to macOS, five Claude threads on one project look like one
app, so app/window gating is blind to it (`MCP_EXPLORATION` L13–16). When the work pivots off-intent
while a focus session is active, intentful renders a **spawn fork** in its native ambient island:
`now →` (zero penalty, parallelism untouched) or `later` (capture the idea + the half-typed prompt
into a **kept-ideas** store that reliably comes back at a seam). The judge that decides aligned/drift
runs **on-device in the app**, never in the LLM-adjacent process — so the privacy claim is provable
by construction, not asserted.

**Thesis:** apps/sites gating is *subtractive* (block the bad — 99/100 it's just distraction);
AI-session gating is *additive* (the off-intent thing is usually a *good idea* you must **catch, not
block**). Same intent-gate spine, opposite payload: **block the bad vs. PARK the good**
(`MCP_EXPLORATION` L18–27).

**The science correction that shapes everything (critique-driven).** The harm the science names is
**reactive, idle-triggered spawning**, *not* topical divergence — "tax the reactive spawn, never the
intentional one" (`brain_fry` design-impl 1; the off-intent idea is often divergent-thinking gold,
§5). Our judge can only measure *topic*, which is a **proxy**, not the real axis. Therefore v1 makes
the fork a **non-blocking, dismissible ambient island where ignoring == `now`** — it never blocks
Claude's tool call, never taxes an intentional pivot. A bounded "one-breath" hold is deferred until we
have a *reactive* signal (a wait-gap / rapid-succession heuristic) to gate it on. We never let a
topical misread cost the user a real breath.

---

## 2. Architecture at a glance

### 2.1 Components & data flow

```
Claude client  (Claude Code · beachhead   /   Claude Desktop · deferred)
   │  stdio: newline-delimited JSON-RPC 2.0
   │  (hand-rolled per ADR-0001 — NOT the bridge's 4-byte length framing; MCP stdio is line-delimited) (A)
   ▼
intentful-mcp   ── a DUMB, network-free, intent-free RELAY (~200 auditable lines).
(one process per   Depends on IntentfulCore ONLY: no NaturalLanguage, no FoundationModels, no network.
 Claude session)   Read loop NEVER blocks; tool calls dispatch to a worker queue (mirrors intentful-bridge). (A,B)
   │  file IPC: atomic JSON, ONE flat directory, namespaced filenames, heartbeat/TTL (the LaneFile / bridge idiom)
   ▼
~/Library/Application Support/intentful/
   │   state.json                  app-owned brain (single writer); the relay NEVER touches it
   │   mcp-audit.log               append-only NDJSON; sits HERE, beside state.json — outside mcp/
   │   mcp/                         ← the relay's only directory; FLAT (no subdirs — see blocker fix below)
   │     status.json               app → relay   cheap projection {active, startedAt, heartbeat, tier} (B,C,F)
   │     sess_<clientId>.json      relay → app   initialize presence + heartbeat (the new-thread *sensor*) (A,E)
   │     req_<callId>.json         relay → app   check_alignment carries task_summary (A,B)
   │     reply_<callId>.json       app → relay   terse verdict, no intent in Tier 0 (A,B,F)
   │     park_<uuid>.json          relay → app   park_vector inbox; DURABLE (reconciled on launch) (A,D)
   ▲
   │  DispatchSource dir-watch (O_EVTONLY) on mcp/  +  reconcile-on-launch scan
Intentful.app  ── THE SINGLE BRAIN: owns the intent, the AlignmentJudge (NLEmbedding + FoundationModels),
(non-sandboxed,     the spawn-fork island, the kept-ideas store + resurface seams, the audit inspector.
 ADR-0015)
```

**Blocker fix — one flat `mcp/` directory, never subdirectories.** The bridge's directory watcher
(`intentful-bridge/main.swift:86–97`, `O_EVTONLY` `DispatchSource` on the *directory*) only fires for
changes to entries **directly in** the watched dir — that's *why* it works for `lane.json`. A file
created inside `mcp/requests/x.json` mutates the **subdir's** vnode, not `mcp/`'s, so the app's watcher
would never wake and the entire flow would be silently dead. So all IPC files live flat in `mcp/` with
a type prefix (`req_`, `reply_`, `sess_`, `park_`, `status.json`). The app filters by prefix in the
event handler. A Phase-4 test asserts a file dropped in `mcp/` actually wakes the watcher. **(A,B)**

The pure spine is **untouched**: `SessionEngine.decide(_:) -> AccessDecision` stays list-membership
over `Target`s (`.open` / `.wait(frictionDelay≈8s)` / `.block`; `kryptonite` = the block-list wall).
Alignment is a *parallel semantic judge* (text-vs-text), **never** routed through `decide()` — it only
decides which way the fork *leans*. **(B,C)**

### 2.2 The decisive reconciliation — the judge runs in the app

Several dimensions touched this; resolve it **judge-in-app**:

- **Provable Tier-0 privacy (the whole pitch).** If `intentful-mcp` links only `IntentfulCore`, never
  reads `state.json`, and links no `NaturalLanguage` / `FoundationModels` / network, the privacy proof
  is a `grep` + a dependency graph — not a behavioral argument. **(B,F)**
- **Don't tax the intentional fork.** Warming `NLEmbedding` / `SystemLanguageModel` on every per-session
  spawn would add hundreds of ms to a fork the science says stays `<1s`. The app keeps one warm model
  app-wide; the relay stays cold-start-cheap and dumb. **(B,C)**
- **Consequence for IPC:** the server reads `mcp/status.json` (an app-written *projection*) for
  `intent_status`, **not** `state.json`. In Tier 0 that projection carries **no intent text** — so a
  compromised relay has nothing to leak (privacy by omission-at-source).

### 2.3 New `Package.swift` targets

```swift
// targets:
.executableTarget(name: "intentful-mcp", dependencies: ["IntentfulCore"]),  // dumb relay; Core-ONLY by design (A,B,F)
// products (makes `swift build --product intentful-mcp` + distribution first-class):
.executable(name: "intentful-mcp", targets: ["intentful-mcp"]),
```

> The pure path/decode logic gets ordinary cases in `IntentfulCoreTests`. The *sandbox* checks
> (`codesign`, `lsof`) are **bundle post-sign integration checks**, not `swift test` units — see §5.2.

### 2.4 New Core types (all `Codable` + tolerant-decode + additive — no version bump)

| File | Types | Notes |
|---|---|---|
| `Sources/IntentfulCore/MCPBridgeFiles.swift` | `MCPStatus`, `MCPSession`, `MCPRequest`, `MCPReply`, `ParkInbox` + `enum MCPFiles` (flat URL helpers, atomic drop/read, TTL reap) | sibling of `LaneFile`; the **wire-contract types**, shared by relay + app **(A,B)** |
| `Sources/IntentfulCore/Alignment.swift` | `enum AlignmentVerdict {aligned, divergent, unsure}`, `struct AlignmentResult {verdict, confidence, source, similarity}`, `func cosineSimilarity(_:_:)` | `divergent` not "drift" — non-judgmental, honors the science's "divergent-thinking gold" (§5); pure math reused by the eval harness |
| `Sources/IntentfulCore/ParkingLot.swift` | `KeptIdea`, `enum KeptStatus`, `enum KeptSource` | the kept-ideas model **(D)** — *KeptIdea*, never "ParkedIdea" in user-adjacent names |
| `Sources/IntentfulCore/MCPAudit.swift` | `enum MCPPrivacy {onDeviceOnly, claudeReadsIntent}`, `MCPExchange`, `enum MCPTool` | privacy stance + audit row **(F)** |
| `Sources/IntentfulCore/SessionEngine.swift` *(edit)* | `PersistedState.keptIdeas: [KeptIdea]`, `.mcpAudit: [MCPExchange]`; `Settings.mcpPrivacy`; pure `keep / ingest / openKept / keptSince / keptToday / keptFrom / resolveKept / graduateKept / pruneResolved / logMCPExchange` | `currentVersion` stays `1`; additive fields default on decode (`decodeIfPresent` convention) |
| `Sources/IntentfulIntelligence/AlignmentJudge.swift` | `actor AlignmentJudge` | NLEmbedding pre-gate → FoundationModels escalation; mirrors `HybridIntentParser` discipline **(B,C)** |
| `Sources/IntentfulIntelligence/MCPResponder.swift` | `struct MCPResponder` | builds the **tier-gated** reply payload **in-app** — the trust boundary **(F)** |
| `Sources/IntentfulUI/MCPEventBridge.swift` | `@MainActor final class MCPEventBridge` | the flat-dir watcher + launch reconcile; folds the spawn watcher + request resolver into one |
| `Sources/IntentfulUI/Island.swift` *(edit)* | `IslandView.Mode.fork` + `IslandFork` payload | one new case beside `.blocking` **(B,E)** |
| `Sources/IntentfulUI/KeptReview.swift` | the resurface / triage destination | paper register (ADR-0013) **(D)** |

---

## 3. Phased build plan

Sequenced per `MCP_EXPLORATION` L100–106: **prove the fork on a reliable surface first → MCP extends
it into Claude; ship spawn-fork + the thinnest reliable kept-ideas store as ONE unit.** Easiest/safest
→ hardest. Beachhead is **Claude Code** (deterministic per-process `initialize`, project `CLAUDE.md`,
and Daan's own primary surface). **(E)**

### Phase 0 — Pure foundations (Core types + persistence) · *no behavior, no risk*

- **Goal:** land every new persisted type.
- **Steps:** add `MCPBridgeFiles.swift`, `Alignment.swift`, `ParkingLot.swift`, `MCPAudit.swift`;
  extend `PersistedState` with additive `keptIdeas` / `mcpAudit`, `Settings.mcpPrivacy`
  (default `.onDeviceOnly`); add the pure engine methods and carry both arrays through `snapshot()`.
- **Files:** `Sources/IntentfulCore/{MCPBridgeFiles,Alignment,ParkingLot,MCPAudit,SessionEngine,Models}.swift`,
  `Tests/IntentfulCoreTests/CoreTests.swift`.
- **Done = verifiable when:** `swift test` green; a `state.json` with **no** `keptIdeas`/`mcpAudit`
  decodes to `[]` (tolerant-decode test); `keep()` stamps `capturedAt` from the injected clock +
  captures the live intent; `ingest()` is idempotent by id; `pruneResolved` never removes a `.kept`
  idea. **(D)**

### Phase 1 — The fork island (no MCP yet; synthetic + real-app triggers)

- **Goal:** prove the fork surface isn't reflex-dismissed and the copy lands — on a surface where
  detection is already solid — *before* any MCP risk. **(E)**
- **Steps:** add `IslandView.Mode.fork` + a `forkExt` view beside `blockExt`; `IslandFork` payload
  (`intent` [on-device only], `taskSummary`, `keptCount`, `onNow`, `onLater`); a `pendingForks` queue
  on `SessionViewModel` (head-of-line render — five concurrent sessions can each drift; ADR-0007 shows
  one at a time); `IslandHost.mode` returns `.fork` when the queue is non-empty (a `.blocking` wall
  wins ties); **ignoring auto-dismisses == `now`** (reuse `AppActivationWatcher.blockTimer`);
  `later`/`now` are **clicks on the non-activating island panel** (a non-activating `NSPanel` takes
  mouse clicks without stealing key focus — verify before reaching for a global hotkey); gate
  grow/shrink behind `accessibilityReduceMotion` like `BreathOpenButton`. Drive it from a **debug
  command** and from a real "switched to another work app mid-session" trigger (detection that exists
  today).
- **Files:** `Sources/IntentfulUI/{Island,SessionViewModel,SpawnFork}.swift`,
  `Sources/intentful-cli/main.swift` (debug raise).
- **Done = verifiable when:** `swift run intentful-snapshot` shows the `.fork` island; the debug
  command raises it; `now`/ignore collapses with zero friction; `later` ticks a visible `{n} kept`
  count and collapses; reduce-motion renders statically.

### Phase 2 — The kept-ideas store + three resurface seams · *co-ships with Phase 1*

- **Goal:** the humane half. **Hard co-requisite of Phase 1's `later`:** capture without reliable
  retrieval is a broken promise and a guilt graveyard — ship them together or not at all
  (`brain_fry` design-impl 4). Do **not** expose `later` to users until this lands. **(D,E)**
- **Steps:** wire the VM to call `engine.keep(...)` on `later`; build `KeptReview.swift` (paper
  register, ADR-0013 ledger rows: glyph · summary · dotted leader · mono `capturedAt`; `from {intent}`
  dim; a tucked "show what you typed" disclosure for the verbatim prompt; four ghost-button triage
  actions). The three seams:
  1. **session-end** block on the *complete* screen (`Screens.swift`, `keptSince(session.startedAt)`,
     max three, `look at them →`);
  2. **next-start** recall row in Home's existing `RecallDropdown` (ADR-0016) via `keptFrom` (reuse the
     ADR-0010 Sørensen–Dice τ=0.6 matcher);
  3. **end-of-day** review (`keptToday()`), a quiet Home affordance shown **only when non-empty**
     (never a forced popup, ADR-0006).
  Anti-guilt-graveyard governor: `resurfacedCount ≥ 3` foregrounds an idea for an explicit decision —
  **never** auto-drops it.
- **Files:** `Sources/IntentfulUI/{KeptReview,SessionViewModel,Screens}.swift`,
  `Sources/IntentfulCore/SessionEngine.swift`, `Sources/intentful-cli/main.swift` (`export-kept`),
  `Tests/IntentfulCoreTests/CoreTests.swift`, `DECISIONS.md`.
- **Done = verifiable when:** a kept idea reliably reappears at all three seams in tests;
  `graduateKept` returns an `Intent` parsed from the summary and surfaces as a recall candidate;
  `let it go` resolves shame-free; resolved history caps at 200 while `.kept` ideas are never
  auto-removed.

### Phase 3 — The on-device alignment judge

- **Goal:** `check_alignment(task_summary) → AlignmentResult` as a two-stage **topical classifier**
  (never a moral judge), in-app, fail-OPEN-aligned. Explicitly documented as a **proxy** for the real
  reactive-vs-intentional axis (§1). **(C, B)**
- **Steps:** `AlignmentJudge` actor.
  - **Stage 1 — NLEmbedding pre-gate:** `NLEmbedding.sentenceEmbedding(for: .english)` built once;
    cache the intent vector keyed by `normalizeSummary`; pull both vectors via `vector(for:)`, compute
    cosine **ourselves** (Apple's `.distance(_:distanceType:.cosine)` returns an ambiguous 0…2 scale —
    own the metric, ADR-0010 precedent). `sim ≥ τ_aligned (start 0.55)` → aligned; `sim ≤ τ_drift
    (start 0.30)` → divergent; else escalate.
  - **Stage 2 — borderline only:** availability-gated `@Generable TopicJudgement {onTopic, clarity}`
    via FoundationModels, instructions framed **strictly topically** (the intent text never leaves the
    device), `prewarm()`-ed, rebuilt on intent change / 8-turn cap, 2.0s hard ceiling.
  - **Fallback:** no embedder *and* no model, or no active intent, or timeout → bias **aligned**
    (confidence 0.0, `source: .fallbackOpen`). A false `divergent` interrupting an intentional spawn is
    the costly error (`brain_fry` design-impl 1; matches `LaneFile` TTL fail-OPEN).
  - **`alignmentLog`** — additive, on-device, never transmitted (same tier as
    `SessionLogEntry.rawUtterance`): `similarity / source / verdict / confidence` + the user's
    `now`/`later` choice as **free ground-truth labels** to tune `τ`.
- **Files:** `Sources/IntentfulIntelligence/AlignmentJudge.swift`,
  `Sources/IntentfulCore/{Alignment,Models}.swift`, `eval/alignment/replay.py` (mirrors
  `eval/personalization/replay.py`), `Tests/IntentfulCoreTests/CoreTests.swift`.
- **Done = verifiable when:** unit tests pin Stage-1 thresholds + the fallback bias; the worked
  example (*"ship v1 to 3 people"* vs *"build a Tally survey"*) lands in the borderline band and
  escalates; the eval harness replays the log to tune `τ_aligned`/`τ_drift` (discharges ADR-0010's open
  "tune τ on real pairs").

### Phase 4 — `intentful-mcp` server + IPC wiring (Claude Code beachhead) · *the risky layer, behind a validated fork*

- **Goal:** the MCP layer, after the fork + store are proven in Phases 1–2.
- **Steps:** hand-roll the stdio server (§4.1) — **newline-delimited JSON-RPC 2.0**, reusing the
  bridge's *architecture* (read loop, `outLock`, dir-watch, TTL fail-open) but **replacing** its 4-byte
  `readMessage`/`send` with line framing. Implement `initialize` / `notifications/initialized` /
  `tools/list` / `tools/call` / `ping`. **The read loop NEVER blocks** — each `tools/call` dispatches to
  a worker queue and the reply (echoing `id`) is written to stdout when it resolves, so `ping` and
  interleaved requests are always answered (mirrors `intentful-bridge` main.swift:119–122). **stderr-only
  logging, never `print()`, `JSONSerialization` `options:[]`** (stdout is the protocol).
  - **Detection (the two distinct moments — reconciles A/B/E):**
    1. **New-thread *sensor* (deterministic, silent):** the `initialize` handshake → the relay drops
       `mcp/sess_<clientId>.json` and **returns `initialize` immediately** (never block the spawn it's
       trying not to tax). The app *records presence* — **it does NOT raise a fork on bare
       `initialize`.** On Claude Code, launching several `claude` processes per project is normal; a
       silent on-intent spawn must never interrupt (critique fix to R9). The sensor only feeds future
       reactive heuristics.
    2. **Task-shift (the interruption):** `check_alignment` is a `tools/call` carrying task text.
       `aligned` / `no active session` return instantly (no island). A judged `divergent` raises the
       **non-blocking** fork (ignore == `now`); the tool call returns `continue` **immediately** (it
       does not wait 8s — see §1). The human's later tap on the island parks the idea via the app; the
       tool call has already returned.
  - App side: `MCPEventBridge` watches `mcp/` (flat) + reconciles on launch; `SessionViewModel` writes
    `mcp/status.json` beside its existing `LaneFile.write(...)` on the 15s heartbeat tick; `MCPResponder`
    builds the tier-gated reply. Commit a project-scope `.mcp.json` + a one-line `CLAUDE.md` rule into
    *this* repo to dogfood. Tier 0 only this phase.
- **Files:** `Sources/intentful-mcp/main.swift`, `Sources/IntentfulCore/MCPBridgeFiles.swift`,
  `Sources/IntentfulUI/{MCPEventBridge,SessionViewModel,Island}.swift`,
  `Sources/IntentfulIntelligence/MCPResponder.swift`, `Package.swift`, `.mcp.json`,
  `mcp/register-mcp.sh`, `CLAUDE.md`, `DECISIONS.md`.
- **Done = verifiable when:** a smoke test pipes `initialize` + `tools/list` + `tools/call` lines and
  asserts newline-delimited replies with echoed `id`, and that the read loop still answers a `ping`
  *during* an in-flight tool call; a real Claude Code session in this repo raises a fork on a divergent
  `check_alignment`; `later` parks and resurfaces at session end; killing the app makes `check_alignment`
  fail-open (`continue`) in <50ms; a `park_<uuid>.json` dropped while the app is down is ingested on next
  launch; concurrent relays never race (per-`callId`/`uuid` files).

### Phase 5 — Privacy hardening: audit inspector + Tier 1  ·  *+ leaf-sandbox SPIKE*

- **Goal:** convert the privacy *claim* into a user-legible *fact*, and add the opt-in stronger-brain
  tier. **(F)**
- **Steps:**
  - **Audit inspector** — a "what crossed" pane in `Settings.swift` (paper register): reverse-chron
    paired `→`/`←` rows from `mcpAudit` (rolling 500 in `state.json`) + an uncapped append-only
    `mcp-audit.log` NDJSON sidecar **beside `state.json`** (outside `mcp/`) + `intentful export-audit`.
    Store `inbound`/`outbound` **verbatim** (outbound *is* the leak surface). This is the trust artifact.
  - **Tier 1 opt-in** — `MCPResponder` additively includes `intent` / `note` only when
    `Settings.mcpPrivacy == .claudeReadsIntent`; `status.json` additively carries `intent`; each audit
    row freezes its `privacy` at write time so a later toggle never rewrites history. Coarsen any crossed
    `confidence` to `low/medium/high` on the wire (keep the float on-device).
  - **Leaf-sandbox SPIKE (GO/NO-GO, *not* a foregone recommendation — critique fix).** *Goal:* make
    "no network" kernel-enforced rather than asserted. *Open questions to resolve in the spike:* (a)
    can a standalone Mach-O executable (not an `.app`) carry `com.apple.security.app-sandbox` +
    `network.client`/`network.server` **absent** + a `temporary-exception.files.home-relative-path.read-write`
    scoped to `Library/Application Support/intentful/mcp/`, under **ad-hoc dev signing** *and* Developer
    ID notarization? (b) Under the sandbox, `FileManager.urls(for:.applicationSupportDirectory)` and
    `NSHomeDirectory()` resolve to the **container**, not the real `~/Library/...` — so the relay must
    build its `mcp/` path from the **real home** (`getpwuid(getuid())?.pointee.pw_dir`), and **must not
    share the path helper verbatim with the app**. (c) prove a sandboxed relay can actually read+write
    the real `mcp/` before depending on it. If GO: `Resources/intentful-mcp.entitlements`,
    `bundle-app.sh` signs the leaf, and a **bundle post-sign integration script** (not `swift test`)
    asserts `codesign -d --entitlements` shows sandbox-on / network-absent and `lsof -p <pid> -i` shows
    zero network FDs after a full `check_alignment` exchange. If NO-GO: fall back to the
    by-construction + by-audit guarantees (still strong: Tier 0 never writes the intent where the relay
    can read it).
- **Files:** `Sources/IntentfulUI/{Settings,SessionViewModel}.swift`,
  `Sources/IntentfulIntelligence/MCPResponder.swift`, `Sources/IntentfulCore/{MCPAudit,SessionEngine}.swift`,
  (spike) `Resources/intentful-mcp.entitlements`, `bundle-app.sh`, `scripts/verify-mcp-sandbox.sh`,
  `DECISIONS.md`.
- **Done = verifiable when:** the inspector shows literal in→out bytes 1:1 with an "intent shared"
  marker only on Tier-1 rows; toggling to Tier 1 makes `intent_status` return the summary and the
  in-conversation `note` appear; the empty state reads `nothing's crossed yet.`; *(if sandbox GO)* the
  post-sign script is green on the bundled binary.

---

## 4. The MCP tool & IPC contracts

### 4.1 stdio JSON-RPC (the relay's wire) — **(A)**

Newline-delimited, one JSON object per line, `\n`-terminated, no embedded newlines. **stdout is sacred**
(logging → stderr only; `JSONSerialization` `options:[]` emits no raw `0x0A`). Methods: `initialize`,
`notifications/initialized` (no reply), `tools/list`, `tools/call`, `ping`; everything else → `-32601`.
Carry `id` as opaque and echo it untouched (Claude Code may send strings). Tool-*execution* failures
return a normal result with `isError: true` (not a JSON-RPC error) so the model can react.

**`initialize`** — respond with the newest protocol version the relay actually implements; if the
client's `protocolVersion` is older but known, negotiate down to it; do **not** blindly echo an unknown
version. *(Confirm the pinned constant against the current MCP spec's version list before committing —
treat the date string as TODO-verify.)* Advertise only `tools`; keep `instructions` < 2 KB:

```json
// → result
{"jsonrpc":"2.0","id":1,"result":{
  "protocolVersion":"<newest the relay implements; TODO-verify>",
  "capabilities":{"tools":{"listChanged":false}},
  "serverInfo":{"name":"intentful","version":"0.1.0"},
  "instructions":"intentful gates focus sessions on-device. When a new task begins or the direction shifts, call check_alignment before going deep. To keep an idea for later without losing it — and without leaving what you're in — call park_vector; it comes back at a natural seam. intent_status reports whether a session is active."}}
```

**`tools/list`** — the only leak surface is a *return value*, so inputs stay rich, returns stay terse:

```json
{"jsonrpc":"2.0","id":2,"result":{"tools":[
 {"name":"check_alignment",
  "description":"Call at the start of a new task, or when the work changes direction, before going deep. Returns whether this task fits the current focus session. Pass one short line summarizing the task.",
  "inputSchema":{"type":"object","properties":{
     "task_summary":{"type":"string","description":"one short line: what you're about to work on"}},
     "required":["task_summary"]}},
 {"name":"park_vector",
  "description":"Keep an idea for later without losing it, and without leaving what you're in. Captures the idea (and, if given, the half-written prompt verbatim) so it comes back at a natural seam.",
  "inputSchema":{"type":"object","properties":{
     "summary":{"type":"string","description":"the idea, one line"},
     "prompt_draft":{"type":"string","description":"optional: the half-typed prompt, captured verbatim"}},
     "required":["summary"]}},
 {"name":"intent_status",
  "description":"Whether a focus session is active right now, and when it started. Metadata only.",
  "inputSchema":{"type":"object","properties":{}}}
]}}
```

> *Voice note (critique fix):* the earlier draft said "set an idea aside" — **banned**. "Set aside" is
> the *opposite* concept (the block-list wall, ADR-0017). Park copy is **"keep … for later"** + **"it
> comes back at a natural seam"** (trust-by-return), never "to free/clear your mind" (the debunked
> Zeigarnik claim, `brain_fry` §2). Wire names (`park_vector`) are exempt from the jargon lock (§6.12).

**`tools/call` returns** (Tier 0 — intent-free tokens; these bytes persist in the transcript forever, so
the verdict token is **neutralized** too — `divergent`, not "drift"):

```json
// check_alignment → divergent (non-blocking fork raised in the app; tool returns immediately)
{"jsonrpc":"2.0","id":3,"result":{
  "content":[{"type":"text","text":"continue"}],
  "structuredContent":{"verdict":"divergent","confidence":"high"},"isError":false}}
// park_vector → returned only AFTER the durable file write succeeds
{"jsonrpc":"2.0","id":4,"result":{
  "content":[{"type":"text","text":"kept"}],"structuredContent":{"kept":true},"isError":false}}
// intent_status → Tier 0 metadata only (Tier 1 additively adds "intent")
{"jsonrpc":"2.0","id":5,"result":{
  "content":[{"type":"text","text":"active"}],
  "structuredContent":{"active":true,"started_at":"2026-06-30T09:12:00Z"},"isError":false}}
```

`check_alignment` text tokens: `aligned` (proceed) · `continue` (divergent — the fork is the human's,
not Claude's; Claude proceeds) · `no active session` (stale/absent `status.json`, <50ms).

### 4.2 The relay's `check_alignment` path — non-blocking, fail-open up front (A,B)

```swift
// Runs on a WORKER queue (dispatched off the read loop) so ping/other requests are never starved.
func handleCheckAlignment(_ taskSummary: String, id: JSONRPCID) {
    // 1) Cheap synchronous gate read — NO request, NO island when there's nothing to judge.
    guard let s = MCPFiles.readStatus(),                                    // reads mcp/status.json ONLY
          Date().timeIntervalSince1970 - s.heartbeat < MCPFiles.statusTTL,  // app alive? (~30s = 2× re-stamp)
          s.active
    else { return reply(id, text: "no active session") }                   // fail-OPEN, <50ms

    // 2) Hand the summary to the app to JUDGE + (if divergent) raise the non-blocking fork.
    //    We do NOT wait for the human's now/later — that happens on the island, asynchronously.
    let callId = UUID().uuidString
    MCPFiles.drop(MCPRequest(callId: callId, clientSessionId: clientSessionId,
        taskSummary: taskSummary, createdAt: .now,
        expiresAt: Date().addingTimeInterval(MCPFiles.judgeTTL)), prefix: "req_")

    // 3) Brief wait ONLY for the verdict (judge latency ~<2s), never for the human choice.
    let reply = MCPFiles.awaitReply(callId: callId, until: .now + MCPFiles.judgeTTL)  // ~2.5s ceiling
    MCPFiles.delete(callId, prefix: "req_")
    switch reply?.verdict {
        case .aligned:        return reply(id, text: "aligned")
        case .divergent, nil: return reply(id, text: "continue")           // nil == timeout → fail-open
        case .unsure:         return reply(id, text: "continue")
    }
}
```

The ~2.5s bound is just judge latency (not the human's decision), and it runs on a worker queue — the
read loop stays live for `ping`/other calls throughout. **(critique fixes: no 12s block; read loop never
deaf.)**

### 4.3 The app↔relay files — flat `mcp/`, atomic-write, tolerant-decode, TTL-reaped

```jsonc
// mcp/status.json   — app → relay, re-stamped on the existing 15s heartbeat. Tier 0: NO intent.
{ "schema":"intentful.mcp.status.v1", "active":true, "tier":0,
  "startedAt":1751298900.0, "heartbeat":1751299200.42 }                     // Tier 1 additively adds "intent"

// mcp/sess_<clientId>.json   — relay → app (initialize presence + heartbeat; the new-thread SENSOR)
{ "schema":"intentful.mcp.session.v1",
  "clientSessionId":"claude-code:/Users/daan/…/intentful:pid-4821",
  "clientName":"claude-code", "root":"/Users/daan/…/intentful",
  "connectedAt":1751298900.0, "heartbeat":1751299200.0 }

// mcp/req_<callId>.json   — relay → app (check_alignment carries the summary)
{ "schema":"intentful.mcp.request.v1", "callId":"9C2F…",
  "clientSessionId":"claude-code:/…/intentful:pid-4821",
  "taskSummary":"build a Tally survey form", "createdAt":1751299200.10, "expiresAt":1751299202.60 }

// mcp/reply_<callId>.json   — app → relay (terse; NO intent, NO coaching in Tier 0)
{ "schema":"intentful.mcp.reply.v1", "callId":"9C2F…",
  "verdict":"divergent", "decidedAt":1751299201.30 }                        // confidence omitted Tier 0; additive Tier 1

// mcp/park_<uuid>.json   — relay → app; DURABLE record (intent text ABSENT — the app fills it at ingest)
{ "schema":"intentful.park.v1", "id":"B1E7…",
  "summary":"survey how people work with AI",
  "capturedPrompt":"build a Tally form to ask makers how they use AI day to day…",
  "source":"claudeInitiated", "capturedAt":1751299200.0 }
```

**Never-stuck + never-lost guarantees** (the `LaneFile`/bridge TTL idiom + critique fixes):
- the relay deletes its own `req_` file after reading the reply; `MCPEventBridge` runs a 60s sweeper for
  orphaned `req_`/`reply_` files past `expiresAt` (caller already failed-open);
- **`park_` files are the durable record** — `park_vector` returns `{kept:true}` *only after* the file
  write succeeds, and the app **reconciles `park_` files on launch** before the watcher takes over
  (idempotent `ingest` by id on both the live + launch paths), so a park dropped while the app is down is
  never lost (`brain_fry` §4 / design-impl 4 — capture must pair with real retrieval). **(critique fix)**
- `clientSessionId` is per-conversation on **Claude Code** (fresh server per process), per-connection on
  Desktop — the detection asymmetry we lean into. **Boundary (critique fix):** `initialize` fires per
  server *process*, so an in-process new conversation (`/clear`) does **not** restart the server — the
  **SessionStart hook (§6.3) is the primary deterministic signal for Claude Code**, covering new/resume/
  clear where `initialize` does not.

### 4.4 The two park paths (reconciles A/B/D)

- **App-side auto-park** (`later` tapped on the island): the app already holds the `taskSummary` (from the
  request it judged) + the live intent → calls `engine.keep(...)` directly. No inbox file. Token = `kept`.
- **Claude-initiated `park_vector`**: relay writes `mcp/park_<uuid>.json` → returns `{kept:true}` once the
  write succeeds → `MCPEventBridge` ingests (idempotent by id) → deletes the file. The verbatim half-typed
  prompt can *only* arrive here (intentful can't see Claude's unsent input box).

### 4.5 The `KeptIdea` model (D)

```swift
public enum KeptStatus: String, Codable, Sendable { case kept, done, scheduled, droppedGently, graduated }
public enum KeptSource: String, Codable, Sendable { case spawnFork, claudeInitiated, manual, offLane }
public struct KeptIdea: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var summary: String          // Claude-sent (task_summary or park_vector arg)
    public var capturedPrompt: String   // half-typed prompt, verbatim (brain_fry §5; "" when absent)
    public var capturedAt: Date
    public var keptFromIntent: String   // denormalized, like CompletedSession.intentSummary
    public var keptFromKind: IntentKind
    public var source: KeptSource
    public var status: KeptStatus       // never auto-transitions out of .kept
    public var resolvedAt: Date?
    public var handoffNote: String?     // "→ linear" / "→ became today's focus"
    public var resurfacedCount: Int     // anti-guilt-graveyard governor (≥3 → foreground for an explicit call)
    // tolerant decode: every field decodeIfPresent-defaulted; unknown enum rawValue → safe default
}
// PersistedState additive: keptIdeas:[KeptIdea]=[], mcpAudit:[MCPExchange]=[]; currentVersion stays 1.
```

---

## 5. Privacy, audit & voice

### 5.1 The two stances (not a dial — same ethos as ADR-0017 "lists not sliders") **(F)**

The difference lives **entirely in the return payload**, gated once in the app (`MCPResponder`), never
in the leaf. **Default `.onDeviceOnly`.**

| `check_alignment` field | Tier 0 `onDeviceOnly` (default) | Tier 1 `claudeReadsIntent` (opt-in) |
|---|---|---|
| verdict token | ✅ `aligned`/`continue` | ✅ same |
| `confidence` | ✅ coarse bucket `low/medium/high` | ✅ same |
| `intent` | ❌ **never present** | ✅ the intent summary |
| `note` (in-conversation nudge) | ❌ (renders in the native island instead) | ✅ a short warm nudge |

`park_vector` / `intent_status` are tier-invariant on the leak axis (`park_vector` returns only
`{kept:true}`; `intent_status` adds `intent` only in Tier 1). **Privacy by omission-at-source:** in
Tier 0 the intent string is never written into any file the leaf can read.

### 5.2 Three layered guarantees + the audit inspector **(F)**

1. **By construction** — Tier 0 never writes the intent into `mcp/`. *(Always true; no signing needed.)*
2. **By the kernel** — *(the Phase-5 SPIKE, GO/NO-GO)* the leaf is App-Sandboxed, no network entitlement,
   reach scoped to the real `mcp/` only. This is what would make "no network" *enforced* rather than
   asserted on a non-sandboxed trunk (ADR-0015 ships the trunk non-sandboxed; we'd sandbox the *leaf*).
   Verified by `scripts/verify-mcp-sandbox.sh` (post-sign `codesign` + `lsof`), **not** `swift test`.
3. **Legible** — `MCPExchange` stores `inbound`/`outbound` **verbatim**; the "what crossed" pane shows
   paired in→out rows (rolling 500 in `state.json`; uncapped `mcp-audit.log` NDJSON beside `state.json`).
   Tier-1 rows carry an "intent shared" marker.

### 5.3 Proposed user-facing copy (every line tagged with the lock it satisfies)

> **One verb, locked: "keep" / "later" / "kept"** (critique fix — never "parked", never "set aside",
> never "block"). The count reads **`{n} kept`**.

| Surface | Copy | Lock satisfied |
|---|---|---|
| Spawn fork (island), title / prompt | `new thread.` / `now, or later?` | show-don't-tell (the choice, not narration, ADR-0011); `now` is the zero-friction default (`brain_fry` impl-1: tax the reactive, never the intentional) |
| Mid-session divergence subtitle | `is this part of "{intent}"?` | the existing ADR-0017 gray-zone string; escape-as-hero |
| `later` confirm | `kept. it comes back when you wrap up.` | trust-by-return (names reliable return, **not** relief — Zeigarnik forbidden, `brain_fry` §2); no "pause"; no caretaker (ADR-0006) |
| After `later` | a bare `{n} kept` count ticks up | show-don't-tell (the demonstration *is* the trust-builder; if one line is wanted, max is `it'll be here`) |
| Session-end block header | `2 ideas you kept` | show-don't-tell (the list is the message; no "intentful saved these for you") |
| Next-start recall row | `earlier you wanted to {summary}. start there?` | trust-by-return + honor-the-signal; agency (a question); **never** "you never finished…" (open-loop guilt) |
| Review header / subhead | `what you kept today` / `give each one a home, or let it go.` | plain language, no jargon; no-shame; agency |
| Triage actions | `do it now` · `give it a time →` · `let it go` · `make it today's focus` | `let it go` is shame-free (never "delete/discard/trash"); hand-off framing = the scope guardrail |
| Resurfaced ≥3× | `this one keeps coming back —` | trust-by-return; agency (still the user's call, no auto-drop) |
| Hand-off done | `→ linear` / `→ a doc` / `→ calendar` | scope guardrail (capture+triage, then get out of the way) |
| Tier 1 in-conversation `note` (when divergent) | `not part of "{intent}" — keep it for later?` | **show-don't-tell**: a question, not a directive; no "i've got you"/"let me handle it" (ADR-0006); names return not relief |
| Privacy toggle (Settings) | `on-device only` / `let claude read the intent` + `a real trade: more help, less privacy. your call.` | ADR-0006 capable-adult; Tier 1 first-class not grudging; no fear-nudge |
| Audit empty state | `nothing's crossed yet.` | show-don't-tell |

**Banned in this feature** (explicit): "clear your head" / "off your plate" / "free your mind" / "stop
holding it" (Zeigarnik, debunked); "i've got you" / "let me handle these for you" (caretaker, ADR-0006);
"set aside" / "block" / "blocked" for kept ideas (those are the **block-list wall**, ADR-0017 — kept
ideas are **"keep"/"later"**); "parking lot" / "lane" (internal jargon, ADR-0011).

### 5.4 Worked example — the four mechanism steps, end to end (`MCP_EXPLORATION` L82–88)

Daan's day intent: *"ship v1 to 3 people and ask if it's useful."* Mid-session, mid–agent-wait, he has
the idea to build a Tally survey of how people work with AI. Real idea, possible scope-creep.

1. **Detect** — Claude calls `check_alignment("build a Tally survey form")`. The relay reads
   `status.json` (active), drops `req_<id>`.
2. **Judge (on-device, in-app)** — Stage-1 cosine of *"build a Tally survey"* vs *"ship v1 to 3 people"*
   lands in the borderline band → Stage-2 FoundationModels topical call → `divergent (high)`. The intent
   text never left the device; only `{verdict:"divergent", confidence:"high"}` (Tier 0) ever crosses.
3. **Fork (non-blocking island)** — `focusing on: ship v1 to 3 people · 1 kept` → `new thread. now, or
   later?`. The `check_alignment` tool call has already returned `continue` — Claude isn't blocked.
4. **Park + resurface** — Daan taps `later`; `engine.keep(...)` stores the idea (+ the prompt draft, if
   `park_vector` carried it). At session end the *complete* screen shows `1 idea you kept`; the
   end-of-day review asks `give it a home, or let it go.` — and `make it today's focus` graduates it into
   tomorrow's intent. *The entire feature, demonstrated on its own author.*

---

## 6. Risks & open founder-decisions

### 6.1 Risks (deduped, ranked)

| # | Risk | Mitigation | Sev |
|---|---|---|---|
| R1 | **Detection reliability** — tools are model-controlled; the mid-session task-shift (the real ADHD moment, `MCP_EXPLORATION` R4) only fires if Claude calls `check_alignment`; worst on Desktop. **(A,E)** | Lead with the **deterministic signals**: the `initialize` presence sensor + a Claude Code **SessionStart hook** (§6.3) that writes `sess_*.json` on new/resume/clear; stack the server `instructions` + tight tool `description` + a one-line `CLAUDE.md` rule enumerating shift-cues. Beachhead Claude Code; defer Desktop. | High |
| R2 | **Retrieval ships late** → broken promise + guilt graveyard (`brain_fry` §4). **(D,E)** | Hard co-requisite: Phase 1's `later` is gated on Phase 2's seams; durable `park_` files + reconcile-on-launch; never expose capture without return. | High |
| R3 | **Judge measures the wrong axis** — it classifies *topic*, but the science taxes *reactive* spawning; a topically-divergent but **intentional** pivot is the science's "divergent-thinking gold," not the harm. **(C, critique)** | v1 fork is **non-blocking, ignore == `now`** — a misread costs nothing. No bounded breath until gated on a real reactive signal (R9). Documented as the judge's known limitation in the ADR. | High |
| R4 | **stdout contamination** desyncs the stream (stray `print`, framework log, pretty-print). **(A)** | Single stderr-only `log()`; ban `print()` in the target; `JSONSerialization` `options:[]`; all model work in the app, not the relay; smoke test asserts newline-delimited replies. | Med |
| R5 | **Concurrent relays race** on IPC files (one per Claude Code project). **(A,D)** | Flat per-`callId`/`uuid` atomic files; app drains; relay never RMWs a shared array; `status.json` read-only from the relay; `ingest` idempotent by id. | Med |
| R6 | **Leaf-sandbox feasibility unproven** — standalone-Mach-O sandboxing, real-home path construction, ad-hoc-signed sandbox + temp-exception in the dev loop are all unverified; the container-path trap silently breaks IPC. **(F, critique)** | **Demoted to a GO/NO-GO spike** (§5.2 step 3 / Phase 5). Build the path from `getpwuid(getuid())`, not `FileManager.applicationSupportDirectory`. By-construction + by-audit guarantees stand even if NO-GO. | Med |
| R7 | **Verdict persists in the transcript forever** (`MCP_EXPLORATION` R2). **(F)** | It's metadata, not content; neutralized to `divergent` (not "drift"); confidence coarsened to a bucket; the inspector demonstrates the exact ceiling. | Low |
| R8 | **Mapping depends on honest self-summaries** (`MCP_EXPLORATION` R3). **(F)** | Accept lossy detection as the price of not ingesting Claude's context; label `inbound` as "what claude said it was doing"; Tier 1's better self-assessment is an honest second reason to opt in. | Med |
| R9 | **Fork noise** — *resolved for v1:* the bare-`initialize` sensor **never** raises a fork, so a silent on-intent `claude` launch never interrupts. A fork fires **only** on a `check_alignment` the model actually sent with task text. A future reactive heuristic (wait-gap / rapid-succession) can *gate a bounded breath* — deferred, not v1. **(E, critique)** | Built-in by §3 Phase 4 design. | Low |
| R10 | **Scope creep** — `KeptIdea` grows notes/tags/sub-tasks → intentful drifts into a to-do app. **(D)** | Terminal states are only `done/scheduled/droppedGently/graduated` (three hand OFF); "no edit/tags/folders" is an explicit review gate; hand-off copy reinforces getting out of the way. | Med |

### 6.2 Open founder-decisions (consolidated, ranked; my recommendation first)

1. **Tier 0 vs Tier 1 default** → **Tier 0 only** for the first dogfood (keeps the audit story airtight
   while detection reliability is unproven); Tier 1 opt-in in Phase 5. Tier 1 is your stated personal
   preference and a legitimate "more help, less privacy" trade. **(A,B,F)**
2. **Dogfood `.mcp.json` in THIS repo now?** → **yes.** Commit a project-scope `.mcp.json`
   (`{ "mcpServers": { "intentful": { "command": "…/intentful-mcp" } } }` — **no `alwaysLoad` field; that
   doesn't exist**, critique fix) + the one-line `CLAUDE.md` rule, so the fork is dogfooded inside the
   Claude Code session building it. Real mechanism = you approve the server on first use; `instructions`
   + tool descriptions + the `CLAUDE.md` rule nudge the calls; the SessionStart hook is the deterministic
   floor. **(A)**
3. **SessionStart hook as the primary Claude Code signal?** → **build it in Phase 4**, not held in
   reserve — it fires on new/resume/clear where `initialize` does not (critique fix). **(A,E)**
4. **Pursue the leaf sandbox?** → **spike it (GO/NO-GO), don't assume it.** The by-construction +
   by-audit guarantees are strong without it; the kernel guarantee is a bonus if the spike says GO. **(F)**
5. **No `.block` wall on the AI surface in v1?** → **gray-only / non-blocking** (divergence is always a
   dismissible fork, never a wall) — consistent with "catch the good idea, don't block it." Revisit if
   users want to wall a whole topic out of AI sessions. **(B,C)**
6. **Vocabulary** → confirm **"keep" / "later" / "kept" / "what you kept today"** — never "parking lot",
   "set aside", or "block". **(D,E)**
7. **`resurfacedCount` foreground threshold** → proposed **3**. **(D)**
8. **"Graduate into today's focus" = recall seed (v1) vs Favourite** → **recall seed** (reuses
   ADR-0010/0016 infra) until a favourites-creation entry point lands. **(D)**
9. **`alignmentLog` on-device** (intent + task text + the `now`/`later` label) — OK at the same
   never-transmitted tier as `SessionLogEntry.rawUtterance`? It's the only way to tune `τ` on real data.
   → **yes.** **(C)**
10. **MCP-driven hand-off** (`MCP_EXPLORATION` L77–79: "file these where they belong" over MCP) →
    **deferred, named.** v1 hand-off is manual (`→ linear`/`→ a doc`/`→ calendar` open destinations); an
    MCP write-back seam is a later phase. **(D, critique missing-piece)**
11. **ADRs to append on graduation** (`DECISIONS.md`): (a) gating AI sessions over MCP — hand-rolled
    JSON-RPC (no SDK, ADR-0001), the flat `mcp/` drop-dir IPC, judge-in-app, fail-open verdict,
    non-blocking fork; (b) two privacy stances (default on-device-only) via omission-at-source + the
    audit inspector (+ the optional kernel-sandboxed leaf); (c) the kept-ideas capture/resurface model +
    the single-writer park-inbox contract. **(A,D,F)**

---

## Appendix — critique change-log (what the adversarial pass changed)

- **Blocker:** flattened the IPC to a single `mcp/` directory with prefixed filenames — the bridge's
  `O_EVTONLY` directory watch can't see files created in subdirectories, which would have made the app
  silently receive nothing.
- **Major:** the relay's read loop never blocks — `tools/call` dispatches to a worker queue; the reply
  is written async echoing `id` (was a 12 s synchronous block that would starve `ping`).
- **Major:** `check_alignment` no longer waits for the human's now/later — the fork is **non-blocking**,
  so a topical misread never taxes an intentional pivot (the deepest science issue: topic ≠ reactive).
- **Major:** dropped the fabricated `.mcp.json alwaysLoad` field; the real detection floor is the
  SessionStart hook + `initialize` + instructions/descriptions.
- **Major:** the leaf sandbox is now a GO/NO-GO **spike** (path built from the real home, not the
  container), not a foregone recommendation.
- **Major:** `park_` files are durable + reconciled on launch; `{kept:true}` only after the write — no
  lost captures while the app is down.
- **Major:** the new-thread sensor never raises a fork on bare `initialize` — only an actual
  `check_alignment` with task text interrupts (kills fork-noise on the dogfood surface).
- **Fixes:** verdict/vocabulary neutralized (`divergent`/"kept", never "drift"/"set aside"/"parked");
  sandbox checks moved to a post-sign script (not `swift test`); `later` is a panel click (no global
  hotkey); `protocolVersion` negotiated not echoed; Tier 1 `note` copy + the end-to-end worked example
  added.
