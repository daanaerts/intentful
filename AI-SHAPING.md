# AI-driven lane shaping — design (was: feasibility brainstorm)

_Started as a feasibility brainstorm; now worked out into a concrete, code-grounded
design. Pairs with the inline "shaped this" float in **`mockups/home.html`** (type
"check the weather" → the shelf recedes → the lane is shaped inline, no settings
detour). The enforcement/engine half is in `PLAN.md` / `ENFORCEMENT.md`; this doc
is only about **how the lane gets built from the typed intent without making the
user walk through the shaping screen every time.**_

> **Not a new ADR yet.** Nothing here changes the spine — it's a smarter
> lane-builder feeding the same `decide()`. Promote the per-intent-key decision
> (§3) to `DECISIONS.md` when we build it; it's the only choice with real
> lock-in.

## The problem we're solving

Today: type intent → land on **Screen B (shaping)**, a settings-like grid you
re-pick every session. It "feels like going through a settings screen every single
time" (Daan, 2026-06-28). The shaping screen should become a **fallback you can
open**, not a **tollgate you pass through**.

Target feel: you type "check the weather", and the lane is **already shaped**
inline — about 5 min, the Weather app (+ Safari) — so the default action is just
**start**. Adjusting is one tap, not a screen.

## What we already have (don't rebuild it)

From `PLAN.md` / `IntentfulIntelligence`, with the exact symbols so this stays honest:

- **`HybridIntentParser`** (`Sources/IntentfulIntelligence/HybridIntentParser.swift`)
  — on-device LLM returns **kind + minutes** via `@Generable IntentUnderstanding`;
  rules own the lane; full fallback. Verified end-to-end ~0.3–0.8 s.
- **The instant-then-refine pattern already exists.** `prepareInstant(text,
  learned:)` builds a rules+learned lane *synchronously* (no LLM wait); `shape()`
  paints it, flips to Screen B, then `refineShaping` runs the async LLM pass and
  *quietly* upgrades the pick **only if the user hasn't touched the grid yet**
  (`userShapedGrid`). This is exactly the "calm shimmer, never a spinner" loop the
  inline float needs — it just lives at Screen-B granularity today. **Inline
  shaping is mostly relocating this loop under the input, not inventing it.**
- **`RuleBasedIntentParser.basePlan(for:)`** (`IntentParser.swift`) is today's
  kind→lane table (per `IntentKind`, five kinds + unknown). It already encodes
  "deepWork → Xcode/Terminal/Notion + github, social waits", etc.
- **`AppCatalog`** — `installed()` (real icons, incl. Utilities), `runningApps()`
  (a strong "relevant right now" signal), `isBrowser`. **`SiteCatalog.common`** —
  a static curated set (⚠️ *not* per-intent history; see §5). **`Settings.appUsage`**
  — `bundleID → activation count`, our "most used" signal.
- **`LearnedMapping`** (`Models.swift`) — `key: String` + `allow`/`block` Targets.
  Today `key == IntentKind.rawValue` (per-kind); `applyLearned` overlays it. The
  `key` being a free string is the hook that makes per-intent learning **purely
  additive** (§3).
- **Matching is `TargetMatcher`, never `==`.** Every dedup/contains below means
  `TargetMatcher.matches`, per backend conventions.

So the new work is **not** "add an LLM" — it's **"turn the parse into a confident,
pre-shaped lane, surface it inline, and learn per-intent so session 2+ needs no
model at all."**

---

## 1. The shaping pipeline (the layered lane resolver)

```
typed intent
   │
   ▼  on-device LLM (one call: kind + minutes + category tags — §4)
 understanding  ─────────────────────────────────────────────┐
   │                                                          │
   ▼  layered lane resolver (mostly rules, cheap, explainable)│
 ranked candidates, highest-confidence source wins per slot:  │
   1. exact per-intent LearnedMapping   key="intent:<norm>"   (§3)
   2. fuzzy per-intent LearnedMapping    (token overlap ≥ τ)  (§3)
   3. per-kind LearnedMapping            key=IntentKind.raw    (today)
   4. kind→lane base table               basePlan(for:)       (today)
   5. category tags → installed apps     resolve vs AppCatalog (§4)
   6. catalog gating                     installed? running? most-used?
   │
   ▼  ShapedLane { plan, confidence, rationale }
 rendered inline under the input ("✦ intentful shaped this for you")
   │
   ├─ start            (the default — one tap)
   ├─ ＋/－ an app      (inline, no screen; the edit is learned — §3)
   └─ "shape it →"     (opens full Screen B — a deliberate choice, the escape hatch)
```

