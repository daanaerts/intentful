# Personalization spike — is there a job for the LLM in app-selection?

_Spike, 2026-06-30. Scratchpad, not yet an ADR. Code: this folder (`sim.py`,
`methods.py`, `harness.py`, `sweep.py`, `sites.py`) — pure Python stdlib, fully
reproducible, runs in seconds. Reproduce the headline with
`python3 harness.py --people 150 --sessions 60`._

## The reframe

The old `AI-SHAPING.md` frames the lane-builder as an NLP problem with the LLM at
the centre (extend `IntentUnderstanding` with category tags, §4). Daan's reframe:
**the hard part isn't understanding the words, it's that the right app-pick is
unknowable from the words or `/Applications`.** "code the parser" → Xcode looks
right and is dead wrong; the real stack is Claude Code (CLI) + VSCode. No prompt
tuning on Apple's model recovers that, because **the signal isn't in the sentence
or the installed-apps list — it's in the person's behaviour over time.**

So this is a **cold-start personalization problem, not an NLP problem.** The
success metric is brutal and behavioural, not accuracy-on-a-label:

- **corrections-to-convergence (CtC):** how many sightings until a repeat intent
  needs *zero* edits, and stays zero.
- **cumulative corrections:** total lane edits the user makes over the whole
  stream — the real friction integral.
- **S2-zero:** of intents seen ≥2×, the fraction whose *2nd* sighting needed zero
  edits (the "magic on session 2" claim).
