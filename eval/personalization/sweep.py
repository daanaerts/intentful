"""
sweep.py — stress-test the conclusion. The headline result is only worth
anything if it survives parameter changes. Each sweep moves ONE axis and reports
cumulative friction (normalized to the dumb LastTime~Words baseline = 1.00) for
the methods that matter, averaged over several seeds.

The axes are chosen to find where the LLM/FM SHOULD win (be honest about the
boundary) and where the grounded-prior win could be an artifact:
  - obvious      : fraction of intents whose true tool IS the famous app (FM's home turf)
  - coldfrac     : fraction of sessions that are brand-new one-offs (learning can't help)
  - ucrel        : use-count reliability (does the grounded prior collapse if metadata lies?)
  - drift        : tool-switching rate (override priors should break; recency should hold)
  - noise        : spurious-open rate
  - intents      : number of distinct recurring intents (lower recurrence = harder)

Run:  python3 sweep.py            # all sweeps
      python3 sweep.py obvious    # one axis
"""

from __future__ import annotations

import sys
import statistics

import sim
from harness import run, make_factories

SEEDS = [1, 2, 3, 4, 5]
PEOPLE = 80

# the methods we report (compact). baseline normalizes the rest.
SHOW = ["FMWorldKnow", "UsagePriorOnly", "Behavioral", "LexRetrieval",
        "Lex+Use", "RealEmbed+Use", "SemOracle+Use"]
BASE = "LastTime~Words"


def one_config(base_kwargs, **override):
    kw = dict(base_kwargs)
    kw.update(override)
    cfg = sim.SimConfig(**kw)
    cums = {m: [] for m in [BASE] + SHOW}
    colds = {m: [] for m in [BASE] + SHOW}
    for seed in SEEDS:
        agg, _ = run(cfg, PEOPLE, seed)
        for m in [BASE] + SHOW:
            cums[m].append(agg[m]["cum"])
            colds[m].append(agg[m]["cold"])
    base_mean = statistics.mean(cums[BASE]) or 1.0
    row = {}
    for m in SHOW:
        row[m] = (statistics.mean(cums[m]) / base_mean, statistics.mean(colds[m]))
    return row


def sweep(axis, values, base_kwargs):
    print(f"\n### sweep: {axis}   (cum normalized to {BASE}=1.00; lower=better.  parenthetical = cold-start corrections)")
    header = f"{axis:>10} | " + " | ".join(f"{m:>14}" for m in SHOW)
    print(header)
    print("-" * len(header))
    winners = []
    for v in values:
        row = one_config(base_kwargs, **{axis: v})
        cells = []
        best_m = min(SHOW, key=lambda m: row[m][0])
        for m in SHOW:
            ratio, cold = row[m]
            mark = "*" if m == best_m else " "
            cells.append(f"{ratio:4.2f}({cold:3.1f}){mark}")
        print(f"{str(v):>10} | " + " | ".join(f"{c:>14}" for c in cells))
        winners.append((v, best_m, row))
    return winners


DEFAULT = dict(n_intents=8, n_sessions=60, obvious_frac=0.35, noise_prob=0.20,
               omit_prob=0.15, drift_prob=0.0, collision_frac=0.15,
               cold_start_frac=0.12, usecount_reliability=0.85)

SWEEPS = {
    "obvious":  ("obvious_frac",      [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]),
    "coldfrac": ("cold_start_frac",   [0.0, 0.1, 0.25, 0.5, 0.75, 0.9]),
    "ucrel":    ("usecount_reliability", [0.0, 0.25, 0.5, 0.75, 1.0]),
    "drift":    ("drift_prob",        [0.0, 0.02, 0.05, 0.10, 0.20]),
    "noise":    ("noise_prob",        [0.0, 0.1, 0.2, 0.35, 0.5]),
    "intents":  ("n_intents",         [4, 8, 12, 16, 20]),
}


def main():
    which = sys.argv[1:] or list(SWEEPS.keys())
    print(f"# robustness sweeps — {PEOPLE} people × {len(SEEDS)} seeds each, default config otherwise")
    print(f"# methods: {', '.join(SHOW)}   (no-LLM: UsagePriorOnly, Behavioral, LexRetrieval, Lex+Use)")
    for key in which:
        if key not in SWEEPS:
            print(f"  (unknown sweep '{key}')")
            continue
        axis, values = SWEEPS[key]
        sweep(axis, values, DEFAULT)


if __name__ == "__main__":
    main()
