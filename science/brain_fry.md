# 10 · AI brain fry — the parallel-session problem

> **Status: SEED DOC (2026-06-30).** Daan wants to work on this a lot more. This is
> the research scaffold, honestly evidence-rated, not a finished principle. The
> cognitive-science spine is solid and decades-deep; the specific "agentic AI fries
> ADHD brains" bridge is *reasoned synthesis*, not yet a studied finding. Mark claims,
> don't hide them — same rule as the rest of SCIENCE.

**Backs:** a *new* product surface — gating not apps/sites but **AI sessions
themselves** (the spawn fork + the parking lot). See `MCP_EXPLORATION.md` for the
mechanism. This is the science that has to hold it up.

---

## The phenomenon, in one paragraph

You start a long agent task (Claude Code, ChatGPT). It runs; nothing needs you; the
hard part is still ahead. In that gap, a genuinely good idea arrives — and **right now
the only way to keep it is to chase it**, so you open another session on a new thread.
Repeat through the day and you have 4–5 concurrent threads, all nominally one project,
each pulling a different direction. The day's actual intent gets abandoned not by a
decision but by **dilution**, one reasonable thread at a time.

The harm is **not parallelism**. Intentional, dependency-mapped parallelism is real
leverage. The harm is **reactive, idle-triggered spawning** — threads born *from the
wait itself*, unbounded, each under-specified.

---

## 1. Is "AI brain fry" a real named thing?