**Key idea (unchanged, now precise):** the LLM is the *last* resort for app
**picks**, not the first. Layers 1–4 are pure rules+memory and cover every repeat
intent and every common kind. Layer 5 (LLM category tags) only fleshes out
**cold start** — the first time you ever type something we have no memory for.

### The resolver's output type (proposed)

The resolver should return more than a `Plan` — it should carry *why*, so the UI
can be honest (§6) and so edits know what they're overriding:

```swift
struct ShapedLane {
    var plan: Plan                       // the same Plan decide() consumes
    var confidence: Confidence           // high | medium | low  (§6)
    var rationale: [TargetSource]        // per-target: which layer placed it
}
enum Confidence { case high, medium, low }
enum LaneSource {
    case perIntentExact, perIntentFuzzy, perKindLearned,
         kindBase, categoryTag, runningNow   // ranked strongest → weakest
}
struct TargetSource { var target: Target; var source: LaneSource }
```

Resolution = walk layers 1→6, add a target only if no stronger layer already
placed it (`TargetMatcher` dedup), record its `source`. `confidence` = the
strongest source that actually contributed a pick (see §6). This lives in
`IntentfulIntelligence` (pure-ish; `AppCatalog` is `@MainActor`, so the catalog
signals are passed *in* as plain `[Target]`, keeping the resolver testable).

---

## 2. Cold-start app mapping — feasible on-device, with guardrails

**Feasible & cheap (already mostly built):**
- **kind→lane table** = `basePlan(for:)`. Ships. The refinement is finer-grained
  *category* resolution (§4) for the long tail, not replacing this.
- **installed / running / most-used gating** from `AppCatalog` + `Settings.appUsage`.
  If `Weather.app` isn't installed → fall back to Safari (exactly Daan's example).
  All data we already hold.
- **per-intent learning** (§3) — removes the model from the loop entirely for
  repeat intents. This is the single biggest win and needs **no LLM work**.

**Feasible but needs care (the LLM-picks-apps step):**
- Asking the on-device model for **bundle IDs** is the trap — they aren't in its
  training data and it will hallucinate. **Never let the model emit bundle IDs.**
- **Mitigation = classify into a closed set.** The model returns **category tags**
  from a fixed `@Generable enum` (mail, browser, editor, …); *we* resolve tags →
  installed apps against the catalog. Classification-into-a-known-set is far more
  reliable than free generation. Concrete schema in §4.
- **Latency budget:** kind+minutes is one call at 0.3–0.8 s. **Add the tags to the
  same call** — guided generation returns the whole struct at once, so tags cost
  ~no extra round-trip. A second call would risk doubling latency; don't.

**Deliberately not doing (Daan flagged it):**
- Auto-restricting to a single app. The lane stays **additive & forgiving** — show
  the confident pick(s), keep `＋` one tap away, learn what gets added.

---

## 3. Per-intent learning — the magic-on-session-2 layer

This is PLAN.md's "🔜 per-task learning" item, made concrete. It's the highest-ROI
piece and needs zero model work.

**The insight:** `LearnedMapping.key` is already a free `String`, and `applyLearned`
matches on it. So per-intent memory is **purely additive** — a new key *namespace*
alongside the per-kind ones. No schema bump, no migration; tolerant decode already
covers it.

**Key scheme:**
- per-kind (today): `key = intent.kind.rawValue` → `"deepWork"`
- per-intent (new): `key = "intent:" + normalize(intent.summary)`

`intent.summary` is already duration-stripped by `RuleBasedIntentParser.makeSummary`.
`normalize` = lowercase → strip punctuation → collapse whitespace → drop a small
stopword set (the, a, my, to, on, for, some). So "Reply to the Q3 memo" and "reply
q3 memo" land on the same key.

