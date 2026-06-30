# SCIENCE.md — the behavioral spine of intentful

> This is the *why* behind every nudge intentful makes. It is the source of the
> in-app coaching copy, the design rationale we defend feature decisions with, the
> evidence we can stand behind publicly, and a reading map for going deeper.
>
> **Rule of thumb:** one small, well-timed, evidence-backed nudge beats a paragraph.
> Coaching shows up *in the moment* — a hint under the intent field, a line on the
> shaping screen — never a wall of text. The app shouldn't just *gate* attention;
> it should *teach* it, gently, and then get out of the way.

_Last rebuilt: 2026-06-27, from five cited research streams. Every load-bearing
number was checked against a primary source. Contested claims are flagged, not hidden._

---

## 0. North star

intentful is a **companion that builds the skill of intention**, not just a blocker.
Every screen should leave the user a little more capable of focusing on their own.
The acute user is the ADHD / executive-function brain — but the design helps
**everyone**, because the modern attention environment overwhelms typical
self-regulation too (see `science/07-adhd-and-everyone.md`). ADHD is the case that
*proves* the design; it is not the only case it serves.

The one sentence that survived the replication crisis and anchors the whole product:

> **Design to reduce the *need* for willpower — don't ask users to spend more of it.**

Remove the cue, add the speed bump, narrow the choices, let people bind their own
future self. Willpower-as-a-fuel-tank is not reliable enough to build on
(`science/03-friction-and-the-wall.md`, §ego depletion).

---

## 1. The seven principles → where each lives

| # | Principle | Backs which part of intentful | File |
|---|---|---|---|
| 1 | **Name the action, define "done."** Specific, concrete, self-authored intents beat vague ones. | The intent sentence; the coaching under it | `science/01-phrasing-the-intent.md` |
| 2 | **Nest the intent.** A session means more when it ladders up to a larger "why" — *if* shown at the right moment. | Broader life/quarter/week intentions (proposed) | `science/02-nested-intentions.md` |
| 3 | **Friction by zone, not a dial (ADR-0017).** A short escapable breath for the gray middle; a self-chosen wall for what's on your *block list*. Autonomy lives in the lists, not a slider. | The three zones in `decide()`; the 8s one-breath; the "block list" wall | `science/03-friction-and-the-wall.md` |
| 4 | **Clear the cue.** Out of sight genuinely lowers the automatic reach; fewer tools = less attention residue. | "Clear the space"; suspend/hide; one-intent framing | `science/04-clearing-the-space.md` |
| 5 | **Externalize time, then rest.** A chosen, visible timebox offloads time-keeping; real breaks restore. | The ring, the capsule, the 45/15 default, the taper, "take 15" | `science/05-time-breaks-and-flow.md` |
| 6 | **Consistency, not a losable streak.** Self-compassion + autonomy sustain a habit; shame and broken streaks collapse it. | No-streak design; "reclaimed time"; warm copy; the break | `science/06-consistency-not-streaks.md` |
| 7 | **Scaffold the executive function.** Externalized intention, time, and cues are a prosthesis for weak self-regulation — which everyone now has, to a degree. | The whole concept; the ADHD-first lens | `science/07-adhd-and-everyone.md` |

Plus the two exploratory pieces the founder asked for:

- **`science/08-the-reflective-coach.md`** — should the on-device LLM review behavior
  and coach? Verdict: yes, but as an *opt-in, user-initiated, curious* weekly
  reflection — **not** an interruptive "was that necessary?" nag. The phrasing matters
  enormously; the science is fairly clear on what backfires.
- **`science/09-coaching-moments.md`** — the map: every screen and moment → the exact
  nudge, the citation behind it, and the caveat. **This is the file that becomes copy.**

Reference: `science/books.md` (3–5 book recs) · `science/sources.md` (master bibliography).

---

## 2. The honesty ledger

Credibility comes from knowing where the floor is solid and where it's a hypothesis.
If we ever make a public claim, it should sit in the top tier.