- **cold:** mean corrections on the first-ever sighting (the prior's only job).
- and the killer question: **does any AI approach beat a dumb "what you opened
  last time for similar words" baseline?**

## How the result is kept honest (read before trusting it)

A simulator can trivially "prove" whatever its author wants. Guards:

1. **The FM prior is a *fair, non-peeking algorithm*, not a strawman.** It reads
   the words, infers a category, and reaches for an installed app in it. Two
   versions are raced: `FMPriorOnly` (macOS-famous app) and — after the audit —
   `FMWorldKnow`, which knows the true **population-modal** tool (what most people
   actually use, the strongest fair model of LLM world-knowledge). Errors are not
   stipulated — they *emerge* because some people use idiosyncratic tools; the
   idiosyncrasy fraction is a **swept parameter** (`obvious_frac`), and when the
   user's tool *is* the common one the FM gets full credit.
2. **The shipped system (S1–S3) is one of the competitors** (`CurrentSystem`):
   rules base + per-kind + per-intent exact/fuzzy overlay, learning as a diff vs
   the base, keyed on the duration-stripped summary — faithful to
   `LearnedLookup.swift` (13-stopword normalize, token-set Sørensen–Dice τ=0.6).
3. **Every claim is swept** across six axes and five seeds; we report where the
   advantage *shrinks* (it does) and the one regime where the generative FM gets
   competitive (it *ties* at extreme novelty; it never wins).
4. **An independent 5-critic adversarial audit** (see end) re-ran the code trying
   to break the conclusion — and overturned one overclaim, corrected below.

## Headline (150 people × 60 sessions, default config)

`cum` normalized to the dumb baseline = 1.00 (lower better). `cold` = mean
corrections on first sighting. `S2-zero` higher better. `CtC med` = median
sighting where a repeat intent stops needing edits (99 = never).

_Numbers below are the audit-corrected run (collisions active; FM modeled fairly
with population world-knowledge, not macOS fame; realistic non-oracle embedder
included). 150 people × 60 sessions._

| method | cum (×base) | cold | S2-zero | CtC med | steady | model? |
|---|---|---|---|---|---|---|
| Oracle (ceiling) | 0.00 | 0.00 | 1.00 | 1 | 0.00 | — |
| GlobalTop / MostRecent (floors) | 2.15 / 2.45 | 3.4 / 3.3 | 0.06 / 0.16 | 99 | 1.7 / 2.4 | no |
| **LastTime~Words (the dumb baseline)** | **1.00** | 2.66 | 0.45 | 5 | 0.33 | no |
| CurrentSystem (shipped S1–S3) | 1.58 | 3.43 | 0.32 | 99 | 0.99 | no¹ |
| FMPriorOnly (fame-ordered) | 0.88 | 2.19 | 0.49 | 5 | 0.36 | **gen-LLM** |
| FMWorldKnow (fair: population-modal) | 0.81 | 1.99 | 0.46 | 5 | 0.33 | **gen-LLM** |
| UsagePriorOnly (Spotlight use-count) | 0.75 | 1.99 | 0.55 | 4 | 0.28 | no |
| Behavioral (freq×recency×ToD) | 0.87 | 2.83 | 0.67 | 3 | 0.17 | no |
| LexRetrieval (cosine kNN) | 0.72 | 2.76 | 0.73 | 2 | 0.05 | no |
| Behavioral+FM (FM cold-start crutch) | 0.83 | 2.68 | 0.67 | 3 | 0.17 | gen-LLM |
| **Lex+Use (champion, zero-dep)** | **0.56** | 2.00 | 0.71 | **2** | 0.06 | no |
| RealEmbed+Use (realistic encoder) | 0.50 | 1.97 | 0.80 | 2 | 0.01 | encoder² |
| SemOracle\* (perfect embedder, no cold prior) | 0.66 | 2.76 | 0.82 | 2 | 0.00 | — |
| SemOracle+Use (perfect embedder + prior) | 0.49 | 2.00 | 0.82 | 2 | 0.00 | — |

¹ shipped system is rules-only; the LLM only feeds it kind/minutes today.
² an **encoder** (Apple `NLEmbedding`, first-party, no third-party dep) — *not* a
generative LLM picking apps. It only retrieves the user's own confirmed history.

**The corrected embedding claim (an audit caught my overclaim).** Holding the
cold-start prior fixed (all three `cold` ≈ 2.0), a *realistic* on-device encoder
(`RealEmbed+Use`, 0.50) beats free char-ngram+token lexical retrieval (`Lex+Use`,
0.56) by **~11%, entirely on repeat-recognition** (S2-zero 0.80 vs 0.71; CtC
convergence 833 vs 715 intents) and **0% at cold start** (1.97 vs 2.00). It nearly
reaches the perfect-embedder ceiling (`SemOracle+Use`, 0.49). Why: token-set
Dice/cosine structurally cannot merge `{code,parser}` vs `{build,parser}` (=0.5),
but an encoder maps the paraphrases together. So a small on-device encoder is a
**real but optional repeat-matching booster** — lexical already ships ~89% of it
with zero dependencies. My earlier "no-LLM Lex+Use *beats* a perfect embedder"
line was an artifact of giving the cold prior only to the lexical method; matched
fairly, the encoder wins the repeat path. Corrected.

**What it says, in order of importance:**

1. **No generative LLM belongs in the app-pick.** Both the fame-ordered FM (0.88)
   and the *fairly-modeled* FM that knows the true population-modal tool
   (`FMWorldKnow`, 0.81) lose to every behavioral/retrieval method. Generative
   models cannot pick your idiosyncratic stack — and forcing them to guess more
   apps makes them *worse* (a top-2-famous variant scores 0.92). This is the
   robust core: the generative FM is dominated at app-selection.
2. **The dumb baseline beats the shipped S1–S3 system** (1.00 vs 1.58). *The
   rules base table actively hurts:* on a cold start it confidently shows
   famous-but-wrong apps (cold 3.43), which the user then removes; just replaying
   "what you confirmed last time for these words" is better. **The base table is a
   cold-start liability for idiosyncratic users.**
3. **At cold start, a free metadata read ties the best-possible prompt.** A
   perfectly world-informed FM (`FMWorldKnow` cold 1.99) and reading
   `kMDItemUseCount` (`UsagePriorOnly` cold 1.99) are **dead even** on the first
   guess. So you don't need the LLM at cold start — a zero-dependency `mdls`
   lookup does just as well. *(Earlier I reported the use-count prior beating the
   FM at cold start; that gap was against the fame-ordered FM and is a strawman —
   corrected: they tie.)*
4. **On repeats, watching wins decisively.** Behavioral/retrieval methods converge
   by the **2nd** sighting (CtC median 2); the FM stalls at 5 and 30%+ of intents
   *never* converge under it. "A few sessions of watching beats the cleverest
   prompt" holds — strictly on repeats, at-least-ties at cold start.
5. **The "keep the LLM as a deletable crutch" steelman fails.** `Behavioral+FM`
   over plain `Behavioral` saves ~4% (0.87→0.83); swapping that crutch for the
   on-device use-count prior saves more (`Behavioral+Use` 0.81). The crutch is
   real but the *cheaper, model-free* crutch is at least as good.

## Robustness — the corrected, honest boundaries

80 people × 5 seeds, one axis moved at a time. The encoder methods (`RealEmbed+Use`
≈ the `SemOracle+Use` ceiling) are best or tied-best at every value; the zero-dep
`Lex+Use` is just behind and **still beats the fair FM (`FMWorldKnow`) at every
value of both decision-relevant axes.** The generative FM wins **zero** cells.

- **`obvious_frac` 0→1 (the FM's home turf).** Even at 1.0 — *every* intent's tool
  is the famous app — the fair FM (0.48) loses to zero-dep `Lex+Use` (0.45), the
  encoder `RealEmbed+Use` (0.40), and the ceiling (0.39). At 0.0 the fair FM (0.74)
  ties the use-count prior but still loses to `Lex+Use` (0.57). No FM win anywhere.
- **`cold_start_frac` 0→0.9 (the honest boundary the audit named).** At realistic
  novelty (0.1–0.25) the no-LLM methods win clearly (0.55–0.63 vs FM 0.80). At the
  **extreme** 0.9 (90% brand-new one-offs, nothing to learn) the fair FM (0.78)
  **ties** `RealEmbed+Use` (0.78) and edges `Lex+Use` (0.79) — because with no
  repeats only the cold prior matters and the FM's world-knowledge cold prior is as
  good as the use-count one. It **ties, never wins**, and 90%-novel is not the
  recurring-maker beachhead.
- **`usecount_reliability` 0→1** (pre-correction run): the grounded prior collapses
  to FM-level at 0 and scales up monotonically — the cold-start win is **not** a
  use-count oracle artifact, but it **is** load-bearing (falsifier #1).
- **`drift` 0→0.2:** all methods decay toward baseline; no-LLM stays ahead. Nuance:
  **last-write-wins adapts to drift better than unweighted voting** → retrieval
  should be **recency-weighted**.
- **`noise` 0→0.5 — flat.** Observation noise doesn't matter, because learning is
  supervised on the **confirmed lane**, not the noisy app-opens. **This validates
  the confirm-loop:** confirmation immunizes learning against noisy behaviour. (A
  passive-observation-only design would not have this property.)
- **`n_intents` 4→20:** more intents = slower convergence (more cold starts), no
  rank change.

**The one place the FM is competitive** (per the audit, under a cost that penalises
confident-wrong picks more than misses): `FMPriorOnly` edges the champion **only**
at `obvious_frac = 1.0`. Not the maker beachhead (≈0.35). Named, not hidden.

## The cold-start signal is real — and it's behavioural, not linguistic

Verified on Daan's actual machine (`mdls` / file probes):

- **Apps — Spotlight `kMDItemUseCount` is populated and defeats the Xcode trap at
  cold install, zero sessions, zero LLM:** VSCode **162** vs Xcode **14**; Chrome
  28901; Spotify 25; Notes (system) **null**. Caveats baked into the sim: it's
  **lifetime + global** (a category prior at best), **null for many system apps**,
  and **blind to CLI tools** (Claude Code is not an `.app`) — so a dev's real
  stack is only half-visible; the CLI half needs the live watch-loop.
- **Sites — ADR-0015 confirmed verbatim:** Chrome `History` (19 MB) **readable
  with no prompt**; Safari `History.db` (38 MB) **needs Full Disk Access**.

## The website channel (Daan's new idea) — same shape, one honest catch

`sites.py`, 200 people. The catch the model makes explicit: **browser history is
*unlabeled*** — a flat `(domain, timestamp)` log that tells you *which* sites you
use, not *which intent* they belong to. So it's a strong cold-start prior but
per-intent precision still needs the watch-loop (or ToD/co-visit heuristics).

| method | cum | cold (s1) | S2-zero | per-sighting s1→s5 |
|---|---|---|---|---|
| FMSiteSeed (AI-SHAPING §5 generic sites) | 25912 | 3.25 | 0.00 | 3.25 → 3.23 (flat, never personalizes) |
| HistoryRecall (your sites, ToD-localized) | 12767 | 2.22 | 0.30 | 2.22 → 1.09 |
| LiveLearn (no history, confirm-loop only) | 8579 | 2.78 | 0.38 | 2.78 → 0.35 |
| **History+Live (champion)** | **7762** | 2.34 | 0.43 | 2.34 → 0.33 |

The LLM "seed generic sites" approach is **the worst and flat** — it never
personalizes. Browser history gives a better *cold start* than the LLM but
plateaus (unlabeled); the live confirm-loop drives it to ~zero. Best = history for
session-1 + live learning after. **Exactly the app story, in a second channel.**

## So what is the (generative) LLM actually for?

Not the app-pick. The honest split (direction (d), the hybrid):

- **Delete the generative FM from app/site selection.** Apps and sites are picked
  by retrieval-over-your-confirmed-history + a behavioural cold-start prior
  (use-count for apps, browser history for sites). 100% on-device, ports straight
  to Swift. No generative model in this path — confirmed robustly.
- **An on-device *encoder* (Apple `NLEmbedding`) is an *optional* repeat-matching
  booster (~11%).** It is not a generative LLM and not required; ship lexical
  cosine first (zero deps, ~89% of the gain) and add `NLEmbedding` later only if
  the repeat path needs the last 11%. This is now an **open** question, not a
  closed one — the audit's main correction.
- **The generative LLM keeps the parts where the signal *is* in the words:**
  `minutes`, `kind`, and **exclusions** ("no slack", "block youtube" — a
  linguistic operation on the block list). The FM is good at these. *(Not
  benchmarked here; the existing `intentful-eval` bench covers kind/minutes.)*

This inverts `AI-SHAPING.md` §4: the generative model is not the lane-builder's
last-resort app-picker — it is **absent** from app/site picking, present only for
the linguistic fields.

## Recommended architecture

```
typed intent
  │
  ├─ minutes / kind / exclusions ……… generative LLM (linguistic; what it's good at)
  │
  └─ app & site lane  (NO generative LLM):
       retrieve nearest past CONFIRMED sessions (recency-weighted), by
         cosine over char-ngram+token features         [ship this: zero deps]
         (optional upgrade: Apple NLEmbedding encoder  [+~11% on repeats only])
         → confident neighbour?  replay its lane         [converges by sighting 2]
         → no neighbour (cold)?  behavioural prior:
              apps:  top installed app(s) by kMDItemUseCount in the inferred category
              sites: top history domains, ToD-localized
       learn = write the confirmed set back (the watch-loop)
```

`Lex+Use` in `methods.py` is the zero-dep version (add recency-weighting for
drift). The Swift port needs **no new dependency**: char-ngram + token cosine is
~30 lines; `kMDItemUseCount` via `MDItemCopyAttribute`; history via the SQLite
already justified in ADR-0015. `NLEmbedding` is first-party if the encoder upgrade
is taken.

## Honest limitations / what would falsify this

- **Simulated behaviour, not Daan's logs.** The conclusion is robust across a wide
  parameter box, but the *real* `obvious_frac`, recurrence skew, and drift are
  unmeasured. The one real datapoint (VSCode 162 / Xcode 14) sits squarely in the
  regime where no-LLM wins.
- **The use-count prior assumes the lifetime count ranks the real tool first.**
  True on Daan's machine; the `usecount_reliability` sweep shows the win degrades
  gracefully if it's noisier, never inverting to an FM win.
- **CLI-tool blind spot is unsolved by any cold prior** — only the live watch-loop
  learns "this intent uses Claude Code." That's session-2+ territory by design.
- **Would falsify it:** real ADHD-maker usage that is mostly novel one-off intents
  (high `cold_start_frac`) AND whose tools are the famous apps (high
  `obvious_frac`) — there the FM prior would at least tie. The cheapest way to
  check is to log real sessions and re-run the harness on them.

## Adversarial audit verdict

Five independent critics re-ran this code trying to break the conclusion; an
adjudicator triaged the findings. Outcome:

**The PRODUCT claim survives cleanly:** *no generative FM picks the apps; behavior
owns cold start; every FM-as-picker variant loses.* Four of five critics could not
break it in any realistic regime; the fifth conceded it. Every generative-FM
variant loses capped (missing co-tools) and uncapped (false positives), at fame
ordering and at fair population-modal ordering. Robust.

**One overclaim was overturned (and is now fixed above):** *"no model anywhere /
behavior beats even a perfect embedder."* That was rigged — the cold prior was
paired only with the lexical retriever and withheld from the embedder. Matched
fairly, a realistic on-device **encoder** wins the *repeat* path by ~11% (zero at
cold start). It is an encoder, not a generative LLM, so the product decision (no
generative FM in the pick) stands, but "no model anywhere" does not. The headline,
table, and recommendation above have been corrected accordingly.

**Fixed in the code after the audit:** the collision pathology now actually fires
(`math.ceil`); the FM is modeled fairly (`FMWorldKnow`, population-modal world
knowledge — scores 0.81, not the fame-strawman's 0.88); the realistic encoder
(`RealEmbed+Use`) and the perfect-embedder-with-prior ceiling (`SemOracle+Use`)
are both in the lineup.

**Scope of validity (state in the ADR):** the result holds for **idiosyncratic
makers** — `obvious_frac ≈ 0.35`, recurring intents, reasonably reliable
use-count. It weakens toward the baseline (never inverts to an FM win) at high
novelty / high intent-count / high drift, and under a cost that penalises
confident-wrong picks more than misses the FM edges the champion **only** at
`obvious_frac = 1.0` (everyone uses famous apps) — not the maker beachhead.

**Named falsifiers — measure these before the ADR locks:**
1. **Per-intent rank-correlation of `kMDItemUseCount` with the *confirmed* app**,
   across many users and app-pairs (the cold-start half rests on the single
   VSCode-162/Xcode-14 probe; the `usecount_reliability` sweep shows the cold edge
   collapses to FM-level if real metadata is noisy, `ucrel < ~0.4`).
2. **The real tool-naming rate** — if users name the tool in the utterance ≥~75%
   of the time, a *regex substring extractor* (still not an LLM) wins by reading
   words; the conclusion is contingent on this unmeasured rate.
3. **Real `obvious_frac` and recurrence** from logged sessions — re-run this exact
   harness on real streams. The one real datapoint sits in the no-LLM-wins regime.

**Honest dependency the sim bakes in (disclosed):** that the *specific* tool lives
in behaviour, not words (the product premise "installed ≠ used"). Giving the FM
perfect category knowledge moves its cold score only 2.19→1.99; the sim assigns
zero value to an LLM generalising an unseen entity to a non-famous tool
("the deck"→Keynote). If real intents are more word-predictable than modeled, the
FM's floor rises — but never above the watch-loop on repeats.
