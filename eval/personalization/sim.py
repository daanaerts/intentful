"""
sim.py — a behavioral simulator for the intent -> tools personalization problem.

The research question (Daan, 2026-06-30): the hard part of intentful is NOT
understanding language. It is that the *right* app-pick is unknowable from the
words or the /Applications folder. "code the parser" -> Xcode looks correct and
is dead wrong, because Xcode-installed != Xcode-used-for-this. The signal lives
in a person's behavior over time, not the sentence.

So this is a COLD-START PERSONALIZATION problem, not an NLP problem. To measure
"corrections-to-convergence" honestly we need ground truth: a known private
intent->tools mapping per synthetic person, with the real pathologies baked in.

This file is the generative model of behavior. It is deliberately auditable and
parameterized so the conclusion can be stress-tested (see harness.py sweeps).

KEY FAIRNESS PRINCIPLE — we do not hand-code "the FM is dumb".
  The Foundation-Model prior (modeled in methods.py) is a *fair algorithm*: it
  reads the words, infers a category, and picks the most PROMINENT installed app
  in that category (the famous one). Its errors are not stipulated; they EMERGE
  because some people use idiosyncratic tools (VSCode+Claude Code, not Xcode).
  The fraction of people who are idiosyncratic is a swept parameter, not a thumb
  on the scale. When the user's tool IS the famous app ("obvious" intents), the
  prior is right and gets full credit.

Nothing here is the app. It mirrors the real spine (LearnedLookup normalize +
token-set Dice, learning as a diff vs a rules base) only so the numbers transfer.
"""

from __future__ import annotations

import math
import random
from collections import defaultdict
from dataclasses import dataclass, field
from typing import Optional


# ----------------------------------------------------------------------------
# The world: kinds, time-of-day buckets, and an app universe with CATEGORIES and
# a PROMINENCE rank (how "canonical/famous" an app is for its category). The FM
# prior picks by prominence; idiosyncratic users do not.
# ----------------------------------------------------------------------------

KINDS = ["deepWork", "communication", "learning", "admin", "freePlay"]
TOD_BUCKETS = ["morning", "afternoon", "evening", "night"]

# CLI tools have no .app metadata -> invisible to kMDItemUseCount AND to browser
# history. The empirically-confirmed blind spot: Daan's real stack is Claude Code
# (CLI) + VSCode; the use-count signal sees VSCode, never the CLI. These are
# learnable ONLY by watching live sessions.
CLI_APPS = {"Claude Code", "Terminal", "iTerm"}


def is_web(app: str) -> bool:
    return app.endswith("(web)")


def is_cli(app: str) -> bool:
    return app in CLI_APPS

# category -> installed candidate apps, ordered MOST prominent first.
# The first entry is what a generic word->category->famous-app prior would reach
# for. Real users frequently work further down this list.
CATEGORY_APPS: dict[str, list[str]] = {
    "code":       ["Xcode", "VSCode", "Cursor", "Zed", "Claude Code", "Terminal", "iTerm"],
    "write":      ["Pages", "Word", "Notion", "Obsidian", "iA Writer", "Bear"],
    "design":     ["Figma", "Sketch", "Photoshop", "Affinity Designer"],
    "mail":       ["Mail", "Spark", "Outlook", "Gmail (web)"],
    "chat":       ["Slack", "Messages", "Discord", "Telegram", "WhatsApp"],
    "calendar":   ["Calendar", "Fantastical", "Notion Calendar"],
    "sheets":     ["Numbers", "Excel", "Google Sheets (web)"],
    "research":   ["Safari", "Chrome", "Arc", "Books", "Wikipedia (web)"],
    "video":      ["TV", "Netflix", "YouTube (web)", "Plex"],
    "music":      ["Music", "Spotify"],
    "social":     ["X", "Instagram", "Reddit", "TikTok"],
    "finance":    ["Banking (web)", "Numbers", "QuickBooks"],
}

# Which categories a "kind" tends to draw from (used to assemble personas).
KIND_CATEGORIES: dict[str, list[str]] = {
    "deepWork":      ["code", "write", "design"],
    "communication": ["mail", "chat", "calendar"],
    "learning":      ["research", "write"],
    "admin":         ["calendar", "sheets", "mail", "finance"],
    "freePlay":      ["video", "music", "social"],
}

