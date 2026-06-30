"""
methods.py — the competing lane-builders, head-to-head on the SAME session stream.

Each method sees, per session: the utterance, time-of-day, the installed-app set,
and stated minutes. It predicts a SET of apps (the lane). The harness scores
corrections = |prediction Δ true_tools| (symmetric difference: extras must be
removed, missing must be added), then hands back the CONFIRMED set (what the user
would accept) so the method can learn.

Faithfulness to the real spine (Sources/IntentfulCore/LearnedLookup.swift):
  - normalize: lowercase -> non-alphanumeric becomes space -> split -> drop the
    exact 13 stopwords.
  - token-set Sørensen–Dice, threshold 0.6 (the shipped fuzzy matcher).
  - the "current system" method replicates rules-base + per-kind + per-intent
    exact/fuzzy overlay, learning as a diff vs the rules base.

The methods span the four directions Daan asked to race:
  (a) pure behavioral, no AI            -> BehavioralMemory
  (b) embedding / retrieval             -> LexicalRetrieval (no model) + SemanticOracle (upper bound)
  (c) FM as cold-start prior only       -> FMPriorOnly
  (d) hybrid split (FM does kind/min)   -> measured via Behavioral app-pick + FMUnderstanding scored apart
  (e) the "deletable crutch" steelman   -> BehavioralPlusFMColdStart
Plus floors (GlobalTop, MostRecent), the shipped system (CurrentSystem), the
dumb baseline Daan named (LastTimeSimilarWords), and the ceiling (Oracle).
"""

from __future__ import annotations

import math
import re
from collections import Counter, defaultdict


STOPWORDS = {"the", "a", "an", "my", "to", "on", "for", "of", "and", "some", "in", "at", "with"}

# The real spine keys on intent.summary, which RuleBasedIntentParser.makeSummary
# has already duration-stripped. We mirror that: strip duration phrases AND the
# trailing exclusion clauses before keying, so the Dice-gated methods (the shipped
# system, the baseline) are judged on the task summary, not noise. Not doing this
# would strawman them by diluting their keys with "for 25 min" tokens.
_DURATION_RE = re.compile(
    r"\b(for\s+)?(\d+\s*(min(ute)?s?|hours?|hrs?)|an?\s+hour|half\s+an\s+hour|"
    r"two\s+hours|real\s+quick|for\s+a\s+bit|a\s+bit|ish)\b", re.I)
_EXCL_RE = re.compile(r"[,]?\s*(no\s+\w+|block\s+\w+)\s*$", re.I)


def summarize(s: str) -> str:
    s = _DURATION_RE.sub(" ", s)
    prev = None
    while prev != s:                      # peel repeated trailing exclusions
        prev = s
        s = _EXCL_RE.sub("", s).strip()
    return s.strip()


def normalize_tokens(s: str) -> list:
    s = summarize(s).lower()
    cleaned = "".join(c if c.isalnum() else " " for c in s)
    return [t for t in cleaned.split() if t not in STOPWORDS]


def normalize_key(s: str) -> str:
    return " ".join(normalize_tokens(s))


def dice(a, b) -> float:
    sa, sb = set(a), set(b)
    if not sa or not sb:
        return 0.0
    return 2.0 * len(sa & sb) / (len(sa) + len(sb))


TAU = 0.6


# ----------------------------------------------------------------------------
# Lightweight on-device-feasible "embedding": token + char n-gram TF, L2-normed.
# Pure stdlib. This is what an NLEmbedding-free Swift port would do.
# ----------------------------------------------------------------------------

def featurize(s: str) -> dict:
    toks = normalize_tokens(s)
    vec: dict = defaultdict(float)
    for t in toks:
        vec["w:" + t] += 1.0
        # char 3-grams of each token (captures typos / morphology: build~built)
        p = "#" + t + "#"
        for i in range(len(p) - 2):
            vec["c:" + p[i:i + 3]] += 0.5
    # L2 normalize
    norm = math.sqrt(sum(v * v for v in vec.values())) or 1.0
    return {k: v / norm for k, v in vec.items()}


def cosine(a: dict, b: dict) -> float:
    if len(a) > len(b):
        a, b = b, a
    return sum(v * b.get(k, 0.0) for k, v in a.items())


