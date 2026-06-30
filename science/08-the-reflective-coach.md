# 08 · The reflective coach (the on-device LLM)

*Daan's "where the gold perhaps is": now that strong local LLMs run on-device, should
intentful let the LLM review behavior and coach — "your sessions are consistently
running long," or "you spent 15 min on LinkedIn, was that necessary?" He's unsure he
wants this. Here's what the science says about whether and how.*

**Verdict: build it — but as an opt-in, user-initiated, *curious* weekly reflection,
NOT an interruptive in-the-moment nag.** The evidence gives a qualified green light to
reflective, autonomy-supporting coaching and a fairly clear red light to judgmental,
interruptive, surveillance-flavored coaching. The single phrase in the brief that
worries the literature most is **"was that necessary?"** — that tone sits squarely in
the zone that backfires.

---

## The evidence

**Self-monitoring changes behavior — but mainly when tied to a goal.**
The reactivity effect (Korotitsch & Nelson-Gray, 1999): monitoring a behavior tends to
change it. But the strong, quantified result is Harkin et al. (2016, *Psychological
Bulletin*): monitoring *goal progress* reliably improves goal attainment (**d = 0.40**,
~20k participants). Raw data display alone mostly raises awareness without changing
behavior (Kersten-van Dijk et al., 2017). → Reflect progress against *the user's own
intent*, not just a dashboard of numbers.

**Time it to the seams, not the middle.**
The JITAI framework (Nahum-Shani et al., 2018) formalizes delivering support at the
right moment based on the user's state and receptivity. But mid-task interruption is the
most reliably harmful thing we can do (Mark et al., 2008; `05`). And prompts habituate
fast — HeartSteps activity prompts decayed toward zero engagement by ~day 28 ("became
boring"); clinical alert-fatigue override rates run 46–96%. → Default to **silence
during focus**; speak only at breakpoints (session end, app close, weekly review). Use
prompts sparingly so they don't become wallpaper.

**Ask, don't tell — the righting reflex backfires.**
Motivational interviewing (Miller & Rollnick): confrontational/corrective coaching
provokes resistance; Miller (1993) found a confrontational style predicted *worse*
outcomes (r = .65). Eliciting the user's own "change talk" with open, curious questions
works better. → Phrase coaching as a question the user answers, never a correction the
app delivers. "Was that necessary?" → reframe to "Want to look at where the time went
this week?"

**Informational feedback helps; controlling feedback hurts — same words, opposite sign.**
Deci, Koestner & Ryan: identical feedback swings from motivating to demotivating
depending on whether it reads as *informational* ("here's what happened") or
*controlling* ("you should..."). Surveillance undermines intrinsic motivation (Plant &
Ryan, 1985), and quantifying an enjoyable activity can crowd out the motivation to do it
(Etkin, 2016). → Frame everything as information the user requested about themselves.

**Self-compassion, again.**
Shame attacks the self and increases avoidance; self-compassion increases the
motivation to improve (Breines & Chen, 2012; `06`). → Target *behaviors*, never the
*person*. "15 minutes on LinkedIn" is a behavior; "was that necessary?" makes it a
verdict on the person.

## Recommended design spec (v1)
- **Opt-in**, clearly declinable, with a one-tap off switch. On-device privacy is a real,
  rare advantage — use it to honestly defuse the surveillance objection ("this never
  leaves your Mac").
- **Flagship = a user-initiated weekly reflection**, not real-time pop-ups. Aggregated,
  on-demand, calm.
- **Reflect goal-linked patterns**, framed as open questions: *"Your sessions ran ~20
  min over most days this week — want to try a longer default, or is the overrun the
  good kind?"*
- **Curiosity, not judgment.** Affirm autonomy ("your call"), surface, don't prescribe.
- **Silent during focus.** At most, gentle at the seams.
- **Instrument it.** Track whether people keep it on; be ready to pull it if it nags.

## Caveats / honesty flags
- **The exact thing proposed — an LLM coach for focus/productivity — has essentially no
  direct efficacy evidence.** No published RCTs for LLM coaching on focus/attention/work
  habits. Everything above is extrapolated from adjacent literatures (self-monitoring,
  JITAI, MI, SDT). → Ship humble and instrumented; do not headline an "AI coach"
  efficacy promise.
- Conversational agents *can* form a working alliance (a positive signal), but LLM
  coaching is <2 years old, short-horizon, weak controls, with documented off-the-shelf
  safety failures (Moore, 2025). No long-term data.
- Habituation is the most robust adverse finding — assume any recurring prompt decays;
  design for on-demand over push.
- There's no clean head-to-head "weekly review vs. in-the-moment" trial — the
  recommendation is a convergent inference across literatures, not one study.
- Note: the JITAI framework is *theory*, not efficacy proof; and the brief's "states of
  receptivity" slightly conflates the paper's vulnerability/opportunity states with a
  separate receptivity moderator. Cite it as a design lens, not as evidence it works.