# Verb synonym classes for phrasing drift. Same latent intent, different surface.
VERB_CLASSES: dict[str, list[str]] = {
    "code":     ["code", "build", "work on", "hack on", "write", "fix", "debug", "ship"],
    "write":    ["write", "draft", "work on", "finish", "polish"],
    "design":   ["design", "mock up", "lay out", "work on", "redesign"],
    "mail":     ["reply to", "answer", "clear", "catch up on", "go through"],
    "chat":     ["catch up on", "reply to", "check", "go through"],
    "calendar": ["plan", "schedule", "block out", "sort out"],
    "sheets":   ["do", "update", "reconcile", "go through"],
    "research": ["research", "read up on", "look into", "study", "learn"],
    "video":    ["watch", "catch up on", "finish"],
    "music":    ["listen to", "put on"],
    "social":   ["scroll", "check", "browse"],
    "finance":  ["do", "sort out", "reconcile", "pay"],
}

# A pool of entity tokens (rare, discriminative words) per category. The entity
# is what makes "code the PARSER" and "build the PARSER" collapse lexically.
ENTITY_POOL: dict[str, list[str]] = {
    "code":     ["parser", "auth refactor", "tokenizer", "sync engine", "api layer", "intentful", "the cli"],
    "write":    ["q3 memo", "blog post", "the spec", "release notes", "the proposal"],
    "design":   ["onboarding screens", "the settings page", "the icon", "the home view"],
    "mail":     ["inbox", "the team", "investors", "support queue"],
    "chat":     ["slack", "dms", "the team", "standup thread"],
    "calendar": ["next week", "the sprint", "tomorrow", "q3"],
    "sheets":   ["expenses", "the budget", "invoices", "the forecast"],
    "research": ["swiftui layout", "foundation models", "vector search", "aphantasia"],
    "video":    ["a movie", "the new episode", "a doc"],
    "music":    ["a playlist", "focus music"],
    "social":   ["", "twitter", "feeds"],
    "finance":  ["taxes", "the invoices", "expenses"],
}

DURATION_PHRASES = [
    ("", 0),
    ("for 25 min", 25), ("for 45 min", 45), ("for an hour", 60),
    ("for half an hour", 30), ("for 20 minutes", 20), ("for two hours", 120),
    ("real quick", 10), ("for a bit", 15),
]


# ----------------------------------------------------------------------------
# Latent structures
# ----------------------------------------------------------------------------

@dataclass
class LatentIntent:
    """A recurring thing a person does. Ground truth the methods never see."""
    id: str
    kind: str
    category: str
    true_tools: frozenset           # the apps the user CONFIRMS (target lane)
    entity: str                     # discriminative token (may be "")
    tod: str                        # preferred time-of-day bucket
    recurrence_weight: float        # Zipf-ish: how often this intent recurs
    is_obvious: bool                # true_tools == the famous app for the category
    collision_group: Optional[str] = None  # shares words w/ another intent; ToD disambiguates
    forced_verb: Optional[str] = None       # collision intents share this exact verb


@dataclass
class Session:
    """One observed session in the stream."""
    intent_id: str
    utterance: str
    stated_minutes: int
    tod: str
    realized_opens: frozenset       # NOISY behavior signal (subset + noise)
    true_tools: frozenset           # clean supervision target (what user confirms)
    kind: str                       # ground-truth kind (for scoring the FM's kind job)
    sighting: int                   # 1 = first time this intent appears, 2 = second...
    cluster: str = ""               # semantic cluster a REAL encoder could recover from
                                    # text. Collision intents share a cluster (a text
                                    # encoder cannot split identical utterances by ToD).


@dataclass
class Person:
    pid: str
    intents: list                   # list[LatentIntent]
    installed: frozenset            # all installed apps (superset of every true tool)
    sessions: list = field(default_factory=list)  # the temporal stream
    # COLD-START SIGNALS available at install, BEFORE any session (ADR-0015 +
    # the empirically-verified Spotlight metadata). app_use_count models
    # kMDItemUseCount: lifetime, global, noisy, null for some apps. site_history
    # models the browser-history DB: a retrospective per-site visit log.
    app_use_count: dict = field(default_factory=dict)   # app -> lifetime launches (or absent=null)
    site_history: list = field(default_factory=list)    # list of (site, tod) prior visits