# ----------------------------------------------------------------------------
# A fair "what category do these words imply" classifier — used by the FM prior.
# It is NOT allowed to peek at the latent intent; it only reads the words. This
# is the steelman of what Apple's on-device model does well: map language ->
# category, then (the trap) reach for the FAMOUS app in that category.
# ----------------------------------------------------------------------------

import sim  # for CATEGORY_APPS, KIND_CATEGORIES, VERB_CLASSES

_CATEGORY_KEYWORDS = {
    "code":     ["code", "build", "debug", "refactor", "parser", "api", "cli", "ship", "hack", "fix", "engine", "tokenizer"],
    "write":    ["write", "draft", "memo", "blog", "post", "spec", "notes", "proposal", "polish", "doc"],
    "design":   ["design", "mock", "lay out", "layout", "screens", "icon", "redesign", "figma"],
    "mail":     ["email", "emails", "inbox", "reply", "mail", "investors", "support"],
    "chat":     ["slack", "dms", "chat", "standup", "team"],
    "calendar": ["plan", "schedule", "calendar", "sprint", "week", "block out"],
    "sheets":   ["expenses", "budget", "invoices", "forecast", "reconcile"],
    "research": ["research", "read", "study", "learn", "look into", "docs", "swiftui", "models"],
    "video":    ["watch", "movie", "episode", "show", "netflix", "doc"],
    "music":    ["listen", "playlist", "music"],
    "social":   ["scroll", "twitter", "feeds", "reddit", "instagram", "doomscroll"],
    "finance":  ["taxes", "invoices", "pay", "bank"],
}


def infer_category(utt: str) -> str:
    low = utt.lower()
    best, best_score = "research", 0
    for cat, kws in _CATEGORY_KEYWORDS.items():
        score = sum(1 for kw in kws if kw in low)
        if score > best_score:
            best, best_score = cat, score
    return best


def infer_kind(utt: str) -> str:
    cat = infer_category(utt)
    for kind, cats in sim.KIND_CATEGORIES.items():
        if cat in cats:
            return kind
    return "deepWork"


def fm_prior_pick(utt: str, installed) -> set:
    """The famous-app-for-the-inferred-category guess. Fair: words only."""
    cat = infer_category(utt)
    cands = [a for a in sim.CATEGORY_APPS.get(cat, []) if a in installed]
    if not cands:
        return set()
    # the prior reaches for the MOST PROMINENT installed app (list head).
    return set(cands[:1])


def usage_prior_pick(utt: str, installed, use_count: dict) -> set:
    """The behavior-grounded cold-start prior (Spotlight kMDItemUseCount): the
    YOUR-most-used installed app in the inferred category, not the famous one.
    Picks the top app, plus a runner-up if its count is within 50% (co-tools).
    Invisible to CLI tools by construction (they have no use_count)."""
    cat = infer_category(utt)
    cands = [a for a in sim.CATEGORY_APPS.get(cat, []) if a in installed]
    if not cands:
        return set()
    ranked = sorted(cands, key=lambda a: use_count.get(a, 0), reverse=True)
    top = ranked[0]
    top_c = use_count.get(top, 0)
    if top_c <= 0:
        return fm_prior_pick(utt, installed)     # no usage info -> fall back to fame
    out = {top}
    for a in ranked[1:]:
        if use_count.get(a, 0) >= 0.5 * top_c:
            out.add(a)
        else:
            break
    return out


# ----------------------------------------------------------------------------
# Method interface
# ----------------------------------------------------------------------------

class Method:
    name = "base"

    def cold_start(self, use_count: dict, site_history: list, installed, world: dict = None):
        """Called once at install, before any session, with the retrospective
        signals (Spotlight use-count + browser history) and `world` = the
        population-modal tool per category (what a perfectly world-informed LLM
        would know most people use). Default: ignore them."""
        pass

    def predict(self, utt, tod, installed, minutes, t) -> set:
        return set()

    def learn(self, utt, tod, confirmed, observed, kind, t):
        pass


# --- Floors -----------------------------------------------------------------

class GlobalTop(Method):
    """Predict your single most-frequently-confirmed app, always. A dumb floor."""
    name = "GlobalTop"

    def __init__(self, k=2):
        self.counter = Counter()
        self.k = k

    def predict(self, utt, tod, installed, minutes, t):
        return {a for a, _ in self.counter.most_common(self.k)}

    def learn(self, utt, tod, confirmed, observed, kind, t):
        self.counter.update(confirmed)


