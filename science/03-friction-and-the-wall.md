# 03 · Friction, and the wall

*What happens when you reach for something outside your intent. intentful makes the
intensity a dial the user sets: **gentle reminder → friction (a warm timed pause) →
hard block (a wall)**, plus a standing "always block" list for known rabbit-holes. The
science strongly favors the middle for most people — and validates the wall as an
opt-in commitment device for the few who choose it.*

**Backs:** the "When you veer off-path" setting; the 30s / 90s pause timings; the
always-allow / suspend / block standing rules; Companion vs Gate.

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

## The dial, mapped to evidence
- **Gentle reminder** — lowest reactance, lowest friction; good default for low-risk drift.
- **Friction (warm pause, 30s standard / 90s rabbit-hole)** — the *one sec* sweet spot. The recommended default for most users and most apps. Pair with a prominent escape.
- **Hard block (the wall)** — opt-in, framed as *you binding your own future self*, ideally not trivially flippable mid-session. Best reserved for the user's explicitly-designated rabbit-holes.

## In-app nudge copy (candidates)
- On the friction screen: a calm line + a big **"Close it, back to ___"** button (escape is the hero), and a quiet "open anyway" beneath.
- For hard block: *"You asked this one to stay shut this session."* (self-authored, not scolding.)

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
