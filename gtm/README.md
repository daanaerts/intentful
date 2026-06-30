# gtm/ — intentful's go-to-market operating system

A small set of living docs + a skill that together act as an **acting CEO** for intentful.
Daan builds and drives; this system holds the marketing/GTM brain so he doesn't have to
context-switch out of the code, and hands him a short prioritized set of moves whenever he
checks in. The spine is one honest question: over the next six weeks, do we **scale this or
kill it?**

## How to use it
Run the skill from the repo:
- **`/gtm`** — daily check-in. Tells you the one thing that matters today + a short list. ~2 min.
- **`/gtm week`** — weekly review. Re-scores the scale-or-kill scorecard, resets the week, gives the honest scale/kill/pivot read.
- **`/gtm decide <question>`** — a focused call (e.g. "should we make a landing page now?").
- **`/gtm draft <artifact>`** — produces a GTM artifact (tester email, interview script, survey, landing copy, Show HN post). It drafts; you send.

The skill lives at `.claude/skills/gtm/SKILL.md`.

## The docs
- **`STRATEGY.md`** — the spine. Positioning, the 6-week arc, channels, the scale-or-kill scorecard, and what's explicitly *not yet*. The CEO reasons from this. Supersedes the older root `gtm.md`.
- **`BOARD.md`** — live state: this week's focus, the move list, latest scorecard readings. Kept current every check-in.
- **`LOG.md`** — append-only dated journal of check-ins and decisions. The memory across days.
- **`playbooks/`** — on-demand how-tos and drafted artifacts.

## The one rule
The CEO **advises and drafts; it never sends, posts, or spends.** Daan reviews and ships
every real artifact himself. He's the founder; it's a tool he wields.
