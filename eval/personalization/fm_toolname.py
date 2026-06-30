"""
fm_toolname.py — the strongest FM steelman: language CAN carry the app signal if
the utterance ever names the idiosyncratic tool ("vscode the parser", "fix it in
cursor"). A real FM extracts that; a use-count prior can't reason about phrasing.

We inject the true tool's name into the utterance with probability p (per session),
add an FM-style method that picks any installed app named in the utterance (this is
what an LLM trivially does, and so does a regex), and race it through the real
harness against Lex+Use. We sweep p to find the crossover where reading words wins.
"""
from __future__ import annotations
import statistics
import sim
import methods as M
from harness import run_person, aggregate

ORIG_MAKE = sim.make_utterance
NAME_PROB = 0.0

# pretty names that could appear in an utterance, lowercased
def _spoken(app):
    return app.replace(" (web)", "").lower()

def patched_make(intent, rng, cfg):
    text, minutes = ORIG_MAKE(intent, rng, cfg)
    if rng.random() < NAME_PROB and intent.true_tools:
        tool = rng.choice(sorted(intent.true_tools))
        text = text + " in " + _spoken(tool)
    return text, minutes


class FMToolNameExtractor(M.Method):
    """FM/regex cold prior: if the utterance names an installed app, pick it;
    else fall back to the famous-category prior. One correction memorizes."""
    name = "FMToolName"
    def __init__(self):
        self.by_key = {}; self.keys = []
    def _extract(self, utt, installed):
        low = utt.lower()
        hits = {a for a in installed if _spoken(a) in low and len(_spoken(a)) >= 3}
        return hits
    def predict(self, utt, tod, installed, minutes, t):
        key = M.normalize_key(utt)
        if key in self.by_key:
            return set(self.by_key[key]) & set(installed)
        toks = M.normalize_tokens(utt)
        best, best_s = None, M.TAU
        for k in self.keys:
            s = M.dice(toks, k.split())
            if s >= best_s:
                best, best_s = k, s
        if best is not None:
            return set(self.by_key[best]) & set(installed)
        named = self._extract(utt, installed)
        if named:
            return named
        return M.fm_prior_pick(utt, installed)
    def learn(self, utt, tod, confirmed, observed, kind_truth, t):
        key = M.normalize_key(utt)
        if key not in self.by_key:
            self.keys.append(key)
        self.by_key[key] = set(confirmed)


def make_factories():
    protos = [M.LastTimeSimilarWords(), M.FMPriorOnly(), FMToolNameExtractor(),
              M.UsagePriorOnly(), M.LexicalRetrieval(), M.LexRetrievalPlusUsage()]
    facs = {m.name: (lambda cls=type(m): cls()) for m in protos}
    return facs


def run_sweep(name_probs, n_people=120, sessions=60, seed=7):
    global NAME_PROB
    sim.make_utterance = patched_make
    facs = make_factories()
    names = list(facs.keys())
    print(f"\n# tool-naming sensitivity — {n_people}p x {sessions}s, cum normalized to LastTime~Words=1.00")
    print(f"{'nameP':>6} | " + " | ".join(f"{n:>14}" for n in names if n != 'LastTime~Words'))
    print("-" * 90)
    for p in name_probs:
        NAME_PROB = p
        cfg = sim.SimConfig(n_sessions=sessions)
        pop = sim.make_population(n_people, cfg, seed=seed)
        recs = [run_person(pp, facs) for pp in pop]
        agg = aggregate(recs, names)
        base = agg["LastTime~Words"]["cum"] or 1
        cells = []
        for n in names:
            if n == "LastTime~Words":
                continue
            cells.append(f"{agg[n]['cum']/base:4.2f} c{agg[n]['cold']:4.2f}")
        print(f"{p:>6.2f} | " + " | ".join(f"{c:>14}" for c in cells))
    sim.make_utterance = ORIG_MAKE


if __name__ == "__main__":
    run_sweep([0.0, 0.1, 0.25, 0.5, 0.75, 1.0])
