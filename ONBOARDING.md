# ONBOARDING.md — onboarding & reinforcement, by design

> Where `SCIENCE.md` meets the screens. This is the product-design brief for how a new
> user is welcomed, taught, and *reinforced* — not a one-time wizard, but the engine
> that turns a download into a habit. Opinionated on purpose. Each call is tied to a
> science file and written in the locked voice (warm, lowercase, growth-not-streaks).

_Companion doc to `PLAN.md` (what's built) and `SCIENCE.md` (why). Drafted 2026-06-27._

---

## 0. The bet

**Onboarding is the first win, not a tutorial.** The person who just installed intentful
opened their computer "to check one thing" and lost 40 minutes a hundred times. They do
not want to read. They want to feel, once, what it's like to sit down and *not* get
pulled away. So the whole first-run philosophy is one line:

> **Teach by doing. The first session IS the onboarding.**

Three constraints fall out of the science, and they govern everything below:

1. **Minimize activation energy.** Task-initiation is the ADHD bottleneck (`science/07`).
   Every screen we add before the first win is a place to bounce. Default to *fewer
   steps, smaller asks, one-tap starts.*
2. **Earn the right to go abstract.** "What's your intent in life?" is a high-construal,
   high-effort question. Asking it cold, on screen one, is the fastest way to feel
   pretentious and overwhelming. Concrete first, meaning later (`science/01`, `science/02`).
3. **Speak at the seams, silent in the deep.** Reinforcement is dripped at natural
   breakpoints (start, drift, done, weekly) — never mid-focus (`science/08`).

---

## 1. The real timeline: a 9-week arc, not a 5-minute wizard

The single most clarifying fact for onboarding design: **a habit takes a median of ~66
days to become automatic, range 18–254** (Lally et al., `science/06`). So "onboarding"
isn't the first screen — it's the first *nine weeks*. Design a reinforcement arc, not a
welcome flow.

| Phase | Days | Job | Felt experience |
|---|---|---|---|
| **The taste** | Day 0 | One guided session → one win. | "oh — that actually worked." |
| **The loop** | Day 1–7 | Make the open→intent→focus→done loop effortless and repeatable. | "this is just how I start now." |
| **The meaning** | win 2–3 → wk 4 | Offer the bigger "why" at the 2nd–3rd win (light, skippable); deepen to a life north-star over the weeks. First real metrics surface as they accrue. | "this is connected to what I care about." |
| **The identity** | Week 5–9+ | Reflection, learned picks, "you're someone who focuses now." | "this is who I am." |

Everything below maps to a phase. The mistake to avoid is cramming meaning + metrics +
books into Day 0. You haven't earned it and they can't absorb it.

---

## 2. First run, step by step

Keep it to **four moments**. Each one is a screen we mostly already have.

**① Welcome — name the enemy, not the features (1 screen, ~10 sec)**
One warm line that makes them feel seen, then a single button. No feature tour.
- copy: *"you sit down to do one thing, and an hour disappears. intentful holds the door so that stops happening."*
- CTA: *let's try it →*
- Why: identity/empathy framing beats a feature list; lowers defensiveness (`science/06` autonomy).

**② One real micro-session — the taste (the existing A → B → Focus → Done flow)**
Don't explain the loop. Run it, tiny.
- *"what's one small thing you could do in the next 2 minutes?"* (pre-fill a gentle example: *reply to one message*).
- Skip heavy shaping on the first run — auto-pick a sensible lane, show the duration as a friendly **2 min**, and go. (Shaping depth is a Day-2+ reveal.)
- Land on the **real Focus ring**, then the **real Done screen** with confetti.
- Why: this is the aha. Goal-setting + implementation intention + a visible finish, compressed into 2 minutes they can't fail (`science/01`, `science/05`). First value in **under 3 minutes ≈ 2× retention** — the speed of the first win is itself a retention lever.

**③ Set the one decision that matters — the trigger moment**
This is the only "config" worth doing on Day 0, because it's *their* pain: what happens
when you open the computer / reach for the rabbit hole.
- Ask two things, concretely (not abstractly):
  - *"what's the thing that eats your time?"* → seeds the **always-block / kryptonite** list.
  - *"how present should intentful be?"* → **Companion (nudge) vs Gate (asks before your desktop)**, defaulting to **Companion**, intensity **gentle**.
- Why: autonomy — they author their own constraints, which is what neutralizes reactance (`science/03`). Start gentle; let them *opt up* to friction/Gate later (commitment is far more wanted when it's their idea, not ours).

**④ Set the return ritual — what happens next time you open**
Tell them, in one line, what they'll see tomorrow. Predictability = lower activation energy.
- copy: *"next time you open your mac, we'll ask one question: what are you here to do?"*
- Then get out of the way.

That's it. No books, no metrics, no dashboard. Four moments, one win.

---

## 3. The reinforcement loop (the engine)

After Day 0, reinforcement is a **repeating loop with reinforcement dripped at the seams.**
The same five screens, each carrying one small, well-timed teach:

```
  open  →  intent  →  focus  →  done  →  (drip)
   ↑                                        |
   └────────────── tomorrow ────────────────┘
```

- **open** (the trigger): the gate/companion asks *what are you here to do?* — and quietly
  shows one positive proof: *"you reclaimed 6 focused hours last week."* (informational,
  never a guilt dashboard.)
- **intent**: repeat *their own words* back on the focus screen — *"focusing on: write the
  Q3 memo."* Repetition of self-authored language is the reinforcement (`science/01`).
- **focus**: silent. The ring is the only voice (`science/05`, `science/08`).
- **drift** (friction): reframe *their* intent, warmly — *"you came here to write the memo.
  back to it, or take the 🎟️?"* The escape is sanctioned, not shameful (`science/03`, `science/06`).
- **done**: celebrate growth — reclaimed time, focused days. Never a streak that can hit zero (`science/06`).
- **drip**: at most one small nudge between sessions, at a seam (see §7 schedule).

---

## 4. Your questions, answered (the decision table)

You asked exactly the right design questions. Here's a clear POV on each — *do we, when,
and why.*

| Your question | Verdict | When | Why / the science |
|---|---|---|---|
| Prime with **"what's your intent in life?"** | **Not on Day 0.** Yes, later — optional. | Week 2–4, after a few wins | Too abstract cold = overwhelm. A value-aligned "why" sustains, but you must earn the altitude (`science/02`). |
| Recommend **books to read** | **No, not in onboarding.** | Maybe one quote later; reading list in About | A distraction app assigning homework is ironic and raises activation energy. Reinforce by doing, not assigning. |
| What happens **when they open the screen / app** | **The single most important moment.** Ask the intent; show one positive proof. | Every open | This is the "check the weather → lose an hour" trigger. Own it (`science/04` cue, `science/07` point-of-performance). |
| **Reinforce / repeat their overall intent** | **Yes — as a quiet breadcrumb, not a nag.** | Shaping + focus + drift | Repeating their *own words* primes identity; reframing their stated intent at drift is the warmest possible redirect (`science/01`, `science/06`). |
| **Show performance metrics** | **Yes — but positive, consistency-framed, at the right moment.** | Done screen + opt-in weekly | Progress principle motivates; a guilt dashboard on open demotivates. Reclaimed time + focused days, never a resettable streak (`science/06`). |
| **Let them see the screens we built** | **Show by doing, not a screenshot tour.** | The 2-min first session IS the tour | A real micro-session beats a carousel — they feel the loop instead of reading about it (`science/01`, ADHD task-initiation `science/07`). |

---

## 5. Nested intentions: how to introduce the "life intent"

This is the gold (`science/02`) — but it's a Week-2+ unlock, introduced *after* a win, and
always **bridged to the next concrete action.**

- **The trigger: win 2 or 3 — event-based, never a calendar week.** Why not "week 2":
  productivity apps keep only ~7% of users to Day 7 and ~4% to Day 30, and ~25% never
  return after a single use — so a lever gated to *week 2* reaches only the survivors; it
  can't *prevent* churn. Event-based self-paces to engaged users, and wins are cheap, so
  "win 2–3" is usually still Day 0–1 for someone engaged. Returning for a 2nd/3rd session
  is itself a signal of intent, which makes the ask *earned and proportionate* rather than
  premature — and having done it a few times, they're starting to see themselves as
  "someone who focuses," so a why *locks that nascent identity in* (self-perception).
  - **Win 1 = seed only.** No input-ask after one 2-minute task (disproportionate, a
    little ick). Celebrate cleanly; at most foreshadow — *"these can add up to something —
    more soon."* Win 1's whole job is a fast, joyful win that earns session 2.
  - **Win 2–3 = the offer.** *"nice — want these sessions to add up to something?"* → tap
    to set a season's focus (the smallest real rung), or dismiss.
  - **Survivors (a week or two in) = deepen.** Offer the full life north-star, opt-in only.
  *Guardrail: celebrate first, offer second; never gate progress on it.*
- **The ladder** (if they say yes): one light hierarchy — a **season's focus** ("become a
  better writer this quarter") and, only if they want, a **life north star**. Don't force
  all five levels (life/year/quarter/month/week); offer one rung and let them add.
- **The reinforcement**: a faint breadcrumb on the shaping screen — *"this session →
  your Q3 focus."* Visible while *planning*, gone while *working* (mid-task purpose
  disrupts flow, `science/02`).
- **The honesty**: this exact mechanic is a hypothesis, not proven — ship it as an
  optional layer and watch whether people who set a north star retain better. A/B, don't
  assume.

**Guardrail:** the user authors the hierarchy; the app never grades it. The moment it
feels like an imposed OKR cascade, it kills the motivation it was meant to fuel.

---

## 6. Metrics & progress: what, when, how

The framing rule: **information the user asked for about themselves — never a verdict.**

- **What to show:** reclaimed time, distinct focused days, "X of the last 7," sessions
  completed, lanes you returned to after a 🎟️. All additive, all positive.
- **What never to show:** a streak that resets to zero, a red "you failed," time-wasted
  tallies, comparisons to other users.
- **When:**
  - *On open* — one quiet proof line, max. (*"6 focused hours last week."*)
  - *On done* — the celebration moment; this is where metrics belong.
  - *Weekly* — an **opt-in** reflection (the calm home for patterns and the LLM coach,
    `science/08`). Curious, never interruptive.
  - *Never mid-focus.*
- **Day-0 caveat:** there are no metrics yet on first run — don't show an empty
  dashboard. Instead, set the expectation: *"this is day one. come back tomorrow and
  you'll start seeing your focused time add up."* (Anticipation > emptiness.)

---

## 7. The drip — a first-14-day reinforcement schedule

One small, well-timed touch at a time. Each is a seam, never an interruption. All
skippable; all warm.

| When | Touch | Voice |
|---|---|---|
| Day 0, after first done | confetti + the one decision (§2③); seed only — maybe foreshadow the "why" | *"you did it. that's the whole idea."* |
| Day 1, on open | the return ritual fires for real | *"what are you here to do?"* |
| Session 2–3 (often Day 0–1) | the real, skippable offer to add a "why" (§5) | *"want these to add up to something?"* |
| Day 2, on shaping | reveal: you can shape your lane (apps/sites) | *"want to pick the tools for this one?"* |
| Day 3, after a drift+return | name the win | *"you felt the pull and came back. that's the skill."* |
| Day 4, after a 🎟️ | normalize the escape | *"taking the card is allowed. it's data, not failure."* |
| Day 5, on done | first "reclaimed time" total appears | *"3 focused hours this week. that's real."* |
| ~Day 7 | offer intensity opt-up (gentle → friction) | *"ready for a firmer pause when you drift?"* |
| ~Day 10 | deepen the "why" — offer the full north-star (§5) | *"ready to name the bigger picture these ladder up to?"* |
| ~Day 14 | first opt-in weekly reflection | *"want to look back at your week together?"* |

Principle: **each new capability is revealed only once the previous one is a habit.**
Progressive disclosure keeps activation energy near zero and lets competence build
(`science/06` competence/autonomy).

---

## 8. Anti-patterns (what would betray the science)

- **A wall of onboarding text or a long wizard.** Every screen before the first win is a
  bounce point. (`science/07`)
- **Asking the big "life intent" question cold.** Overwhelm before any trust. (`science/02`)
- **A reading list / "do homework" on Day 0.** A distraction app creating a distraction.
- **A dashboard on open.** Opening to your stats = opening to judgment. Proof line, not panel.
- **A streak counter.** Manufactures the exact failure spiral self-compassion prevents. (`science/06`)
- **The coach speaking mid-session, or "was that necessary?"** The tone the evidence says
  backfires. (`science/08`)
- **Defaulting to Gate / hard-block.** Start gentle; let them opt up. Imposed restriction
  breeds reactance and uninstalls. (`science/03`)
- **"Save your willpower" framing anywhere.** Didn't replicate; not our story. (`science/03`)

---

## 9. Open questions worth testing

- **First-session task:** a real 2-min task vs. a guided "just sit" — which produces the
  stronger aha?
- **Does the nested "why" actually lift retention?** Cohort with a north star vs. without.
- **Companion → Gate conversion:** what % opt up, and does opting up predict retention?
- **Does a forgiving "never miss twice" signal match a streak on engagement** without the
  collapse? (The `science/06` A/B.)
- **Coach: weekly-only vs. weekly + rare seam nudges** — where's the line before it nags?
- **Proof line on open:** does showing reclaimed time on open help or subtly pressure?

---

## 10 · The moment of Zen — and "empty by default"

*The culminating vision. The deepest expression of "clear the space" isn't a per-session
cleanup — it's the computer's **resting state**. You open your mac and it's calm and
blank. Nothing clamors. You build up only what this intent needs, then it dissolves
again. A moment of Zen, on every open.*

### Why the science loves this
- **Maximal cue-removal.** A blank slate is the strongest possible version of "out of
  sight, out of mind" — there's no icon, feed, or badge left to trigger the automatic
  reach (`science/04`).
- **It flips the default.** Defaults are sticky; today the desktop's default is
  *everything open*, so focus is the effortful choice. Make *empty* the default and the
  work inverts — opening a distraction now costs a deliberate act, while your intended
  tool opens freely. Friction pointed in exactly the right direction (`science/03`,`04`).
- **Every open is a fresh start.** The fresh-start effect (Dai, Milkman & Riis, 2014):
  a clean slate opens a new "mental accounting period" that files this morning's mess
  under *yesterday* and lifts aspirational behavior. The clearing isn't tidying — it's a
  motivational reset (`science/04`).
- **The calm pause has teeth.** A brief, calm beat before action is the *one sec* result
  (`science/03`) — the "Zen" framing and the friction pause are the same mechanism wearing
  a nicer outfit.
- *Honesty flag:* the famous "rituals reduce anxiety / boost performance" study was
  **retracted** — so we lean on fresh-start + cue-removal + defaults, not on a ritual claim.

### Is it too big a blocker? Only if we force it.
This is the real product tension, and the answer is the same pattern as the rest of
intentful: **invite, never impose.**
- **Forced on everyone, at install → too big.** It spikes activation energy, triggers
  reactance, and creates data-loss anxiety on the worst possible day (first impression).
  That betrays the onboarding anti-patterns in §8. Do not do this.
- **Invited, and offered as a chosen default → excellent and well-supported.**
  Self-chosen restriction doesn't provoke reactance (`science/03`); it reads as a gift,
  not a cage.

So "empty by default" is the **top rung of the control ladder** — *Companion → Gate →
Empty by default* — that a user climbs *toward*, not the setting they're dropped into.
On Day 0 it's an aspirational glimpse ("imagine opening to a clean, calm slate"); it
becomes real only when they opt in.

### It lives or dies on the personal always-allow set
Empty-by-default leans entirely on *what gets to stay*. And that's **deeply personal** —
the app's job is not to judge what's allowed, but to make per-person curation effortless
(and, later, to *suggest* it from observed behavior, `science/08`):
> Spotify is focus-fuel for one person and a podcast rabbit-hole for another. Same app,
> opposite role. The allow-list has to be the user's, not ours.

So onboarding into this mode asks one warm question instead of imposing a policy:
*"who are your always-welcome companions — the tools that only ever help you focus?"*

### Worked example — Daan's dogfood config (the primary user)
The setup intentful's first user actually wants, captured as the reference implementation:
- **Default state: empty.** Every time the mac opens → blank slate + the calm gate
  (*"what are you here to do?"*). Nothing else launches.
- **Always-welcome companions (always-allow):** background/utility tools, the dictation
  tool (**Wispr Flow** — a pure focus aid for him), and **Spotify** (never a trap *for
  him*; always a focus addition).
- **Everything else waits behind intent** — opened deliberately when the session needs
  it, then it recedes again.
- The point: he doesn't *close* distractions anymore; they simply never open unless he
  means them to.

### How it's built (depends on existing primitives)
"Empty by default" is essentially **Gate mode + auto-suspend-everything + a curated
always-allow**, fired at login:
- Reuses what exists: Gate, auto-close = *hide* (reversible, no data loss, never
  force-quit — keep that promise here too), and the standing allow/suspend/block rules.
- New dependency: the **launch-at-login startup gate** — a dangerous-tier item
  (`PLAN.md` 🔒 / `ENFORCEMENT.md`), so it's built and tested in the VM with the panic
  switch before it ever runs on the host.

### Microcopy candidates (locked voice)
- The invitation (Day 0, aspirational): *"what if your mac opened calm and empty — and you only let in what you came for?"*
- The opt-in: *"want your computer to start from a blank slate, every time?"*
- The Zen open (in-mode): *"clean slate. what are you here to do?"* (fresh-start framing.)
- Reassurance: *"nothing's lost — your other apps are just resting until you call them."*
- Setting up companions: *"who's always welcome? the tools that only ever help you focus."*

**Net:** a beautiful, opt-in idea that is the emotional heart of the product — *as long
as it's a door we hold open, never a wall we put up.*

---

*Bottom line: don't onboard the app — onboard the* **behavior.** *One win on Day 0, an
effortless loop in week 1, meaning in week 2–4, identity by week 9. Reinforce by
repeating their own words back to them, celebrating growth, and staying quiet when they're
finally focused — and, for those who want it, let the whole machine open to a calm, blank
slate.*
