# The winning strategy — "a learner, not a guesser"

_Plain-language explainer of the personalization spike (evidence: `FINDINGS.md`).
Written to stand on its own. This is the **what we do** and **how we build it so it
keeps learning as you use it.**_

---

## 1. The one idea to hold in your head

When you type an intent, intentful's job is **not to understand your words. It's to
learn your habits.**

"code the parser" cannot tell anyone whether you mean Xcode or VSCode — that fact
is simply *not in the sentence*. It lives in your behaviour. So the whole game is
to become a **fast learner of your private intent→tools map**, not a clever
interpreter of language.

We tested this hard (15 methods, head-to-head, on the same simulated users, then
an adversarial audit). The result:

> A language model guessing your apps can only ever reach for *"the famous app for
> this kind of task."* That's wrong for anyone with their own stack — i.e. you.
> And it never improves: its 50th guess is no better than its first. **Watching you
> is wrong at first too, but it reaches zero edits in 2–3 sessions and stays there.
> Compounding beats cleverness.**

That sentence is the strategy. Everything below is how to live it.

---

## 2. The mental model: two clocks

Every time you type an intent, you're on one of two clocks.

### Clock A — cold start (first time you've ever typed this)

No history for this intent yet, so we get one guess. The best guess is **not**
"what's the famous app for this" — it's **"what do you actually use"**, which we
read off your own machine for free:

- **Apps:** macOS already counts how many times you've launched each app
  (`kMDItemUseCount`). On your Mac it reads **VSCode 162, Xcode 14** — so we show
  VSCode. Zero sessions, zero model, and the "Xcode trap" is dead on arrival.
- **Sites:** your **browser history** already knows which sites you actually visit.
  We rank from that, not from a generic "weather → weather.com" list.

### Clock B — a repeat (you've done something like this before)

Now we have gold: **the lane you confirmed last time.** We find your nearest past
confirmed sessions by the words — "build the parser" ≈ "code the parser" ≈ "work on
the parser" — and replay that lane. This is where the magic is: by the 2nd–3rd
time, it's already right and you just hit start.

The two clocks hand off cleanly: cold start gives a decent first guess; **the
moment you correct it once, that correction becomes the answer** — and gets sharper
each repeat.

```
   you type ──► do we recognise these words?
                      │
          ┌───────────┴───────────┐
        no (cold)               yes (repeat)
          │                        │
   your most-used app        replay the lane you
   (use-count / history)     confirmed for these words
          │                        │
          └──────────┬─────────────┘
                  show lane → you start (maybe ＋/－ first)
                              │
                     write back what you confirmed  ◄── this is the learning
```

---

## 3. Where the model still earns its keep

**Not in picking apps.** The on-device LLM is a **translator, not a chooser.** It
reads only the parts where the signal really *is* in the words:

- how long — "for 45 min" → 45
- what kind of session — deep work / comms / admin / …
- exclusions — "no slack", "block youtube"

It never names an app. (Far later, an optional tiny on-device *encoder* — Apple's
`NLEmbedding`, not a generative model — can make the "nearest past session" match
~11% sharper. Nice-to-have, not the plan: plain text matching already gets ~89% of
that with zero dependencies.)

---

## 4. The three signals — all yours, all on-device