class MostRecent(Method):
    """Predict whatever you confirmed in the most recent session. Floor."""
    name = "MostRecent"

    def __init__(self):
        self.last = set()

    def predict(self, utt, tod, installed, minutes, t):
        return set(self.last)

    def learn(self, utt, tod, confirmed, observed, kind, t):
        self.last = set(confirmed)


class Oracle(Method):
    """Ceiling: always exactly right. Corrections == 0 by construction."""
    name = "Oracle"
    # the harness special-cases Oracle to score against true_tools directly.


# --- The dumb baseline Daan named: "what you opened last time for similar words"

class LastTimeSimilarWords(Method):
    name = "LastTime~Words"

    def __init__(self):
        self.by_key = {}       # exact normalized key -> last confirmed set
        self.keys = []         # for fuzzy scan
        self.global_top = Counter()

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        if key in self.by_key:
            return set(self.by_key[key])
        toks = normalize_tokens(utt)
        best, best_s = None, TAU
        for k in self.keys:
            s = dice(toks, k.split())
            if s >= best_s:
                best, best_s = k, s
        if best is not None:
            return set(self.by_key[best])
        # cold: your most-frequent app (the dumb-est non-empty guess)
        return {a for a, _ in self.global_top.most_common(1)}

    def learn(self, utt, tod, confirmed, observed, kind, t):
        key = normalize_key(utt)
        if key not in self.by_key:
            self.keys.append(key)
        self.by_key[key] = set(confirmed)
        self.global_top.update(confirmed)


# --- The currently-shipped system (S1-S3): rules base + per-kind + per-intent

def _base_plan(kind: str, installed) -> set:
    """Analog of RuleBasedIntentParser.basePlan: the prominent apps of the kind's
    categories, intersected with installed. The rules cold-start guess."""
    apps = []
    for cat in sim.KIND_CATEGORIES.get(kind, []):
        for a in sim.CATEGORY_APPS[cat][:2]:
            if a in installed:
                apps.append(a)
    return set(apps[:3])


class CurrentSystem(Method):
    """Faithful S1-S3: base table (per oracle kind) + per-kind learned overlay +
    per-intent exact/fuzzy overlay. Learning is a DIFF vs base (add/remove),
    stored to BOTH the per-kind key and the intent:<norm> key, replace-not-merge.
    Given the TRUE kind (steelman: as if the classifier is perfect)."""
    name = "CurrentSystem"

    def __init__(self):
        self.perkind = {}      # kind -> (added:set, removed:set)
        self.perintent = {}    # norm key -> (added:set, removed:set)
        self.keys = []

    def _overlay(self, base: set, diff) -> set:
        added, removed = diff
        return (base | added) - removed

    def predict(self, utt, tod, installed, minutes, t):
        kind = infer_kind(utt)          # words->kind (the realistic classifier)
        plan = _base_plan(kind, installed)
        if kind in self.perkind:
            plan = self._overlay(plan, self.perkind[kind])
        key = normalize_key(utt)
        diff = None
        if key in self.perintent:
            diff = self.perintent[key]
        else:
            toks = normalize_tokens(utt)
            best, best_s = None, TAU
            for k in self.keys:
                s = dice(toks, k.split())
                if s >= best_s:
                    best, best_s = k, s
            if best is not None:
                diff = self.perintent[best]
        if diff is not None:
            plan = self._overlay(plan, diff)
        return plan & set(installed)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        kind = infer_kind(utt)
        # diff confirmed vs the rules base (the spine diffs vs basePlan.openFreely)
        base_for_diff = _base_plan(kind, _all_apps())
        added = set(confirmed) - base_for_diff
        removed = base_for_diff - set(confirmed)
        self.perkind[kind] = (added, removed)
        key = normalize_key(utt)
        if key not in self.perintent:
            self.keys.append(key)
        self.perintent[key] = (added, removed)


_ALL_APPS_CACHE = None
def _all_apps():
    global _ALL_APPS_CACHE
    if _ALL_APPS_CACHE is None:
        _ALL_APPS_CACHE = {a for lst in sim.CATEGORY_APPS.values() for a in lst}
    return _ALL_APPS_CACHE


# --- (a) Pure behavioral, no AI --------------------------------------------

