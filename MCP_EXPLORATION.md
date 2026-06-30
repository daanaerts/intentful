# MCP_EXPLORATION.md — gating AI sessions, not just apps & sites

> **Status: PARKED IDEA, not a commitment (2026-06-30).** Captured so it survives past
> a brainstorm. Nothing here is decided. When/if any of it hardens into a real
> decision, it graduates to `DECISIONS.md` as an ADR. Voice/science constraints in
> `CLAUDE.md` and `SCIENCE.md` still bind every word of user-facing copy here.
> Research spine: `science/brain_fry.md`.

---

## Why this exists

Most of the work our audience does now happens *inside* ChatGPT/Claude. intentful gates
apps and websites — but to macOS, five Claude windows on five different threads all look
like one app. **App/window gating is blind to drift happening inside a single app.** A
local MCP is the only sensor that can see it.

## The one realization that reshapes the product

intentful for **apps/sites is subtractive** — LinkedIn, a game: 99/100 it's pure
distraction, the answer is just *no*, no capture needed.

intentful for **AI sessions is additive** — the off-intent thing is usually a *good
idea*, not garbage. You can't humanely block it; you have to **catch it**. Same
intent-gate spine, opposite payload: block the bad vs. **park the good**.

So the AI surface needs a primitive the app/site surface never did: **a parking lot.**

---

## The mechanism (assembled from three angles that converged)

At the moment you open Claude session #5 while #1–4 are running:

1. **MCP detects it** — a new client connection to intentful's local server (and/or
   Claude calls `check_alignment` per a one-line `CLAUDE.md` hook the user adds).
2. **On-device judge** decides aligned / drift: cheap embedding pre-gate
   (`NLEmbedding`), only borderline cases escalate to the Foundation Model. The verdict
   is a *judgment*, framed as a topical-classification task — well within a ~3B model.
3. **The spawn fork** (native menu-bar island, not a modal — ADR-0007 register):
   `focusing on: ship v1 to 3 people · 2 set aside` → **"new thread. now, or later?"**
   - `now →` — one keystroke, zero penalty. **Parallelism untouched.**
   - `later` — captures the idea + the half-typed prompt, verbatim, to the parking lot.
     You stay put; the new thread doesn't open.
4. **Parking resurfaces at a seam** — session end / next start / an end-of-day review
   (*"what did we park today?"*). Trust is built by reliable return, never by claiming
   mental relief (Zeigarnik is debunked — see `science/brain_fry.md` §2).

## Privacy model — two tiers, user's choice

The key asymmetry: **everything a tool *returns* enters the LLM's context (→ Anthropic);
everything Claude *sends* was already in its context.** So the only leak surface is the
*return value*.

- **Tier 0 — full privacy (default).** Inverted + split-channel. Claude sends a one-line
  task summary; intentful returns only a terse `aligned`/`drift` verdict. The intent text
  and the warm coaching stay in intentful's native UI, on-device, never crossing to the
  LLM. Provable: the MCP component has no network entitlement (localhost/stdio only).
- **Tier 1 — stronger-brain mode (opt-in).** Claude *reads* the intent so the more
  capable model can self-align and coach in-conversation. A legitimate, deliberate trade:
  *Daan's stated personal preference* — "i already entrust so much of my thinking to
  Claude; the stronger model probably makes better calls." Off by default for the
  privacy-sensitive market; first-class, not grudging, for those who choose it.

Plus: a local, append-only **audit inspector** showing exactly what each exchange
contained — the trust the whole pitch rests on.

## The parking lot — what it is and (critically) what it is NOT

- It's a **pre-triage inbox, even before the to-do list.** Not a task manager. A place an
  idea lands so the brain can *stop holding it* — because it trusts retrieval, not because
  open loops "haunt" you (they don't; debunked).
- **Honoring the signal:** at the end-of-day review you prune — do it / schedule it /
  drop it / graduate it into *tomorrow's* intent. The idea gets its day on purpose.
- **Where intentful STOPS (the scope guardrail):** intentful owns *capture + resurface at
  a seam*. It does **not** become your notes app or to-do app. When a parked idea needs to
  live somewhere real (a project doc, Linear, a Tally form), intentful hands off — plausibly
  *also* over MCP ("file these where they belong"), but it does not try to *be* the
  destination. Capture and triage, then get out of the way. This boundary is what keeps the
  feature from drifting into "intentful is now a whole productivity suite."

## Worked example (this very session)

Daan's day intent: *"ship v1 to 3 people and ask if it's useful."* Mid-session he had the
idea to build a Tally questionnaire to survey how people work with AI. Real idea, possible
scope-creep. The product would have forked at that spawn — *"now, or later?"* — `later`
would have captured it (and the prompt), and tonight's review would have asked whether it
earns tomorrow's intent. That's the entire feature, demonstrated on its own author.

---

## MCP surface (sketch)

- `check_alignment(task_summary) → { verdict, confidence }` — never returns the intent.
- `park_vector(summary) → { parked: true }` — capture-don't-chase.
- `intent_status() → { active, started_at }` — metadata only, no intent text.
- Trigger: a one-line user-authored `CLAUDE.md` rule ("at session start / when the task
  shifts, call `check_alignment`"). Tool descriptions nudge but don't reliably self-fire.

## Sequencing recommendation

Ship the **spawn fork + the thinnest reliable parking lot** as one unit (capture is
inhumane without real retrieval). Day-intent spine and a live-vectors board come *after*
the fork proves it isn't reflex-dismissed. Cleanest path: prove the fork on **regular
apps/sites first** (detection exists today), then let the **MCP extend it into
Claude/ChatGPT** — the part that needs the privacy story airtight before shipping.

## Open risks

1. **Detection reliability** — will Claude actually call the check at the right moments?
   Will we catch "new conversation" *inside* an already-open app? (Biggest weak link.)
2. Verdict lives in the saved transcript forever (tiny leak, Tier 0).
3. Session↔meaning mapping depends on honest, fresh self-reported summaries.
4. Mid-session vector *change* (the real ADHD moment) is harder to catch than session start.