1. **Your app launch counts** (`kMDItemUseCount`) → the cold-start *app* guess.
   This is sourced from **LaunchServices, not Spotlight search** — *verified*: a
   hidden background `open` took Calculator from `null` → `1`. So it populates no
   matter how you launch (Alfred, Raycast, Dock, Finder, `open`). Two real caveats:
   ~50% of apps read `null` (but `null` ⟺ *unused*, so it's the right bias), and
   CLI tools never get a count. **Therefore don't bet on one attribute — the
   cold-start prior is an *ensemble*:** use-count + `kMDItemLastUsedDate` (recency)
   + currently-running apps + Dock/login items + recent documents. Any subset
   present sharpens the first guess; the watch-loop covers the rest.
2. **Your browser history** → the cold-start *site* guess (per ADR-0015; Chrome
   reads with no prompt, Safari needs Full Disk Access).
3. **Your confirmations** → every time you tweak the lane and hit start, that's a
   labelled training example. This is the most valuable signal, and it's what the
   watch-loop runs on. It is **launcher-independent and 100% reliable** (it's our
   own `NSWorkspace` activation tracking, `Settings.appUsage`), so it backstops any
   weakness in the cold-start signals from session 1 onward.

Nothing leaves the device. That isn't privacy theatre — it's a structural moat a
cloud competitor can't copy.

---

# How we build it so it keeps learning as you use it

There are **two learning loops**, and we design for both from day one. This is the
heart of your question.

## Loop 1 — the product learns about YOU (converges in 2–3 sessions)

Every session is a closed loop:

1. You type → we build a lane (cold-start prior, or replay of a past confirmation).
2. You glance, maybe ＋/－ one app, hit start.
3. That confirmed lane is **written back as a training example**, keyed to this
   intent.
4. Next time, that example is what we retrieve.

Three design choices make this loop *actually* learn (not just store):

- **Editing is teaching, not friction.** A ＋/－ is one tap *and it is the signal.*
  We never send you to a settings screen. The correction **is** the training label.
- **Recency-weighted.** When you switch tools (Zed → Cursor), recent confirmations
  outweigh old ones, so it adapts instead of clinging to a stale answer. (The
  research showed "last correction wins" beats "average of all history" under
  tool-switching.)
- **We learn from what you confirm, not from what was merely open.** The confirmed
  lane is clean supervision; the messy list of every app that happened to be open
  is not. This is why an explicit confirm step is an *advantage* — the experiments
  showed it makes learning completely immune to background noise.

**Good news: most of Loop 1 already exists.** `LearnedMapping` (per-intent keys),
`LearnedLookup`, and `SessionViewModel.learn` already close this loop today. We are
**not rebuilding** it. We are changing two things inside it:

- the **cold-start fill**: famous-app rules table → *your* use-count / history;
- the **repeat match**: brittle token-Dice@0.6 → recency-weighted retrieval.

## Loop 2 — WE learn about the ALGORITHM (improve the method without experimenting on you)

This is the part your question is really about: how do we keep improving *while*
you use it, without shipping half-baked changes onto you?

**The trick: a private, on-device replay log.** Every session records one tiny
tuple:

```
{ when, rawText, predictedLane, confirmedLane, whichSourceFired, timeOfDay }
```

It never leaves your Mac. But it unlocks a powerful meta-loop, because we can
(with your nod) **replay it through the exact same harness from the spike**:

- **Measure the real metric live & privately:** corrections-to-convergence. Is it
  actually hitting zero by session 3? Which intents lag?
- **Test a new algorithm offline before shipping it:** "would recency-weighting
  have saved you 14 edits last month?" — answered against *your real history*, and
  shipped only if it wins. **No live experiments on you.**
- **Give you an honest, private dashboard:** "this week, 8 of your 10 repeat
  intents needed zero edits." The product proving its value with evidence — not
  narrating it (ADR-0011).

So the build carries a **measurement spine** from day one: the same brutal metric
the research used, now running live and private. That is how the thing stays
honest *and* keeps getting better.

```
   your sessions ──► private replay log (on device, never sent)
                            │
                ┌───────────┴────────────┐
        live insight view          export → the Python harness
     "what intentful learned"      (test new methods on YOUR real
      + corrections dropping       data; ship only if it wins)
```

---

## 5. The build, in shippable rungs

Each rung is independently useful and de-risks the next.

| rung | what | why it matters |
|---|---|---|
| **1. Fix the cold start** | Replace the famous-app rules table with the **use-count prior** (your most-used installed app in the inferred category) + **browser history** for sites. | The single biggest win — stops the "why is it suggesting Xcode" moment on day one. |
| **2. Robust repeats** | Add **recency-weighted cosine retrieval** over your confirmed sessions; keep exact/fuzzy as fallback. | Makes session 2–3 feel like magic; adapts when you switch tools. |
| **3. Close & show the loop** | Every confirm writes the training example (mostly there); surface a quiet, honest **confidence** so you can tell sure-vs-guessing. Edits stay one tap. | Turns corrections into teaching; keeps it legible. |
| **4. Private replay log + insight view** | Log the tuples on-device; a small **"what intentful learned"** view (see & correct it, per ADR-0015) + a harness export. | The meta-loop: how we *and* you know it's working, and how the algorithm keeps improving on real data. |
| **5. (optional, later) Encoder upgrade** | Drop in Apple `NLEmbedding` if the repeat path needs the last ~11%. | First-party, on-device, no new dependency. Only if the replay log proves it's worth it. |

**Order of attack:** Rung 1 and Rung 4 first. Rung 1 fixes the felt experience
immediately; Rung 4 starts collecting your real data so everything after can
improve with evidence instead of belief.

---

## 6. Turning belief into fact (two cheap measurements)

The research is robust but built on a simulator. Two measurements — which fall out
of Rung 4's log automatically once you're dogfooding — settle it:

1. **Does your real `kMDItemUseCount` rank your real tool first**, across many
   apps? (The cold-start half leans on this; today we have exactly one datapoint —
   your VSCode 162 / Xcode 14.)
2. **How often do you name the tool** in the intent itself? (If you usually say
   "open Figma," even simpler word-matching wins — still no LLM.)

Both are answered by the log you're already generating just by using it. That's the
whole point of building the measurement in from the start: **the act of using it is
the act of proving and improving it.**

---

## 7. The one-line version

> **Cold start: show what you already use, not what's famous. Repeats: replay what
> you confirmed, weighted toward recent. Learn from every confirm, keep a private
> log so the method itself can keep improving on your real data — and let the model
> only translate the words it's actually good at (time, kind, exclusions).**

This inverts `AI-SHAPING.md` §4 (which put the LLM at the centre of app-picking).
The next step is to promote this to a `DECISIONS.md` ADR and rewrite AI-SHAPING
around it.
