"""
harness.py — online, streaming evaluation of every method on the SAME stream.

For each person, sessions arrive in temporal order. Per session, per method:
  1. predict a lane (app set) from the utterance + time-of-day + installed apps;
  2. score corrections = |prediction Δ true_tools|  (the edits the user must make);
  3. hand back the CONFIRMED set (= true_tools, what the user accepts) so the
     method learns. Methods also receive the noisy realized_opens for variants.

Metrics (the brutal ones Daan asked for):
  - CtC   : corrections-to-convergence — for each recurring intent, the sighting
            index at which corrections first hit 0 AND stay 0. Median across intents.
  - S2-zero: of intents seen >=2x, the fraction whose 2nd sighting needed 0 edits.
  - cum   : cumulative corrections over the whole stream (total user friction).
  - cold  : mean corrections on first-ever sighting of an intent (prior's job).
  - steady: mean corrections at sightings >=4 (residual friction after learning).
  - beats : cumulative-correction ratio vs the LastTime~Words baseline (<1 = better).

Run:
  python3 harness.py                      # headline table, default config
  python3 harness.py --people 200 --sessions 80
  python3 harness.py --json               # machine-readable (for sweeps)
"""

from __future__ import annotations

import argparse
import json
import statistics
from collections import defaultdict

import sim
import methods as M


def sym_diff(pred: set, truth: set) -> int:
    return len(pred ^ truth)


def run_person(person, method_factories, world=None):
    """Returns per-method records: list of dicts per session."""
    insts = frozenset(person.installed)
    records = {name: [] for name in method_factories}
    instances = {name: f() for name, f in method_factories.items()}
    for name, m in instances.items():
        if name != "Oracle":
            m.cold_start(person.app_use_count, person.site_history, insts, world)

    for t, s in enumerate(person.sessions):
        for name, m in instances.items():
            if name == "Oracle":
                corr = 0
            else:
                if hasattr(m, "set_intent"):
                    m.set_intent(s.intent_id)
                if hasattr(m, "set_cluster"):
                    m.set_cluster(s.cluster)
                pred = m.predict(s.utterance, s.tod, insts, s.stated_minutes, t)
                corr = sym_diff(pred, set(s.true_tools))
            records[name].append({
                "intent": s.intent_id, "sighting": s.sighting, "corr": corr,
                "cold": s.intent_id.find("COLD") >= 0,
            })
            if name != "Oracle":
                m.learn(s.utterance, s.tod, set(s.true_tools), set(s.realized_opens), s.kind, t)
    return records


def convergence_for_intent(seq):
    """seq: list of (sighting, corr) for one recurring intent, in order.
    Return the sighting at which corr first becomes 0 and stays 0 thereafter,
    or None if it never converges (censored)."""
    # walk from the end: find the last non-zero, convergence is the next sighting
    last_nonzero_idx = -1
    for i, (sight, corr) in enumerate(seq):
        if corr != 0:
            last_nonzero_idx = i
    if last_nonzero_idx == -1:
        return seq[0][0]                  # converged from the very first sighting
    if last_nonzero_idx == len(seq) - 1:
        return None                       # still being corrected at the end
    return seq[last_nonzero_idx + 1][0]   # first stable-zero sighting


def aggregate(all_records, method_names):
    """all_records: list over people of {name: [session dicts]}."""
    out = {}
    for name in method_names:
        cum = 0
        cold_corrs = []
        steady_corrs = []
        ctc_list = []
        s2_hits, s2_total = 0, 0
        per_sighting = defaultdict(list)   # sighting -> [corr] (capped buckets)

        for rec in all_records:
            sessions = rec[name]
            # group by intent for convergence + s2
            by_intent = defaultdict(list)
            for r in sessions:
                cum += r["corr"]
                if r["cold"] or r["sighting"] == 1:
                    cold_corrs.append(r["corr"])
                if r["sighting"] >= 4:
                    steady_corrs.append(r["corr"])
                b = min(r["sighting"], 6)
                per_sighting[b].append(r["corr"])
                if not r["cold"]:
                    by_intent[r["intent"]].append((r["sighting"], r["corr"]))

            for iid, seq in by_intent.items():
                seq.sort()
                if len(seq) >= 2:
                    s2_total += 1
                    # corr at the 2nd sighting
                    for sight, corr in seq:
                        if sight == 2:
                            if corr == 0:
                                s2_hits += 1
                            break
                    c = convergence_for_intent(seq)
                    if c is not None:
                        ctc_list.append(c)
                    else:
                        ctc_list.append(99)   # censored = never converged

        out[name] = {
            "cum": cum,
            "cold": round(statistics.mean(cold_corrs), 3) if cold_corrs else 0.0,
            "steady": round(statistics.mean(steady_corrs), 3) if steady_corrs else 0.0,
            "ctc_median": statistics.median(ctc_list) if ctc_list else None,
            "ctc_mean": round(statistics.mean(ctc_list), 2) if ctc_list else None,
            "s2_zero": round(s2_hits / s2_total, 3) if s2_total else None,
            "per_sighting": {k: round(statistics.mean(v), 3) for k, v in sorted(per_sighting.items())},
            "n_intents_converged_le3": sum(1 for c in ctc_list if c <= 3),
            "n_intents_total": len(ctc_list),
        }
    return out