**Claim:** No clinical term, but a cluster converges: *cognitive offloading*,
*cognitive debt* (MIT's coinage), *metacognitive laziness*, *automation complacency*.
Shared thesis: outsourcing thinking to an LLM lowers internal engagement and may erode
the offloaded skill over time.

**Evidence: mixed.** Cognitive offloading is a mature, replicated construct (predates
AI — calculators, GPS, Google). The strong "it damages your brain" version is weak.

- ⚠️ **MIT Media Lab, "Your Brain on ChatGPT" (2025)** — the headline EEG study.
  Three groups wrote essays (LLM / search / brain-only). LLM users showed weakest brain
  connectivity, ~83% couldn't quote their own essay, and engagement stayed depressed
  when later writing unassisted ("cognitive debt"). **Treat as evocative frame, not
  load-bearing:** n=18 at final session, released pre-peer-review, EEG connectivity is a
  blunt proxy, and the authors *themselves* warn against the "ChatGPT rots your brain"
  reading the media ran with. **Do not build product credibility on this brick.**
- *Metacognitive laziness*: the sharp, defensible idea — the problem isn't the AI, it's
  abdicating the *checking step* you'd otherwise do.

## 2. The real spine: attention residue, switch cost, open loops

This is where the evidence is strong and pre-dates AI. **This is the honest "why."**

- ✅ **Leroy (2009), "Why is it so hard to do my work?"** — coined *attention residue*:
  switching away from an **incomplete** task leaves cognitive resources bound to it, and
  *incompleteness is the strongest predictor of residue intensity*. Every backgrounded
  agent is a deliberately incomplete loop. → **You don't have 5 tasks. You have 5
  residues.** The working memory you'd need for deep thought is spent before you start.
- ✅ **Ophir, Nass & Wagner (2009, PNAS)** — the foundational multitasking-myth debunk:
  heavy media multitaskers were *worse* at filtering and switching, not better. No
  compensating edge was ever found.

> ⚠️ **CROSS-CHECK with `science/04-clearing-the-space.md` and the debunked tier:**
> the tempting explanation here is the **Zeigarnik effect** ("unfinished tasks haunt
> working memory"). A 2025 meta-analysis erased it; it is in our *debunked* tier.
> **Hard copy constraint:** we may NEVER sell parking as "offload it to free your mind."
> That's the debunked claim. The honest pitch is *"you choose when; it'll be here."*
> The reason chasing happens is **distrust of capture**, not mental haunting — see §5.

## 3. The ADHD mechanism — precise and non-shaming

**Claim:** ADHD brains are dopaminergically primed for *exactly* this spawning. The
wait gap isn't neutral downtime — it's a craving trigger.

**Evidence: moderate-strong on neurobiology; the AI-specific link is inference.**

- ✅ **Delay aversion** (Sonuga-Barke and successors): ADHD discounts delayed reward
  steeply; when waiting is unavoidable the brain *generates distraction specifically to
  reduce the felt experience of waiting*. Opening a new session during an agent wait is
  a textbook delay-aversion coping behavior. (Crosslinks Barkley temporal myopia,
  `science/07-adhd-and-everyone.md`.)
- ✅ **Novelty seeking:** stimulus novelty potently activates dopaminergic neurons. A
  fresh thread/tab is novelty on tap — the cheapest available hit.

→ **The reframe this licenses:** the proliferation isn't a discipline failure; it's the
predicted output of the wiring. *This* is the voice-compliant framing material — it lets
us name the mechanism warmly, blame the situation not the person, and treat the user as
a capable adult whose wiring we're working *with*. (Naming a non-shaming mechanism is
the move that survived the replication crisis: reduce the *need* for willpower.)

## 4. The wait gap is where it's won or lost

**Claim:** Agentic AI is structurally new — it *manufactures* multi-minute waits that
synchronous chat never had. How those micro-waits get filled is the whole ballgame.

**Evidence: emerging (practitioner/HCI, not academic), but convergent and specific.**

- The dominant failure mode: fill the wait with a full context switch (Slack, a new
  thread), and "by the time the agent finishes you've lost the thread of what you were
  building" — attention residue (§2), instantiated.
- The useful distinction: **context-adjacent** waiting (re-read your own prompt, sketch
  what you'll verify — keeps the thread) vs **context-loading** waiting (new tab, new
  session — fragments it).
- **notify-on-need beats polling:** the reason you keep a thread "open in your head" is
  uncertainty about when the agent needs you. A reliable return-ping lets you *fully*
  close the loop — removing the reason to spawn a filler.

## 5. Capture, don't chase — the mechanism that follows

The brain chases **because it doesn't trust capture.** So the intervention's only job:
make capture *cheaper and more trustworthy than chasing.*

- **Cheaper:** one keystroke saves the idea — including the half-typed prompt — verbatim.
- **More trustworthy:** the parked idea is visible, retrievable, and **reliably resurfaced
  at a seam** (session end / next start / an end-of-day review). The first few times it
  comes back intact, the brain learns it can let go of the chase. *Trust is built by
  return, not by claimed mental relief* (see the Zeigarnik constraint, §2).
- **Honor the signal:** ADHD idea-spawning is divergent-thinking gold. A parked idea is a
  first-class candidate for a *later* intent — it gets its day, on purpose, at a seam,
  instead of hijacking this hour.
- The behavioral spine under it is an **implementation intention** (d≈.65, our strongest
  lever — `science/01`/`02`): *when an idea pulls me mid-session, I'll park it.* The
  spawn fork is just that rule rendered at the exact cue.

## Design implications (hypotheses to test)

1. Tax the **reactive** spawn, never the **intentional** one. The Nth session isn't the
   harm; the *idle-triggered, under-specified* one is. A <1s, default-allow fork at the
   spawn seam flips reactive→intentional without killing parallelism.
2. Make the wait gap context-adjacent, not empty — give delay aversion a low-novelty,
   on-thread outlet instead of a new tab.
3. Surface open loops as a *felt signal, not a guilt metric* (show, don't scold).
4. Capture must be paired with **real retrieval** or it's a broken promise (and a guilt
   graveyard). Ship the parking lot and the resurfacing seam together or not at all.

## Caveats / honesty flags

- The MIT "cognitive debt" study is the weakest load-bearing source — frame only.
- "ADHD + agentic-AI tab proliferation" is not yet a studied finding; it's a synthesis
  of solid parts (delay aversion + attention residue + novelty seeking).
- **Never claim Zeigarnik.** Our own debunked tier forbids "park it to clear your mind."
- Don't make medical claims. This supports intentional AI work; it doesn't treat ADHD.

## To expand (Daan's backlog for this doc)

- Primary-source the delay-aversion and novelty-seeking citations to specific papers
  (currently summarized) and add them to `science/sources.md`.
- Find/commission real data on the agent wait-gap behavior — right now it's all
  practitioner blogs. This is the empirical hole.
- Work out the "close my memory" subjective need vs. the Zeigarnik debunk: people
  *report* relief from capture — what's the honest mechanism if not haunting? (Candidate:
  reduced monitoring load / trust-based disengagement. Needs a real citation.)
- The end-of-day pruning ritual as a *seam* — does a daily review measurably build the
  trust that makes capture work? Designable as our own n=1 → cohort study.