**Lookup order** (overlay strongest-first, so a per-intent pick beats per-kind):
1. **exact** `intent:<norm>` hit → use it, `confidence = .high`.
2. **fuzzy**: token-set similarity (Sørensen–Dice over normalized tokens) between
   the new summary and each stored `intent:` key; best match ≥ **τ = 0.6** wins,
   `confidence = .medium` (we matched a *neighbour*, not this exact intent).
3. else fall through to per-kind / base table.

**Writing it back:** when the user edits the inline lane or Screen B and starts the
session, write **both**:
- the **per-intent** mapping for `intent:<norm>` (this exact intent gets sharper), and
- keep updating the **per-kind** mapping (so a brand-new intent of a known kind
  still starts warm).

The diff we store is **edits relative to the resolved base** (added → `allow`,
removed → `block`), not the whole grid — so learning is corrections, matching how
`applyLearned` already works.

**Open tuning:** τ = 0.6 is a guess. Too loose → "write the q3 memo" wrongly
inherits "reply to the q3 memo"'s lane; too tight → no reuse. Make τ a constant,
probe it against a handful of real intent pairs, and only then consider per-token
weighting (rare tokens like "q3" should count more than "the"). Ship exact-match
first; add fuzzy once exact proves out.

---

## 4. The one LLM call — extend `IntentUnderstanding` with category tags

Keep it **one call**. Extend the existing `@Generable` struct so guided generation
returns kind + minutes + tags together:

```swift
@Generable
enum AppCategory {            // a closed set the model can ONLY pick from
    case mail, browser, calendar, notes, editor, terminal,
         design, spreadsheet, music, reading, none
}

@Generable
struct IntentUnderstanding {
    @Guide(description: "the kind of focus session") var kind: LLMKind
    @Guide(description: "planned length in minutes; 0 if none stated") var minutes: Int
    @Guide(description: "tool categories this intent needs, most relevant first")
    var categories: [AppCategory]
}
```

**Resolution (rules, in the resolver):** a static `AppCategory → [candidate
bundle-id / name]` table, intersected with `AppCatalog.installed()`, then ranked by
`runningApps()` → `appUsage` → catalog order. The model never sees or emits a
bundle ID; it only classifies into 11 fixed buckets. `none` lets it abstain.

**Always request, lazily use:** the call returns tags every time (free — same
round-trip), but the resolver only *uses* layer 5 when layers 1–4 came back thin
(cold start). For a repeat intent, tags are computed and ignored — that's fine.

**Failure mode (unchanged rule):** model slow/unavailable → `prepareInstant`'s
rules+learned lane is already on screen; we simply never upgrade it. The inline
shape **never blocks on the model** — same full-fallback guarantee as today, and
the same `raceWithTimeout(2.0)` ceiling `begin()`/`refineShaping` already use.

---

## 5. Site suggestions — honest about the gap

The mockup shows _"2 sites you've used before: buienradar.nl · weather.com — tap to
wave them in."_ **We can't ship that line truthfully today:** `SiteCatalog.common`
is a *static curated set*, and `appUsage` tracks **apps only**. There is no
per-intent (or per-kind) site-open history to rank.

**So, in order:**
1. **Record it first (cheap, on-device, private).** Add lightweight site-open
   logging keyed by the active session's kind (later: intent key), mirroring
   `appUsage`. Until that's been recorded for a while, there's nothing honest to
   recall.
2. **Once there's history, history wins.** "Sites you've used during weather-like
   intents" is concrete, private, and needs no model. Frame it as **recall, not
   recommendation**: "yours, that you've used" — never the app *steering* you to a
   place. (This matters for trust; suggesting sites can feel like nudging toward
   destinations.)
3. **LLM seeds cold-start only** — "user typed weather, no history" → a few generic
   weather sites, clearly the lowest-confidence layer. The moment real history
   exists, it supersedes the seed.

Until step 1 has data, the inline shape should **omit the sites line** rather than
show invented sites — honest-when-humble (§6).

---

## 6. Confidence → which inline state to show

The inline experience bends to how sure we are. `Confidence` comes straight from the
strongest `LaneSource` that contributed:

| confidence | strongest source | inline state |
|---|---|---|
| **high** | `perIntentExact`, or `perKindLearned`/`kindBase` where every app is installed | fully pre-shaped, **"start" is the hero** (mockup default) |
| **medium** | `perIntentFuzzy`, or partial install / `categoryTag` filled the gaps | pre-shaped + a quiet "looks right? ＋/－ below" |
| **low / cold** | only `categoryTag` / `runningNow`, no memory at all | best guess shown, **"shape it →" gently surfaced**, sites line omitted (§5) |