class BehavioralMemory(Method):
    """Per normalized key, remember which apps got confirmed, with recency and
    time-of-day weighting. Predict the apps confirmed in a majority of (recency-
    weighted) past sightings. Back off exact -> fuzzy -> kind -> global. NO model.
    This is frequency × recency × time-of-day, the (a) direction."""
    name = "Behavioral"

    HALF_LIFE = 8.0

    def __init__(self, use_tod=True):
        # key -> app -> list of (t, tod) confirmations ; and total sightings
        self.app_hits = defaultdict(lambda: defaultdict(list))
        self.sightings = defaultdict(list)   # key -> list of (t, tod)
        self.keys = []
        self.kind_hits = defaultdict(lambda: defaultdict(list))
        self.kind_sightings = defaultdict(list)
        self.global_top = Counter()
        self.use_tod = use_tod

    def _decay(self, t_now, t_then):
        return 0.5 ** ((t_now - t_then) / self.HALF_LIFE)

    def _score_from(self, hits_map, sightings, key, tod, t_now):
        if key not in sightings or not sightings[key]:
            return None
        # total recency(+tod) weight of all sightings = denominator
        def wsum(events):
            s = 0.0
            for (te, tode) in events:
                w = self._decay(t_now, te)
                if self.use_tod and tode != tod:
                    w *= 0.35     # off-time-of-day evidence counts less
                s += w
            return s
        denom = wsum(sightings[key])
        if denom <= 0:
            return None
        out = {}
        for app, events in hits_map[key].items():
            num = wsum(events)
            out[app] = num / denom
        return out

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        scores = self._score_from(self.app_hits, self.sightings, key, tod, t)
        if scores is None:
            # fuzzy backoff over keys
            toks = normalize_tokens(utt)
            best, best_s = None, TAU
            for k in self.keys:
                s = dice(toks, k.split())
                if s >= best_s:
                    best, best_s = k, s
            if best is not None:
                scores = self._score_from(self.app_hits, self.sightings, best, tod, t)
        if scores is None:
            kind = infer_kind(utt)
            scores = self._score_from(self.kind_hits, self.kind_sightings, kind, tod, t)
        if scores is None:
            return {a for a, _ in self.global_top.most_common(1)}
        picked = {a for a, sc in scores.items() if sc >= 0.5 and a in installed}
        if not picked and scores:
            # take the single strongest if nothing clears the bar
            a = max(scores, key=lambda x: scores[x])
            if a in installed:
                picked = {a}
        return picked

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        key = normalize_key(utt)
        if key not in self.sightings:
            self.keys.append(key)
        self.sightings[key].append((t, tod))
        kind = infer_kind(utt)
        self.kind_sightings[kind].append((t, tod))
        for app in confirmed:
            self.app_hits[key][app].append((t, tod))
            self.kind_hits[kind][app].append((t, tod))
        self.global_top.update(confirmed)


# --- (b) Retrieval ----------------------------------------------------------

class LexicalRetrieval(Method):
    """Embed each past utterance (token + char-ngram TF, L2). kNN by cosine,
    weighted-vote the neighbors' confirmed sets, threshold at half the neighbor
    weight. Collapses paraphrases that share tokens/ngrams with NO hand-tuned τ.
    Pure stdlib -> on-device-trivial. The (b) direction, without a model."""
    name = "LexRetrieval"

    def __init__(self, k=6, use_tod=True):
        self.vecs = []      # (vec, confirmed_set, tod, t)
        self.k = k
        self.global_top = Counter()
        self.use_tod = use_tod

    def predict(self, utt, tod, installed, minutes, t):
        if not self.vecs:
            return set()
        q = featurize(utt)
        scored = []
        for (v, conf, vtod, vt) in self.vecs:
            s = cosine(q, v)
            if s <= 0:
                continue
            if self.use_tod and vtod != tod:
                s *= 0.6
            scored.append((s, conf))
        if not scored:
            return {a for a, _ in self.global_top.most_common(1)}
        scored.sort(key=lambda x: -x[0])
        top = scored[: self.k]
        total = sum(s for s, _ in top)
        if total <= 0:
            return set()
        votes = defaultdict(float)
        for s, conf in top:
            for a in conf:
                votes[a] += s
        return {a for a, w in votes.items() if w >= 0.5 * total and a in installed}

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.vecs.append((featurize(utt), set(confirmed), tod, t))
        self.global_top.update(confirmed)