def make_factories():
    """name -> zero-arg factory (fresh instance per person)."""
    protos = M.default_methods()
    facs = {m.name: (lambda cls=type(m): cls()) for m in protos}
    facs["Oracle"] = lambda: M.Oracle()
    return facs


def population_modal(pop):
    """category -> the single most common true tool across the whole population.
    This is the 'world knowledge' a perfectly-informed LLM would have: what most
    people actually use for that category (not the macOS-famous default)."""
    from collections import Counter
    by_cat = defaultdict(Counter)
    for person in pop:
        for it in person.intents:
            for app in it.true_tools:
                by_cat[it.category][app] += 1
    return {cat: c.most_common(1)[0][0] for cat, c in by_cat.items() if c}


def run(cfg: sim.SimConfig, n_people: int, seed: int):
    facs = make_factories()
    names = list(facs.keys())
    pop = sim.make_population(n_people, cfg, seed=seed)
    world = population_modal(pop)
    all_records = [run_person(p, facs, world) for p in pop]
    return aggregate(all_records, names), names


HEADLINE_ORDER = [
    "Oracle", "GlobalTop", "MostRecent", "LastTime~Words", "CurrentSystem",
    "FMPriorOnly", "FMWorldKnow", "UsagePriorOnly", "Behavioral", "LexRetrieval",
    "Behavioral+FM", "Behavioral+Use", "Lex+Use", "RealEmbed+Use",
    "SemOracle*", "SemOracle+Use",
]


def print_table(agg, baseline="LastTime~Words"):
    base_cum = agg[baseline]["cum"] or 1
    cols = ["method", "cum", "vs base", "cold", "S2-zero", "CtC med", "conv<=3", "steady"]
    rows = []
    for name in HEADLINE_ORDER:
        if name not in agg:
            continue
        a = agg[name]
        ratio = a["cum"] / base_cum
        conv = f"{a['n_intents_converged_le3']}/{a['n_intents_total']}"
        rows.append([
            name, str(a["cum"]), f"{ratio:.2f}", f"{a['cold']:.2f}",
            "-" if a["s2_zero"] is None else f"{a['s2_zero']:.2f}",
            "-" if a["ctc_median"] is None else f"{a['ctc_median']:.0f}",
            conv, f"{a['steady']:.2f}",
        ])
    widths = [max(len(str(r[i])) for r in ([cols] + rows)) for i in range(len(cols))]
    def fmt(r): return "  ".join(str(c).ljust(widths[i]) for i, c in enumerate(r))
    print(fmt(cols))
    print("  ".join("-" * w for w in widths))
    for r in rows:
        print(fmt(r))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--people", type=int, default=120)
    ap.add_argument("--sessions", type=int, default=60)
    ap.add_argument("--intents", type=int, default=8)
    ap.add_argument("--obvious", type=float, default=0.35)
    ap.add_argument("--noise", type=float, default=0.20)
    ap.add_argument("--omit", type=float, default=0.15)
    ap.add_argument("--drift", type=float, default=0.0)
    ap.add_argument("--collision", type=float, default=0.15)
    ap.add_argument("--coldfrac", type=float, default=0.12)
    ap.add_argument("--ucrel", type=float, default=0.85, help="use-count reliability")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    cfg = sim.SimConfig(
        n_intents=args.intents, n_sessions=args.sessions, obvious_frac=args.obvious,
        noise_prob=args.noise, omit_prob=args.omit, drift_prob=args.drift,
        collision_frac=args.collision, cold_start_frac=args.coldfrac,
        usecount_reliability=args.ucrel,
    )
    agg, names = run(cfg, args.people, args.seed)
    if args.json:
        print(json.dumps({"config": vars(args), "results": agg}, indent=2))
    else:
        print(f"\n# personalization bench — {args.people} people × {args.sessions} sessions, "
              f"{args.intents} intents, obvious={args.obvious}, noise={args.noise}, "
              f"omit={args.omit}, drift={args.drift}, collision={args.collision}, cold={args.coldfrac}\n")
        print_table(agg)
        print("\nlower cum/cold/steady = better; S2-zero & conv = higher better; "
              "CtC med = median sighting where a repeat intent stops needing edits.")


if __name__ == "__main__":
    main()