**Solid — replicated, safe to build and market on**
- Specific, challenging, self-set goals beat "do your best" (Locke & Latham, ~1,000 studies).
- Implementation intentions ("when X, I'll do Y") work (Gollwitzer & Sheeran 2006, **d=.65**, 94 studies, >8,000 people).
- A brief friction pause + easy escape cuts compulsive app opens (one sec, PNAS 2023: ~**57%** less use).
- Disrupting the cue / removing it from sight reduces the automatic reach (Wood; Liu et al. 2023).
- A clean slate / fresh start reframes a session and lifts aspirational behavior (Dai, Milkman & Riis 2014).
- Task-switching leaves residue and costs time (Leroy 2009; Rubinstein, Meyer & Evans 2001).
- Controlling/coercive structures undermine motivation; autonomy support sustains it (Deci & Ryan, SDT).
- Self-compassion *increases* recovery and motivation after a lapse; shame increases avoidance (Breines & Chen 2012; Sirois 2014).
- Unaided screen attention now fragments at ~**40–47 seconds** (Gloria Mark).
- ADHD involves real time-discounting / time-reproduction deficits; externalizing time is the textbook response (Barkley).

**Qualified — real but conditional; hedge it**
- Breaks reliably lift vigor/lower fatigue (d≈.35); the *performance* gain is conditional on break length & task (Albulescu et al. 2022).
- Connecting a task to a higher "why" can boost persistence (Grant 2008) — but too-abstract or conflicting goals *demotivate*. Nest, but bridge to the next concrete action.
- Hard blocks work as **opt-in self-commitment** (Ariely 2002) but provoke reactance/circumvention when rigid or imposed (Brehm; Lyngs et al.).
- Self-monitoring changes behavior mainly when it's tied to a **goal** (Harkin et al. 2016, d=.40), not from raw data display alone.

**Contested / lore — do NOT lean on these**
- **Ego depletion** ("willpower is a finite fuel") — failed a 23-lab replication (Hagger et al. 2016). Design around it, don't cite it.
- **Zeigarnik "open loops haunt memory"** — a 2025 meta-analysis found ~no effect. Don't claim it.
- **Present-perfect "I have written it" framing** — no supporting evidence; the closest work (Oettingen) suggests savoring a done-fantasy *backfires*. Define "done" as a checkable criterion instead.
- **Verb-first phrasing** as a rule — folklore. The real lever is *concreteness*, not grammar.
- **Pomodoro 25/5** as an optimal ratio, the **90-minute ultradian** work cycle, and **Parkinson's Law** — adages, not findings. Default to a bounded timebox for other reasons; don't sell the specific numbers as science.
- **"21 days to a habit"** — myth. The real figure is a *median* of ~66 days with an 18–254 range (Lally et al. 2010).
- **LLM coaching for focus** — essentially no direct efficacy evidence yet. Ship it humble and instrumented (`08-the-reflective-coach.md`).

---

## 3. Design-principles card (the one-screen version)

- **Make the right thing the easy thing.** Never "save your willpower" — remove the need for it.
- **Ask, don't tell.** Curiosity over correction; the user generates the conclusion.
- **The user is in charge.** Every restriction is one they chose; autonomy is the antidote to reactance.
- **Be silent during focus.** Interruption is the most reliably harmful thing we can do mid-task. Speak at the seams (start, drift, break, end).
- **Warm, never ashamed.** A lapse is data, not a verdict. The break is sanctioned, not a failure.
- **Show progress, not pressure.** Reclaimed time and focused days, never a counter that can hit zero.
- **One nudge, well-timed.** If it needs a paragraph, it's in the wrong place.

---

*How to use this folder: when writing any in-app string, find the moment in
`09-coaching-moments.md`, follow it to the topic file for the evidence and caveat, and
keep the copy inside what the evidence actually supports. When defending a feature,
cite the topic file. When writing public/marketing copy, stay in the "Solid" tier above.*
