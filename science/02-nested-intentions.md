# 02 · Nested intentions — "why am I doing this?"

*Daan's bonus question, and probably real gold: should the app let people set broader
intentions (life / year / quarter / month / week) that a session's intent "locks
into," so daily focus connects to a higher purpose?*

**Backs:** a proposed feature — a small hierarchy of standing intentions that the
session intent can optionally ladder up to.

**Short answer: nest, but always bridge.** Connecting a session to a personal "why"
can genuinely deepen commitment — but the failure modes are real and well-documented,
so the *moment* and *framing* matter more than the feature itself.

---

## The evidence

**Goals live in hierarchies, and the "why" is the level above.**
Goal-systems theory (Kruglanski et al., 2002) models goals as a network: a concrete
action serves a sub-goal, which serves a superordinate goal ("why"). Asking "why"
moves *up* the hierarchy (more abstract, more meaningful); asking "how" moves *down*
(more concrete, more actionable). This is the structural basis for letting a session
intent point at a quarter/year/life intent.

**Self-concordance: goals that fit your values persist.**
Goals pursued for autonomous, value-aligned reasons get sustained effort and yield
more wellbeing than goals pursued out of pressure or guilt (Sheldon & Elliot's
self-concordance model, 1999; consistent with Self-Determination Theory). Letting a
user connect a session to *their own* higher intention is exactly the mechanism that
makes a goal self-concordant rather than imposed.

**A vivid, personal purpose boosts persistence — the standout study.**
Grant (2008) had fundraising callers briefly connect with a beneficiary of their work;
contact with the "why" significantly raised persistence and performance versus
controls. The lesson: a concrete, felt connection to purpose moves behavior more than
an abstract mission statement.

**Construal level: "why" is motivating at the right distance.**
Trope & Liberman (2010): higher-level "why" framing aids commitment and value, while
lower-level "how" framing aids execution. The two serve different moments — purpose for
*choosing and committing*, concreteness for *starting and doing*.

## How this should work in intentful
- **Show the "why" while planning; foreground the next concrete action while starting.**
  This was flagged independently by two research streams. Reflecting on lofty purpose
  *mid-session* can disrupt the cued automaticity that implementation intentions rely
  on. So: a quiet line on the shaping screen ("this session → your Q3 goal → 'become a
  better writer'"), but the focus screen stays about the concrete chunk.
- Keep it **optional and lightweight** — a chosen link, not a mandatory cascade.
- Use it to resolve conflict, not create it: if today's intent doesn't serve any
  standing intention, that's useful signal for the user — surfaced with curiosity, not
  judgment (see `08-the-reflective-coach.md`).

## In-app nudge copy (candidates)
- On shaping: *"This ladders up to: __ "* (a faint, optional breadcrumb).
- Weekly: *"Most of your focused time this week went to __. Is that where you wanted it?"*
- Setup of a higher intention: *"Why does this matter to you?"* (self-concordance prompt).

## Caveats / honesty flags
- **The specific mechanic (daily intent locking into stored life/year/quarter
  intentions) is NOT directly tested.** It's a strong, theory-aligned hypothesis built
  from adjacent evidence — an A/B test, not a validated effect. Say so internally.
- **Too-abstract goals demotivate.** A purely lofty "why" with no concrete next step
  reduces action. Always pair purpose with the proximal sub-goal.
- **OKR-style cascades can feel coercive.** When higher goals are imposed or
  performance-tracked, they crowd out intrinsic motivation (SDT). Keep nesting
  autonomy-supportive — the user authors the hierarchy; the app never grades it.
- **Conflicting higher goals make people ruminate more but act less** (Gray et al.,
  2017, r ≈ 0.34). Surfacing conflict can paralyze; handle gently.
- **Don't dilute.** Tagging one session to many higher goals weakens each link
  (Kruglanski's dilution principle). Prefer one clear "why" per intent.