class LexRetrievalPlusUsage(Method):
    """The champion candidate, fully on-device, no LLM anywhere: cosine retrieval
    over past confirmed sessions (drift-robust repeat handling) + the Spotlight
    use-count prior for genuine cold start (best-in-class first guess). When
    retrieval has no confident neighbor, defer to the grounded prior."""
    name = "Lex+Use"

    def __init__(self, k=6, use_tod=True):
        self.lex = LexicalRetrieval(k=k, use_tod=use_tod)
        self.use_count = {}

    def cold_start(self, use_count, site_history, installed, world=None):
        self.use_count = dict(use_count)

    def predict(self, utt, tod, installed, minutes, t):
        if self.lex.vecs:
            q = featurize(utt)
            best = max((cosine(q, v) for (v, _, _, _) in self.lex.vecs), default=0.0)
            if best >= 0.34:                  # a confident-enough neighbor exists
                return self.lex.predict(utt, tod, installed, minutes, t)
        return usage_prior_pick(utt, installed, self.use_count)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.lex.learn(utt, tod, confirmed, observed, kind_truth, t)


class SemanticOracle(Method):
    """UPPER BOUND on any perfect text embedder. Retrieval where two utterances
    of the SAME latent intent have similarity 1.0 (a perfect encoder would know
    they mean the same thing). The gap (SemanticOracle − LexRetrieval) is the
    MOST a real embedding model could ever buy us. Uses intent_id, supplied out
    of band purely to compute the bound — never available to a shippable method."""
    name = "SemOracle*"

    def __init__(self, k=6, use_tod=True):
        self.store = []     # (intent_id, vec, confirmed, tod, t)
        self.k = k
        self.global_top = Counter()
        self.use_tod = use_tod
        self._cur_intent = None    # set by harness right before predict/learn

    def set_intent(self, iid):
        self._cur_intent = iid

    def predict(self, utt, tod, installed, minutes, t):
        if not self.store:
            return set()
        q = featurize(utt)
        scored = []
        for (iid, v, conf, vtod, vt) in self.store:
            s = 1.0 if iid == self._cur_intent else cosine(q, v)
            if s <= 0:
                continue
            if self.use_tod and vtod != tod:
                s *= 0.6
            scored.append((s, conf))
        if not scored:
            return {a for a, _ in self.global_top.most_common(1)}
        scored.sort(key=lambda x: -x[0])
        top = scored[: self.k]
        total = sum(s for s, _ in top)
        votes = defaultdict(float)
        for s, conf in top:
            for a in conf:
                votes[a] += s
        return {a for a, w in votes.items() if w >= 0.5 * total and a in installed}

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.store.append((self._cur_intent, featurize(utt), set(confirmed), tod, t))
        self.global_top.update(confirmed)


class RealEmbedPlusUsage(Method):
    """A REALISTIC (non-oracle) neural encoder + the use-count cold prior. Models
    what Apple's on-device NLEmbedding could actually reach: it recovers paraphrase
    identity (two utterances of the same intent get similarity >= 0.80, which
    token-set Dice@0.6 structurally cannot — {code,parser} vs {build,parser}=0.5),
    BUT it is fooled by time-of-day collisions exactly like a real text encoder
    (identical utterances -> identical embedding -> cannot split by ToD). Uses the
    text-recoverable `cluster`, never the latent intent id. This is the honest
    'reachable' number for adding an embedding model; SemOracle+Use is its
    unattainable ceiling."""
    name = "RealEmbed+Use"

    FLOOR = 0.80

    def __init__(self, k=6, use_tod=True):
        self.store = []     # (cluster, vec, confirmed, tod, t)
        self.k = k
        self.use_tod = use_tod
        self.use_count = {}
        self._cluster = None

    def set_cluster(self, cid):
        self._cluster = cid

    def cold_start(self, use_count, site_history, installed, world=None):
        self.use_count = dict(use_count)

    def _retrieve(self, utt, tod, installed):
        if not self.store:
            return None
        q = featurize(utt)
        scored = []
        for (cid, v, conf, vtod, vt) in self.store:
            base = cosine(q, v)
            s = max(base, self.FLOOR) if cid == self._cluster else base
            if s <= 0:
                continue
            if self.use_tod and vtod != tod:
                s *= 0.6
            scored.append((s, conf))
        if not scored:
            return None
        best = max(s for s, _ in scored)
        if best < 0.34:
            return None
        scored.sort(key=lambda x: -x[0])
        top = scored[: self.k]
        total = sum(s for s, _ in top)
        votes = defaultdict(float)
        for s, conf in top:
            for a in conf:
                votes[a] += s
        return {a for a, w in votes.items() if w >= 0.5 * total and a in installed}

    def predict(self, utt, tod, installed, minutes, t):
        got = self._retrieve(utt, tod, installed)
        if got is not None:
            return got
        return usage_prior_pick(utt, installed, self.use_count)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.store.append((self._cluster, featurize(utt), set(confirmed), tod, t))