# ----------------------------------------------------------------------------
# Phrasing
# ----------------------------------------------------------------------------

def make_utterance(intent: LatentIntent, rng: random.Random, cfg: "SimConfig") -> tuple[str, int]:
    verb = intent.forced_verb or rng.choice(VERB_CLASSES.get(intent.category, ["work on"]))
    ent = intent.entity
    parts = [verb]
    if ent:
        parts.append(ent)
    dur_phrase, minutes = rng.choice(DURATION_PHRASES) if rng.random() < cfg.duration_prob else ("", 0)
    if dur_phrase:
        parts.append(dur_phrase)
    text = " ".join(p for p in parts if p)

    # exclusion phrase sometimes ("no slack", "block youtube")
    if rng.random() < cfg.exclusion_prob:
        text += rng.choice([", no slack", ", block youtube", " no instagram", ", block twitter"])

    # typo / dictation noise
    if rng.random() < cfg.typo_prob:
        text = _typo(text, rng)
    return text, minutes


def _typo(s: str, rng: random.Random) -> str:
    chars = list(s)
    n = max(1, len(chars) // 14)
    for _ in range(n):
        if len(chars) < 3:
            break
        i = rng.randrange(len(chars) - 1)
        if chars[i].isalpha() and chars[i + 1].isalpha():
            chars[i], chars[i + 1] = chars[i + 1], chars[i]  # transpose
    return "".join(chars)


# ----------------------------------------------------------------------------
# Config
# ----------------------------------------------------------------------------

@dataclass
class SimConfig:
    n_intents: int = 8              # distinct recurring intents per person
    n_sessions: int = 60            # length of the observed stream
    obvious_frac: float = 0.35      # fraction of intents where famous app == true tool
    idiosyncrasy: float = 1.0       # 0..1 scales how far down the prominence list real tools sit
    tools_per_intent: tuple = (1, 3)
    noise_prob: float = 0.20        # P(a spurious app open appears in realized_opens)
    omit_prob: float = 0.15         # P(a true tool is omitted from realized_opens that session)
    drift_prob: float = 0.0         # P(per session) an intent's true_tools mutates (tool switch)
    duration_prob: float = 0.6
    exclusion_prob: float = 0.12
    typo_prob: float = 0.12
    collision_frac: float = 0.15    # fraction of intents that share words w/ a sibling (ToD splits)
    recurrence_skew: float = 1.2    # Zipf exponent over intents (higher = a few dominate)
    cold_start_frac: float = 0.12   # fraction of sessions that are brand-new one-off intents
    usecount_reliability: float = 0.85  # how well Spotlight use-count tracks the real tool
                                        # (1.0 = perfect rank; 0.0 = random, prior collapses to fame)


# ----------------------------------------------------------------------------
# Persona + stream generation
# ----------------------------------------------------------------------------

def _pick_true_tools(category: str, is_obvious: bool, cfg: SimConfig, rng: random.Random) -> frozenset:
    apps = CATEGORY_APPS[category]
    if is_obvious:
        # the famous app (rank 0) IS what they use; maybe + a sidecar tool
        tools = [apps[0]]
        if rng.random() < 0.4 and len(apps) > 1:
            tools.append(apps[1])
        return frozenset(tools)
    # idiosyncratic: skip the prominent front of the list with prob ~ idiosyncrasy
    lo, hi = cfg.tools_per_intent
    k = rng.randint(lo, hi)
    # start index: idiosyncratic users start deeper in the list
    max_start = max(0, len(apps) - k)
    start = min(max_start, int(round(cfg.idiosyncrasy * rng.randint(1, max(1, max_start)))))
    chosen = apps[start:start + k]
    if not chosen:
        chosen = apps[-k:]
    return frozenset(chosen)


def make_person(pid: str, cfg: SimConfig, rng: random.Random) -> Person:
    intents: list[LatentIntent] = []
    used_entities: set[str] = set()

    # assign collision groups: a few intents that share an entity-less verb but
    # differ in time-of-day (e.g. "catch up" morning=mail vs evening=video).
    n_collide = math.ceil(cfg.n_intents * cfg.collision_frac)

    for i in range(cfg.n_intents):
        kind = rng.choice(KINDS)
        category = rng.choice(KIND_CATEGORIES[kind])
        is_obvious = rng.random() < cfg.obvious_frac
        true_tools = _pick_true_tools(category, is_obvious, cfg, rng)
        ent_choices = [e for e in ENTITY_POOL[category] if e not in used_entities] or ENTITY_POOL[category]
        entity = rng.choice(ent_choices)
        used_entities.add(entity)
        tod = rng.choice(TOD_BUCKETS)
        weight = 1.0 / ((i + 1) ** cfg.recurrence_skew)
        intents.append(LatentIntent(
            id=f"{pid}-I{i}", kind=kind, category=category, true_tools=true_tools,
            entity=entity, tod=tod, recurrence_weight=weight, is_obvious=is_obvious,
        ))

    # build collision pairs: take the last n_collide intents, blank their entity,
    # and pin each to a distinct ToD so behavior (time) can split them.
    # (ceil so the default collision_frac=0.15 on 8 intents actually fires a pair.)
    if n_collide >= 2:
        group = intents[-n_collide:]
        verb_shared = "catch up on"
        for j, it in enumerate(group):
            it.entity = ""
            it.collision_group = f"{pid}-collide"
            it.tod = TOD_BUCKETS[j % len(TOD_BUCKETS)]
            # same exact verb, no entity -> identical-looking utterances; only the
            # time-of-day separates them. A text-only method CANNOT split these.
            it.forced_verb = verb_shared

    installed = set()
    for it in intents:
        installed |= set(it.true_tools)
    # add the prominent/trap apps for every category any intent touches, so the FM
    # prior has a famous-but-wrong option to reach for.
    for it in intents:
        installed |= set(CATEGORY_APPS[it.category][:3])
    # a few random distractors
    all_apps = [a for lst in CATEGORY_APPS.values() for a in lst]
    for _ in range(8):
        installed.add(rng.choice(all_apps))

    person = Person(pid=pid, intents=intents, installed=frozenset(installed))
    _endow_cold_start_signals(person, cfg, rng)
    return person


def _endow_cold_start_signals(person: Person, cfg: "SimConfig", rng: random.Random):
    """Populate the two install-time signals (Spotlight use-count + browser
    history). Modeled to match the verified reality: a true tool used by a
    frequent intent gets a high count (VSCode 162); a famous-but-unused installed
    app gets a small baseline (Xcode 14); CLI tools & web tools are invisible to
    the use-count; web tools instead surface in browser history."""
    app_score: dict = defaultdict(float)
    for it in person.intents:
        for app in it.true_tools:
            if is_web(app) or is_cli(app):
                continue                      # invisible to kMDItemUseCount
            app_score[app] += it.recurrence_weight
    # famous apps get a small baseline (installed default, opened a handful of times)
    for it in person.intents:
        for rank, app in enumerate(CATEGORY_APPS[it.category][:3]):
            if app in person.installed and not is_web(app) and not is_cli(app):
                app_score[app] += 0.05 / (rank + 1)

    use_count: dict = {}
    for app in person.installed:
        if is_web(app) or is_cli(app):
            continue
        if rng.random() < 0.15:               # null (system app / unrecorded), like Notes.app
            continue
        if rng.random() < cfg.usecount_reliability:
            sc = app_score.get(app, 0.0)
            count = (sc * 320 + rng.uniform(1, 12)) * rng.uniform(0.6, 1.4)
        else:
            count = rng.uniform(1, 200)       # unreliable: count decorrelated from real use
        use_count[app] = max(1, int(round(count)))
    person.app_use_count = use_count

    # browser history: retrospective per-site visits, weighted by intent recurrence
    web_pool = [a for a in person.installed if is_web(a)]
    hist: list = []
    for it in person.intents:
        web_tools = [t for t in it.true_tools if is_web(t)]
        n = int(round(it.recurrence_weight * 40))
        for _ in range(n):
            for w in web_tools:
                hist.append((w, it.tod if rng.random() < 0.8 else rng.choice(TOD_BUCKETS)))
    for _ in range(15):                        # noise visits
        if web_pool:
            hist.append((rng.choice(web_pool), rng.choice(TOD_BUCKETS)))
    rng.shuffle(hist)
    person.site_history = hist


def generate_stream(person: Person, cfg: SimConfig, rng: random.Random) -> list:
    intents = person.intents
    weights = [it.recurrence_weight for it in intents]
    total = sum(weights)
    probs = [w / total for w in weights]
    sighting_count: dict[str, int] = {}
    sessions: list[Session] = []
    cold_counter = 0

    # mutable copy of true_tools for drift
    cur_tools = {it.id: set(it.true_tools) for it in intents}

    for s in range(cfg.n_sessions):
        if rng.random() < cfg.cold_start_frac:
            # a brand-new one-off intent never seen before and never again
            cold_counter += 1
            kind = rng.choice(KINDS)
            category = rng.choice(KIND_CATEGORIES[kind])
            is_obvious = rng.random() < cfg.obvious_frac
            tt = _pick_true_tools(category, is_obvious, cfg, rng)
            # ensure installed
            person.installed = frozenset(set(person.installed) | set(tt) | set(CATEGORY_APPS[category][:2]))
            tmp = LatentIntent(
                id=f"{person.pid}-COLD{cold_counter}", kind=kind, category=category,
                true_tools=tt, entity=rng.choice(ENTITY_POOL[category]),
                tod=rng.choice(TOD_BUCKETS), recurrence_weight=0.0, is_obvious=is_obvious,
            )
            intent = tmp
            sight = 1
        else:
            intent = _weighted_choice(intents, probs, rng)
            sighting_count[intent.id] = sighting_count.get(intent.id, 0) + 1
            sight = sighting_count[intent.id]

        # drift: mutate this intent's tools occasionally (tool switch)
        if intent.id in cur_tools and cfg.drift_prob > 0 and rng.random() < cfg.drift_prob:
            apps = CATEGORY_APPS[intent.category]
            swap_in = rng.choice(apps)
            cur = cur_tools[intent.id]
            if cur:
                cur.pop() if len(cur) > 1 else None
            cur.add(swap_in)
            person.installed = frozenset(set(person.installed) | {swap_in})

        true_tools = frozenset(cur_tools.get(intent.id, intent.true_tools))

        utt, minutes = make_utterance(intent, rng, cfg)
        # time-of-day: mostly the intent's preferred bucket, sometimes off
        tod = intent.tod if rng.random() < 0.8 else rng.choice(TOD_BUCKETS)

        # realized opens = true tools minus omissions plus noise
        opens = set(t for t in true_tools if rng.random() > cfg.omit_prob)
        if rng.random() < cfg.noise_prob:
            opens.add(rng.choice(list(person.installed)))
        if not opens:                      # never an empty observation
            opens = set(list(true_tools)[:1]) or {rng.choice(list(person.installed))}

        # a real text encoder can recover paraphrase identity but NOT a ToD
        # collision: collision-group members share one cluster (indistinguishable
        # from text); everything else is its own cluster.
        cluster = intent.collision_group or intent.id
        sessions.append(Session(
            intent_id=intent.id, utterance=utt, stated_minutes=minutes, tod=tod,
            realized_opens=frozenset(opens), true_tools=true_tools, kind=intent.kind,
            sighting=sight, cluster=cluster,
        ))

    person.sessions = sessions
    return sessions


def _weighted_choice(items, probs, rng: random.Random):
    r = rng.random()
    acc = 0.0
    for it, p in zip(items, probs):
        acc += p
        if r <= acc:
            return it
    return items[-1]


def make_population(n_people: int, cfg: SimConfig, seed: int = 0) -> list:
    rng = random.Random(seed)
    people = []
    for i in range(n_people):
        # each person gets their own derived seed for reproducibility
        prng = random.Random(seed * 100003 + i)
        p = make_person(f"P{i}", cfg, prng)
        generate_stream(p, cfg, prng)
        people.append(p)
    return people


if __name__ == "__main__":
    cfg = SimConfig()
    pop = make_population(2, cfg, seed=1)
    for person in pop:
        print(f"\n=== {person.pid}  ({len(person.installed)} apps installed) ===")
        for it in person.intents:
            tag = "OBVIOUS" if it.is_obvious else "idiosyncratic"
            print(f"  {it.id} [{it.kind}/{it.category}] tod={it.tod} {tag} tools={sorted(it.true_tools)}")
        print("  --- first 12 sessions ---")
        for s in person.sessions[:12]:
            print(f"   s{s.sighting:>2} [{s.tod:>9}] \"{s.utterance}\"  -> confirm {sorted(s.true_tools)}  (saw {sorted(s.realized_opens)})")
