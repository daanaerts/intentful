"""
sites.py — the WEBSITE cold-start channel (Daan's new idea + ADR-0015).

Unlike apps, websites have a retrospective signal at install: the browser-history
DB (Chrome readable with no prompt; Safari behind FDA — both verified on Daan's
machine). The question this answers with numbers:

  Does reading browser history beat an LLM "generic sites for this category" seed
  at cold start — and how much does it actually solve?

The honest catch this models: browser history is UNLABELED. It is a flat list of
(domain, timestamp). It tells you WHICH sites you use, not WHICH INTENT they
belong to. So history is a strong *global/category* prior but per-intent precision
still needs either time-of-day correlation or the live in-app confirm loop — the
same watch-the-behavior story as apps. We measure all three:

  FMSiteSeed     : the AI-SHAPING §5 cold-start — generic popular sites per category.
  HistoryRecall  : rank the user's actual history sites, filtered by category + ToD.
  LiveLearn      : no history; learn per-intent sites only from in-app confirmations.
  History+Live   : history cold start, then live learning refines per intent.

Metric: corrections (symmetric set difference) on the SITE sub-lane, by sighting.
"""

from __future__ import annotations

import random
import statistics
from collections import defaultdict

import methods as M

# category -> (generic famous sites, idiosyncratic long-tail sites). The "trap"
# for sites: the famous site is NOT what an idiosyncratic user actually uses.
CATEGORY_SITES = {
    "weather":  (["weather.com", "accuweather.com"],
                 ["buienradar.nl", "windy.com", "yr.no", "meteoblue.com"]),
    "travel":   (["booking.com", "expedia.com"],
                 ["skyscanner.net", "seat61.com", "rome2rio.com", "flightradar24.com"]),
    "research": (["google.com", "wikipedia.org"],
                 ["arxiv.org", "news.ycombinator.com", "lesswrong.com", "gwern.net", "stackoverflow.com"]),
    "shopping": (["amazon.com", "ebay.com"],
                 ["marktplaats.nl", "bol.com", "etsy.com", "coolblue.nl"]),
    "finance":  (["google.com", "yahoo.com"],
                 ["ing.nl", "revolut.com", "morningstar.com", "boards.fool.com"]),
    "dev":      (["github.com", "stackoverflow.com"],
                 ["developer.apple.com", "swiftpackageindex.com", "pointfree.co", "hackingwithswift.com"]),
}
CATS = list(CATEGORY_SITES)
TOD = ["morning", "afternoon", "evening", "night"]

KEYWORDS = {
    "weather": ["weather", "rain", "forecast", "buienradar"],
    "travel": ["holiday", "trip", "flight", "book", "travel", "vacation"],
    "research": ["research", "read", "look", "study", "learn", "docs"],
    "shopping": ["buy", "order", "shop", "shopping", "present", "gift"],
    "finance": ["invest", "stocks", "budget", "bank", "portfolio", "taxes"],
    "dev": ["code", "swift", "api", "debug", "build", "docs"],
}
VERBS = {
    "weather": ["check the weather", "is it going to rain", "look at the forecast"],
    "travel": ["plan the holiday", "book a trip", "look at flights"],
    "research": ["research {e}", "read up on {e}", "look into {e}"],
    "shopping": ["buy {e}", "order {e}", "shop for {e}"],
    "finance": ["check the portfolio", "rebalance investments", "look at the budget"],
    "dev": ["read the {e} docs", "look up {e}", "debug {e}"],
}
ENT = {
    "weather": [""], "travel": [""], "research": ["swiftui", "aphantasia", "vector search"],
    "shopping": ["a present", "running shoes", "a gift"], "finance": [""],
    "dev": ["swiftui", "foundation models", "networkextension"],
}


def infer_cat(utt):
    low = utt.lower()
    best, sc = "research", 0
    for c, kws in KEYWORDS.items():
        s = sum(1 for k in kws if k in low)
        if s > sc:
            best, sc = c, s
    return best


def make_person_sites(pid, rng, n_intents=6, obvious_frac=0.3):
    intents = []
    for i in range(n_intents):
        cat = rng.choice(CATS)
        generic, longtail = CATEGORY_SITES[cat]
        obvious = rng.random() < obvious_frac
        if obvious:
            true_sites = frozenset(generic[:1] + (rng.sample(longtail, 1) if rng.random() < 0.3 else []))
        else:
            k = rng.randint(1, 3)
            true_sites = frozenset(rng.sample(longtail, min(k, len(longtail))))
        tod = rng.choice(TOD)
        weight = 1.0 / ((i + 1) ** 1.1)
        intents.append(dict(id=f"{pid}-S{i}", cat=cat, true=true_sites, tod=tod,
                            weight=weight, obvious=obvious))
    # cold browser history: retrospective visits to the true sites, weighted, + noise
    history = []  # (domain, tod)
    for it in intents:
        n = int(round(it["weight"] * 60))
        for _ in range(n):
            for d in it["true"]:
                history.append((d, it["tod"] if rng.random() < 0.75 else rng.choice(TOD)))
    # noise: famous sites the user occasionally hits but doesn't use for these intents
    allgeneric = [g for (gs, _) in CATEGORY_SITES.values() for g in gs]
    for _ in range(int(0.5 * len(history))):
        history.append((rng.choice(allgeneric), rng.choice(TOD)))
    rng.shuffle(history)
    return intents, history


