"""
fm_steelman.py — adversarial probe: how strong can a FAME-based (language-only)
prior get at COLD START, and does perfect language understanding close the gap to
the behavioral (use-count) prior?

We measure, on the FIRST sighting of each intent (the only place a cold prior
acts), the mean symmetric-diff corrections for fame priors of increasing strength:
  inferred-cat top1   = the shipped FMPriorOnly cold guess
  TRUE-cat top1       = perfect NLP (oracle category), still picks the famous app
  TRUE-cat top2/top3  = perfect NLP + reach for more of the category
  usage prior         = the on-device behavioral prior (no language model)
  usage prior (oracle-cat) = behavioral prior WITH perfect NLP

If TRUE-cat fame priors still lose to the usage prior, the ceiling is real: the
residual signal is not in the words, so no language model can recover it.
"""
from __future__ import annotations
import statistics
from collections import defaultdict

import sim
import methods as M


def fame_pick(cat, installed, topk):
    cands = [a for a in sim.CATEGORY_APPS.get(cat, []) if a in installed]
    return set(cands[:topk])


def usage_pick_cat(cat, installed, use_count, blend_fame=False):
    cands = [a for a in sim.CATEGORY_APPS.get(cat, []) if a in installed]
    if not cands:
        return set()
    ranked = sorted(cands, key=lambda a: use_count.get(a, 0), reverse=True)
    top = ranked[0]
    top_c = use_count.get(top, 0)
    if top_c <= 0:
        return set(cands[:1])
    out = {top}
    for a in ranked[1:]:
        if use_count.get(a, 0) >= 0.5 * top_c:
            out.add(a)
        else:
            break
    return out


def run(n_people=150, sessions=60, obvious=0.35, ucrel=0.85, coldfrac=0.12,
        idiosyncrasy=1.0, seed=7, name_tool_prob=0.0):
    cfg = sim.SimConfig(n_sessions=sessions, obvious_frac=obvious,
                        usecount_reliability=ucrel, cold_start_frac=coldfrac,
                        idiosyncrasy=idiosyncrasy)
    pop = sim.make_population(n_people, cfg, seed=seed)

    # map every intent_id -> true category (recurring + cold, reconstructed below)
    variants = ["infer_top1", "true_top1", "true_top2", "true_top3",
                "usage_infer", "usage_true", "nlp_match_rate"]
    cold = {v: [] for v in variants}
    # also track category-inference accuracy
    cat_correct = []

    for person in pop:
        cat_of = {it.id: it.category for it in person.intents}
        # cold intents aren't stored; recover their category from the session's kind
        # by reading true_tools' category membership.
        uc = person.app_use_count
        seen = set()
        for s in person.sessions:
            if s.sighting != 1:
                continue
            inst = person.installed
            # recover true category: the category whose app list contains a true tool
            true_cat = cat_of.get(s.intent_id)
            if true_cat is None:
                # cold one-off: infer from true_tools membership
                true_cat = _cat_of_tools(s.true_tools) or M.infer_category(s.utterance)
            inferred = M.infer_category(s.utterance)
            cat_correct.append(1.0 if inferred == true_cat else 0.0)

            truth = set(s.true_tools)
            cold["infer_top1"].append(len(fame_pick(inferred, inst, 1) ^ truth))
            cold["true_top1"].append(len(fame_pick(true_cat, inst, 1) ^ truth))
            cold["true_top2"].append(len(fame_pick(true_cat, inst, 2) ^ truth))
            cold["true_top3"].append(len(fame_pick(true_cat, inst, 3) ^ truth))
            cold["usage_infer"].append(len(usage_pick_cat(inferred, inst, uc) ^ truth))
            cold["usage_true"].append(len(usage_pick_cat(true_cat, inst, uc) ^ truth))

    print(f"\n# FM steelman cold-start probe — {n_people}p x {sessions}s "
          f"obvious={obvious} ucrel={ucrel} idiosyncrasy={idiosyncrasy}")
    print(f"category-inference accuracy (infer vs TRUE): {statistics.mean(cat_correct):.3f}")
    print(f"{'variant':>14} | mean cold corrections (lower=better)")
    print("-" * 50)
    for v in ["infer_top1", "true_top1", "true_top2", "true_top3", "usage_infer", "usage_true"]:
        print(f"{v:>14} | {statistics.mean(cold[v]):.3f}")


def _cat_of_tools(tools):
    for cat, apps in sim.CATEGORY_APPS.items():
        if any(t in apps for t in tools):
            return cat
    return None


if __name__ == "__main__":
    import sys
    run()
    print("\n=== obvious=1.0 (FM home turf) ===")
    run(obvious=1.0)
    print("\n=== ucrel=0.0 (use-count lies) ===")
    run(ucrel=0.0)


def run_population_prior(n_people=150, sessions=60, obvious=0.35, ucrel=0.85, seed=7):
    """Steelman the FM's WORLD KNOWLEDGE: instead of fame (list head), give it the
    population-modal tool per category (what most users in the world actually use).
    This is the best a population-trained LLM could know without per-user data."""
    cfg = sim.SimConfig(n_sessions=sessions, obvious_frac=obvious, usecount_reliability=ucrel)
    pop = sim.make_population(n_people, cfg, seed=seed)
    # learn the population-modal tool per category from the ground truth
    from collections import Counter
    cat_counter = {c: Counter() for c in sim.CATEGORY_APPS}
    for person in pop:
        for it in person.intents:
            for tool in it.true_tools:
                if tool in sim.CATEGORY_APPS[it.category]:
                    cat_counter[it.category][tool] += 1
    modal = {c: [a for a, _ in cnt.most_common()] for c, cnt in cat_counter.items()}

    cold = {"fame_top1": [], "popmodal_top1": [], "popmodal_top2": [], "usage": []}
    cat_of = {}
    for person in pop:
        for it in person.intents:
            cat_of[it.id] = it.category
        uc = person.app_use_count
        for s in person.sessions:
            if s.sighting != 1:
                continue
            inst = person.installed
            tc = cat_of.get(s.intent_id) or _cat_of_tools(s.true_tools) or M.infer_category(s.utterance)
            truth = set(s.true_tools)
            fame = [a for a in sim.CATEGORY_APPS.get(tc, []) if a in inst]
            pm = [a for a in modal.get(tc, []) if a in inst]
            cold["fame_top1"].append(len(set(fame[:1]) ^ truth))
            cold["popmodal_top1"].append(len(set(pm[:1]) ^ truth))
            cold["popmodal_top2"].append(len(set(pm[:2]) ^ truth))
            cold["usage"].append(len(usage_pick_cat(tc, inst, uc) ^ truth))
    print(f"\n# population-modal FM steelman (perfect category) obvious={obvious} ucrel={ucrel}")
    for v in ["fame_top1", "popmodal_top1", "popmodal_top2", "usage"]:
        print(f"{v:>14} | {statistics.mean(cold[v]):.3f}")


run_population_prior()
run_population_prior(obvious=1.0)