class SemOraclePlusUsage(Method):
    """The perfect-embedder ceiling WITH the same use-count cold prior as Lex+Use.
    Isolates the true value of a semantic model holding cold-start constant: if
    Lex+Use ~= this, a real embedding model buys essentially nothing over free
    lexical retrieval."""
    name = "SemOracle+Use"

    def __init__(self):
        self.sem = SemanticOracle()
        self.use_count = {}

    def set_intent(self, iid):
        self.sem.set_intent(iid)

    def cold_start(self, use_count, site_history, installed, world=None):
        self.use_count = dict(use_count)

    def predict(self, utt, tod, installed, minutes, t):
        if self.sem.store:
            q = featurize(utt)
            # confident if any same-intent neighbour (sim 1.0) or strong cosine
            best = max((1.0 if iid == self.sem._cur_intent else cosine(q, v)
                        for (iid, v, _, _, _) in self.sem.store), default=0.0)
            if best >= 0.34:
                return self.sem.predict(utt, tod, installed, minutes, t)
        return usage_prior_pick(utt, installed, self.use_count)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.sem.learn(utt, tod, confirmed, observed, kind_truth, t)


# --- (c) FM as cold-start prior only ---------------------------------------

class FMPriorOnly(Method):
    """Session-1 guess = the FM prior (famous app for the inferred category). A
    single correction permanently overrides it for that intent (exact + fuzzy
    memory). No frequency/recency aggregation — one correction = ground truth.
    This is 'the model seeds, the user overrides once'."""
    name = "FMPriorOnly"

    def __init__(self):
        self.by_key = {}
        self.keys = []

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        if key in self.by_key:
            return set(self.by_key[key]) & set(installed)
        toks = normalize_tokens(utt)
        best, best_s = None, TAU
        for k in self.keys:
            s = dice(toks, k.split())
            if s >= best_s:
                best, best_s = k, s
        if best is not None:
            return set(self.by_key[best]) & set(installed)
        return fm_prior_pick(utt, installed)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        key = normalize_key(utt)
        if key not in self.by_key:
            self.keys.append(key)
        self.by_key[key] = set(confirmed)   # one correction == permanent truth


# --- The FAIR FM: population-modal world knowledge (not macOS fame) -----------

class FMWorldKnowledge(Method):
    """The strongest fair model of the FM as a cold-start app-picker: instead of
    the macOS-famous app, it picks the POPULATION-MODAL tool for the inferred
    category — what a perfectly world-informed LLM knows most people use (e.g.
    'most coders use VSCode', not 'Xcode is the Apple default'). One correction
    permanently overrides it. This removes the 'you strawmanned the FM with fame'
    objection: even knowing the true population mode, the FM cannot know YOUR
    idiosyncratic pick."""
    name = "FMWorldKnow"

    def __init__(self):
        self.by_key = {}
        self.keys = []
        self.world = {}

    def cold_start(self, use_count, site_history, installed, world=None):
        self.world = dict(world or {})

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        if key in self.by_key:
            return set(self.by_key[key]) & set(installed)
        toks = normalize_tokens(utt)
        best, best_s = None, TAU
        for k in self.keys:
            s = dice(toks, k.split())
            if s >= best_s:
                best, best_s = k, s
        if best is not None:
            return set(self.by_key[best]) & set(installed)
        cat = infer_category(utt)
        modal = self.world.get(cat)
        if modal and modal in installed:
            return {modal}
        return fm_prior_pick(utt, installed)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        key = normalize_key(utt)
        if key not in self.by_key:
            self.keys.append(key)
        self.by_key[key] = set(confirmed)


# --- Grounded cold-start prior: Spotlight use-count instead of the FM ---------