def gen_sessions(intents, rng, n=40):
    weights = [it["weight"] for it in intents]
    tot = sum(weights)
    probs = [w / tot for w in weights]
    sight = defaultdict(int)
    out = []
    for _ in range(n):
        r = rng.random(); acc = 0; chosen = intents[-1]
        for it, p in zip(intents, probs):
            acc += p
            if r <= acc:
                chosen = it; break
        sight[chosen["id"]] += 1
        cat = chosen["cat"]
        tmpl = rng.choice(VERBS[cat])
        utt = tmpl.replace("{e}", rng.choice(ENT[cat]) or "it")
        tod = chosen["tod"] if rng.random() < 0.8 else rng.choice(TOD)
        out.append(dict(id=chosen["id"], utt=utt, cat=cat, tod=tod,
                        true=chosen["true"], sighting=sight[chosen["id"]]))
    return out


# ---- methods -------------------------------------------------------------

class FMSiteSeed:
    name = "FMSiteSeed"
    def cold(self, history): pass
    def predict(self, utt, tod):
        cat = infer_cat(utt)
        return set(CATEGORY_SITES.get(cat, ([], []))[0][:2])   # generic famous sites
    def learn(self, utt, tod, true): pass


class HistoryRecall:
    """Cold-start from browser history: per (category-ish via ToD) rank sites by
    frequency × ToD-match. UNLABELED — can only use ToD to localize per intent."""
    name = "HistoryRecall"
    def __init__(self): self.by_tod = defaultdict(lambda: defaultdict(float)); self.glob = defaultdict(float)
    def cold(self, history):
        for (d, tod) in history:
            self.by_tod[tod][d] += 1.0
            self.glob[d] += 1.0
    def predict(self, utt, tod):
        # the sites you visit most AT THIS TIME OF DAY (best per-intent proxy
        # available from unlabeled history). Threshold at half the top weight.
        cand = self.by_tod.get(tod, self.glob)
        if not cand: return set()
        top = max(cand.values())
        return {d for d, w in cand.items() if w >= 0.55 * top}
    def learn(self, utt, tod, true): pass


class LiveLearn:
    """No history. Learn per-intent sites only from in-app confirmations (cosine
    retrieval over utterances, like the app channel's LexRetrieval)."""
    name = "LiveLearn"
    def __init__(self): self.lex = M.LexicalRetrieval(k=5)
    def cold(self, history): pass
    def predict(self, utt, tod):
        return self.lex.predict(utt, tod, frozenset(_ALL_SITES), 0, len(self.lex.vecs))
    def learn(self, utt, tod, true):
        self.lex.learn(utt, tod, set(true), set(true), "x", len(self.lex.vecs))


class HistoryPlusLive:
    """History cold start, then live learning takes over once an intent recurs."""
    name = "History+Live"
    def __init__(self): self.h = HistoryRecall(); self.l = LiveLearn()
    def cold(self, history): self.h.cold(history)
    def predict(self, utt, tod):
        if self.l.lex.vecs:
            q = M.featurize(utt)
            best = max((M.cosine(q, v) for (v, _, _, _) in self.l.lex.vecs), default=0)
            if best >= 0.34:
                return self.l.predict(utt, tod)
        return self.h.predict(utt, tod)
    def learn(self, utt, tod, true): self.l.learn(utt, tod, true)


_ALL_SITES = [s for (g, lt) in CATEGORY_SITES.values() for s in (g + lt)]


def run(n_people=200, seed=0):
    methods = ["FMSiteSeed", "HistoryRecall", "LiveLearn", "History+Live"]
    cold_corr = {m: [] for m in methods}      # sighting==1
    cum = {m: 0 for m in methods}
    s2 = {m: [0, 0] for m in methods}         # [hits, total] at sighting 2
    by_sight = {m: defaultdict(list) for m in methods}
    rng = random.Random(seed)
    for pi in range(n_people):
        prng = random.Random(seed * 7919 + pi)
        intents, history = make_person_sites(f"P{pi}", prng)
        sessions = gen_sessions(intents, prng)
        insts = {
            "FMSiteSeed": FMSiteSeed(), "HistoryRecall": HistoryRecall(),
            "LiveLearn": LiveLearn(), "History+Live": HistoryPlusLive(),
        }
        for m in insts.values():
            m.cold(history)
        for s in sessions:
            for name, m in insts.items():
                pred = m.predict(s["utt"], s["tod"])
                corr = len(pred ^ set(s["true"]))
                cum[name] += corr
                by_sight[name][min(s["sighting"], 5)].append(corr)
                if s["sighting"] == 1:
                    cold_corr[name].append(corr)
                if s["sighting"] == 2:
                    s2[name][1] += 1
                    if corr == 0:
                        s2[name][0] += 1
                m.learn(s["utt"], s["tod"], set(s["true"]))
    print(f"\n# website cold-start bench — {n_people} people, {seed=}")
    print(f"{'method':>14} | {'cum':>6} | {'cold(s1)':>8} | {'S2-zero':>7} | per-sighting mean corrections (s1..s5)")
    print("-" * 92)
    for m in methods:
        ps = "  ".join(f"{statistics.mean(by_sight[m][k]):.2f}" if by_sight[m][k] else "-" for k in range(1, 6))
        s2r = s2[m][0] / s2[m][1] if s2[m][1] else 0
        print(f"{m:>14} | {cum[m]:>6} | {statistics.mean(cold_corr[m]):>8.2f} | {s2r:>7.2f} | {ps}")
    print("\nlower cum/cold = better; S2-zero & per-sighting drop = faster convergence")


if __name__ == "__main__":
    run()