This is the honest version of "AI-driven": confident when we've earned it, humble
when we haven't — **never pretend**. The "✦ intentful shaped this for you" line
(mockup) is the warm, honest disclosure; A/B whether it shows at `high` (might feel
like bragging on an obvious call) vs only `medium`/`low`.

---

## 7. Build plan (phased, host-safe, no spine change)

Sequenced highest-ROI / lowest-risk first. Each rung is independently shippable.

- ✅ **S1 — inline shape, rules+learning only (built 2026-06-29, ADR-0010).** The
  `ShapedLane`/`LaneSource`/`Confidence` resolver lives in `IntentfulCore`
  (`LearnedLookup`); `HybridIntentParser.shapeInstant`/`shape` return it. The home
  input paints it instantly and refines via a debounced LLM pass
  (`SessionViewModel.refreshInline`); `HomeContent.inlineShape` + `InlineToolChip`
  render `start` / `－` / `shape it →`. Snapshot `1e-inline-shape`.
- ✅ **S2 — per-intent learning (built 2026-06-29, ADR-0010).** `intent:<norm>` key
  namespace (additive — no schema bump), per-kind-then-per-intent overlay order,
  `learn(from:)` writes **both** keys. Exact-match in `LearnedLookup.bestPerIntent`.
- ✅ **S3 — fuzzy per-intent match (built 2026-06-29, ADR-0010).** Sørensen–Dice
  over normalized token sets at τ = 0.6 → `.medium` confidence on a fuzzy hit.
  _Open: tune τ against real intent pairs._
- **S4 — category tags (§4).** Extend `IntentUnderstanding`, add the
  `AppCategory → candidates` table, wire layer 5 for cold start only. One call,
  same latency budget, rules fallback unchanged.
- **S5 — site recall (§5).** Site-open logging keyed by kind→intent; rank recalled
  sites; LLM-seed only when empty. Don't surface the sites line until there's data.

**Invariants to hold throughout (don't regress):**
- The model only *understands*; resolver builds the lane; actuators render. The
  inline shape is still `understand → build lane → decide → render`.
- Never block the inline shape on the model — `prepareInstant` paints first,
  refine is best-effort under `raceWithTimeout`.
- `TargetMatcher` for all matching; persistence stays tolerant-decode + additive
  (the `intent:` keys are additive by construction).
- Voice stays locked: "✦ intentful shaped this for you", "start intentful
  session", warm + lowercase, the escape is "shape it →".

---

## 8. Open questions (narrowed)

- **Fuzzy threshold τ.** Start 0.6; probe against real pairs (write vs reply, "q3
  memo" vs "q4 memo"). Per-token weighting (rare tokens count more) is a later
  refinement, not v1.
- **When does the "✦ shaped this" line show?** Always (warm/honest) vs only when
  `confidence < high` (avoid bragging on obvious calls). A/B; mockup shows always.
- **Category table coverage.** Ship the 11 buckets in §4; watch which cold-start
  intents resolve to `none` and grow the table from real misses, not guesses.
- **Per-intent key drift.** If a user's summaries for the same task vary a lot,
  exact-match underperforms and fuzzy carries it — confirm fuzzy is pulling weight
  before investing in smarter normalization (stemming, etc.).
- **Inline vs Screen B parity.** Inline edits and Screen B must write the *same*
  learned diff so they don't teach contradictory things; keep one write path.

## 9. Recommendation

1. **Ship S1 + S2 first** (inline shape + exact per-intent learning) — pure
   rules+memory, no model risk, and together they deliver ~all of the "magic on
   session 2" feel. This is the spine of the whole idea.
2. **Add S3/S4 (fuzzy + category tags)** for cold start and near-miss reuse, behind
   the latency budget, rules lane always the instant fallback.
3. **S5 (site recall) last**, and only after logging has real data — never ship
   invented sites.

_None of this changes the spine: it's still `understand → build lane → decide →
render`. We're only making "build lane" smart enough that the user rarely has to
open Screen B — and, by session 2, smart enough that the model sits out entirely._