class UsagePriorOnly(Method):
    """Same shape as FMPriorOnly, but the cold-start guess is the behavior-
    grounded use-count prior (your most-used installed app in the category)
    rather than the famous app. Tests whether the on-device metadata prior beats
    the language-model prior at cold start. No LLM anywhere."""
    name = "UsagePriorOnly"

    def __init__(self):
        self.by_key = {}
        self.keys = []
        self.use_count = {}

    def cold_start(self, use_count, site_history, installed, world=None):
        self.use_count = dict(use_count)

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        if key in self.by_key:
            return set(self.by_key[key]) & set(installed)
        toks = normalize_tokens(utt)
        best, best_s = None, TAU
        for k in self.keys:
            s = dice(toks, k.split())
            if s >= best_s:
                best, best_s = k, s
        if best is not None:
            return set(self.by_key[best]) & set(installed)
        return usage_prior_pick(utt, installed, self.use_count)

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        key = normalize_key(utt)
        if key not in self.by_key:
            self.keys.append(key)
        self.by_key[key] = set(confirmed)


class BehavioralPlusUsage(Method):
    """Behavioral memory + use-count cold-start prior. The fully-grounded,
    no-LLM-anywhere candidate: watch live for steady state, lean on Spotlight
    use-count for the very first sighting. Compare vs Behavioral+FM."""
    name = "Behavioral+Use"

    def __init__(self):
        self.b = BehavioralMemory()
        self.use_count = {}

    def cold_start(self, use_count, site_history, installed, world=None):
        self.use_count = dict(use_count)

    def predict(self, utt, tod, installed, minutes, t):
        b = self.b
        key = normalize_key(utt)
        scores = b._score_from(b.app_hits, b.sightings, key, tod, t)
        if scores is None:
            toks = normalize_tokens(utt)
            best, best_s = None, TAU
            for k in b.keys:
                s = dice(toks, k.split())
                if s >= best_s:
                    best, best_s = k, s
            if best is not None:
                scores = b._score_from(b.app_hits, b.sightings, best, tod, t)
        if scores is None:
            kind = infer_kind(utt)
            scores = b._score_from(b.kind_hits, b.kind_sightings, kind, tod, t)
        if scores is None:
            return usage_prior_pick(utt, installed, self.use_count)   # grounded cold start
        picked = {a for a, sc in scores.items() if sc >= 0.5 and a in installed}
        if not picked and scores:
            a = max(scores, key=lambda x: scores[x])
            if a in installed:
                picked = {a}
        return picked

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.b.learn(utt, tod, confirmed, observed, kind_truth, t)


# --- (e) Behavioral + FM cold-start prior (the deletable-crutch steelman) ----

class BehavioralPlusFMColdStart(Method):
    """Behavioral memory, BUT on a genuine cold start (no exact/fuzzy/kind
    evidence) fall back to the FM prior instead of the global-top guess. This
    isolates the FM's entire contribution to the first sighting of novel intents.
    Compare vs Behavioral: the delta is exactly what the model buys you."""
    name = "Behavioral+FM"

    def __init__(self):
        self.b = BehavioralMemory()

    def predict(self, utt, tod, installed, minutes, t):
        key = normalize_key(utt)
        scores = self.b._score_from(self.b.app_hits, self.b.sightings, key, tod, t)
        if scores is None:
            toks = normalize_tokens(utt)
            best, best_s = None, TAU
            for k in self.b.keys:
                s = dice(toks, k.split())
                if s >= best_s:
                    best, best_s = k, s
            if best is not None:
                scores = self.b._score_from(self.b.app_hits, self.b.sightings, best, tod, t)
        if scores is None:
            kind = infer_kind(utt)
            scores = self.b._score_from(self.b.kind_hits, self.b.kind_sightings, kind, tod, t)
        if scores is None:
            return fm_prior_pick(utt, installed)        # <-- the only change vs Behavioral
        picked = {a for a, sc in scores.items() if sc >= 0.5 and a in installed}
        if not picked and scores:
            a = max(scores, key=lambda x: scores[x])
            if a in installed:
                picked = {a}
        return picked

    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        self.b.learn(utt, tod, confirmed, observed, kind_truth, t)


# Registry of the methods the harness races (Oracle handled specially).
def default_methods():
    return [
        GlobalTop(),
        MostRecent(),
        LastTimeSimilarWords(),
        CurrentSystem(),
        FMPriorOnly(),
        FMWorldKnowledge(),
        UsagePriorOnly(),
        BehavioralMemory(),
        LexicalRetrieval(),
        BehavioralPlusFMColdStart(),
        BehavioralPlusUsage(),
        LexRetrievalPlusUsage(),
        RealEmbedPlusUsage(),
        SemanticOracle(),
        SemOraclePlusUsage(),
    ]
