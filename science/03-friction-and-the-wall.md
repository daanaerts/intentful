# 03 · Friction, and the wall

*What happens when you reach for something outside your intent. **As of ADR-0017 this is
no longer a user dial** — it's three deterministic zones by list-membership: **open**
(your always-open + the session's apps) → **one breath** (everything else off-lane: an
~8s pause, then it opens) → **wall** (the apps/sites on your **block list**: shut for the
whole session). The science below is what drove that shape: a short escapable pause is
the most evidence-backed mechanism for the gray middle, and the wall is validated **as a
self-chosen commitment device** — which is exactly what a self-built block list is.*

**Backs:** the three-zone `decide()` (ADR-0017); the **8s** one-breath timing (the *one
sec* breath, not the retired 30/90s adages); the two curated standing lists (always
allowed / block list); Companion vs Gate.

---

## The evidence

**A brief pause + an easy escape cuts compulsive opens — this is the load-bearing study.**
The *one sec* app inserts a short friction pause (a breath) before a chosen app opens.
In a PNAS field + preregistered study (Grüning, Riedel & Lorenz-Spreen, 2023, *PNAS*
120(8):e2213114120, N=280 + N=500):
- on **36%** of attempts, users closed the app again after the pause;
- over six weeks, users *attempted* to open target apps **37%** less;
- combined, actual opens fell **~57%**.

**The critical nuance for our build:** when the team dismantled the intervention, the
**dismiss/escape option did the most work**, the **time-delay also worked**, but the
**persuasive "reflect on this" message did not** add much on its own. → Make the
*"not now, close it"* affordance the hero of the friction screen. Don't lean on
clever copy during the pause.

**Small effort costs reliably shift behavior (self-chosen "sludge").**
Choice architecture (Thaler & Sunstein, *Nudge*): trivial changes in required effort
move behavior. Thaler's own "Nudge, not sludge" (2018, *Science*) names friction that
*blocks your own interest* as sludge — intentful is the inverse: **sludge you install
against your own impulses.** Hofmann et al. (2012, *JPSP*; 7,827 desire reports) found
media and work desires produced the *most* self-control failures — exactly the
category we target.

**Removing the cue beats resisting it.**
See `04-clearing-the-space.md`. The cheapest friction is the impulse that never fires
because the icon isn't on screen.

**The wall works — as a self-imposed commitment device.**
Ariely & Wertenbroch (2002, *Psychological Science*): people will bind their future
selves with deadlines, and it helps. Commitment-device research (Beshears et al.;
Bryan, Karlan & Nelson, 2010) shows pre-committed restrictions change behavior for
those who adopt them. This is the honest case *for* the hard-block tier and the
always-block list — **when the user chooses it for themselves.**

## The three zones, mapped to evidence (ADR-0017 — fixed behavior, not a dial)
- **open** — your always-open list + the session's apps. No friction; the right thing is the easy thing.
- **one breath (~8s, then it opens)** — the gray middle: anything off-lane you didn't forbid. This is the *one sec* sweet spot — a **short** breath, which is what the study actually used (the old 30/90s were adages, not findings). The **escape is the hero**, the time-delay does real work, the reflective line is incidental (see the dismantling below).
- **wall (block list — shut for the session)** — the hard block, **but only ever for the list the user built themselves.** Framed as *you binding your own future self* (Ariely 2002); un-flippable mid-break, so it actually commits. This is the evidence-endorsed use of the wall — *self-chosen* restriction reads completely differently from imposed restriction (reactance, below). Why a fixed wall and not a dial: **autonomy lives in which apps you put on the block list, not in tuning friction seconds** — and list-authorship is the self-chosen property that neutralizes reactance (so the *word* "block" is fine; what matters is that the user authored the list).

## In-app nudge copy (candidates)
- One-breath screen: the **hero is the escape** — a big **"← back to {intent}"**; the **"open anyway" button breathes while disabled** for the 8s, then enables (the time-delay made visible); a quiet **"is this part of {intent}?"** subtitle (never the hero).
- The wall: *"you asked to keep this shut."* — self-authored, present, no shame. **Name the list "block list"** (plain, honest, matches how people think) — but keep the *in-the-moment* wall copy warm like this, never a punitive red "BLOCKED". Never recovery/addict framing ("done with these"/"quit") — that centers the craving, not the capable adult curating their tools. ("blacklist" stays out — jargon.)

## Caveats / honesty flags
- **Reactance is real.** A *threatened freedom* makes the forbidden thing more
  desirable (Brehm, 1966). Warning labels from authorities *increased* attraction to
  restricted content (Bushman & Stack, 1996). The defense: the restriction is
  **self-chosen** — restriction the self imposes reads completely differently from
  restriction imposed by an authority. This single design choice (user sets the
  intensity) neutralizes most backfire risk.
- **The circumvention arms race.** Reviews of real digital self-control tools (Lyngs et
  al., 2019/2020, CHI) show rigid blockers get disabled or worked around; many tools
  instead just *hide* content. Default to escapable friction, not walls.
- **Commitment demand is fragile.** Demand for binding commitment dropped from >50% to
  ~9% once it cost even $0.25 (Augenblick et al., 2015), and over-commitment can hurt
  (John, 2018). So: wall stays opt-in and never the default.
- **Ego depletion — do NOT build on "save your willpower."** The resource model failed
  a 23-lab preregistered replication (Hagger et al., 2016, *Perspectives on
  Psychological Science*; N≈2,141). The defensible, surviving consensus is
  *environment design beats willpower* — which is exactly what friction + clearing do.
  Fair caveat: depletion may exist as a motivation/attention shift rather than a fuel
  tank; either way it's too shaky to anchor a product on.
- **The general "nudges work" literature is contested** (Mertens et al. 2022 vs. Maier
  et al. 2022 on publication bias). Friction-as-effort-cost (our specific mechanism) is
  better supported than nudging-in-general — claim the specific, not the broad.
